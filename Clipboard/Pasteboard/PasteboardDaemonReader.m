//
//  PasteboardDaemonReader.m
//  Clipboard
//

#import "PasteboardDaemonReader.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>

static NSString * const PasteboardDaemonReaderErrorDomain = @"com.oliverames.clipboard.PasteboardDaemonReader";

typedef NS_ENUM(NSInteger, PasteboardDaemonReaderErrorCode) {
    PasteboardDaemonReaderErrorConnectionUnavailable = 1,
    PasteboardDaemonReaderErrorMethodUnavailable,
    PasteboardDaemonReaderErrorTimedOut,
};

#pragma mark - Private API protocols

// These mirror Pasteboard.framework. Declaring them as protocols lets us talk
// to the private objects through objc_msgSend without creating a link-time
// dependency on the private classes.

@protocol PBServerConnectionInterface <NSObject>
- (void)localGeneralPasteboardWithAuthenticationBlock:(id _Nullable)authenticationBlock
                                       dataOwnerBlock:(id _Nullable)dataOwnerBlock
                                      completionBlock:(void (^)(id _Nullable itemCollection, NSError * _Nullable error))completionBlock;
@end

@protocol PBItemRepresentationInterface <NSObject>
@property (nonatomic, copy, readonly) NSString *typeIdentifier;
- (NSProgress *)loadDataWithCompletion:(void (^)(NSData * _Nullable data, NSError * _Nullable error))completion;
@end

@protocol PBItemInterface <NSObject>
@optional
@property (nonatomic, copy, readonly) NSString * _Nullable suggestedName;
@property (nonatomic, copy, readonly) NSArray<id<PBItemRepresentationInterface>> *representations;
@required
- (id<PBItemRepresentationInterface> _Nullable)representationConformingToType:(NSString *)typeIdentifier;
@end

@protocol PBItemCollectionInterface <NSObject>
@property (nonatomic, copy, readonly) NSArray<id<PBItemInterface>> *items;
@end

#pragma mark - Helpers

static NSError *PasteboardDaemonReaderMakeError(PasteboardDaemonReaderErrorCode code, NSString *description)
{
    return [NSError errorWithDomain:PasteboardDaemonReaderErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

static NSArray<NSArray<NSString *> *> *PasteboardDaemonReaderTypeGroups(void)
{
    static NSArray<NSArray<NSString *> *> *groups;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Mirrors the representations PasteboardItemRepresentation understands.
        // The actual representation's type identifier is stored in the snapshot,
        // so a broad type such as public.text is classified correctly in Swift.
        groups = @[
            @[@"public.utf8-plain-text", @"public.plain-text", @"public.text"],
            @[@"public.rtf", @"public.html", @"com.apple.flat-rtfd", @"com.apple.rtfd"],
            @[@"public.png", @"public.jpeg", @"public.heic", @"public.image"],
            @[@"public.file-url", @"public.url"],
        ];
    });
    return groups;
}

// Many apps add a PDF of whatever is copied, which can be slow to make. So beside text or an image, a document is only
// read when the item looks like a copied file: it has a name or a location, or its text could be a file name. Swift decides whether the type that comes back is one to save.
static NSArray<NSString *> *PasteboardDaemonReaderDocumentTypes(void)
{
    return @[@"com.adobe.pdf", @"org.idpf.epub-container", @"public.spreadsheet", @"public.presentation", @"public.composite-content", @"public.audiovisual-content", @"public.archive"];
}

// Whether the text could be a file's name: short, on one line, with an extension.
static BOOL PasteboardDaemonReaderHasFileName(NSDictionary<NSString *, NSData *> *snapshot)
{
    for (NSString *type in @[@"public.utf8-plain-text", @"public.plain-text", @"public.text"])
    {
        NSData *data = snapshot[type];
        if (data.length == 0 || data.length > 1024) { continue; }

        NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.pathExtension.length > 0 && [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound) { return YES; }
    }
    return NO;
}

// Matches UTI.suggestedName.
static NSString * const PasteboardDaemonReaderSuggestedNameKey = @"com.oliverames.clipboard.SuggestedName";

@implementation PasteboardDaemonReader

+ (BOOL)isAvailable
{
    Class connectionClass = NSClassFromString(@"PBServerConnection");
    return connectionClass != Nil && [(id)connectionClass respondsToSelector:@selector(defaultConnection)];
}

- (void)readGeneralPasteboardWithCompletionHandler:(PasteboardDaemonReaderCompletion)completionHandler
{
    NSParameterAssert(completionHandler);

    Class connectionClass = NSClassFromString(@"PBServerConnection");
    if (connectionClass == Nil || ![(id)connectionClass respondsToSelector:@selector(defaultConnection)])
    {
        completionHandler(nil, PasteboardDaemonReaderMakeError(PasteboardDaemonReaderErrorConnectionUnavailable, @"The pasteboard server connection is unavailable."));
        return;
    }

    id (*sendDefaultConnection)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id<PBServerConnectionInterface> connection = sendDefaultConnection((id)connectionClass, @selector(defaultConnection));
    if (connection == nil || ![connection respondsToSelector:@selector(localGeneralPasteboardWithAuthenticationBlock:dataOwnerBlock:completionBlock:)])
    {
        completionHandler(nil, PasteboardDaemonReaderMakeError(PasteboardDaemonReaderErrorMethodUnavailable, @"The pasteboard server connection does not support reading the general pasteboard."));
        return;
    }

    // Items finish loading in any order, so each keeps its place in the copy.
    NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSData *> *> *snapshots = [NSMutableDictionary dictionary];
    NSArray<NSDictionary<NSString *, NSData *> *> *(^orderedSnapshots)(void) = ^{
        @synchronized(snapshots)
        {
            NSArray<NSNumber *> *indexes = [snapshots.allKeys sortedArrayUsingSelector:@selector(compare:)];
            return [snapshots objectsForKeys:indexes notFoundMarker:@{}];
        }
    };
    NSObject *finishLock = [[NSObject alloc] init];
    __block BOOL finished = NO;

    void (^finish)(NSArray<NSDictionary<NSString *, NSData *> *> * _Nullable, NSError * _Nullable) = ^(NSArray<NSDictionary<NSString *, NSData *> *> *items, NSError *error) {
        @synchronized(finishLock)
        {
            if (finished) { return; }
            finished = YES;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            completionHandler(items, error);
        });
    };

    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);

    // The daemon normally replies immediately, but never let a stuck XPC reply
    // block every subsequent pasteboard change.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), queue, ^{
        NSArray<NSDictionary<NSString *, NSData *> *> *partialSnapshots = orderedSnapshots();

        if (partialSnapshots.count > 0)
        {
            finish(partialSnapshots, nil);
        }
        else
        {
            finish(nil, PasteboardDaemonReaderMakeError(PasteboardDaemonReaderErrorTimedOut, @"Timed out reading the pasteboard daemon."));
        }
    });

    [connection localGeneralPasteboardWithAuthenticationBlock:nil dataOwnerBlock:nil completionBlock:^(id _Nullable itemCollection, NSError * _Nullable error) {
        if (error != nil)
        {
            NSLog(@"Pasteboard daemon returned an error: %@", error);
            finish(nil, error);
            return;
        }

        NSArray<id<PBItemInterface>> *items = [(id<PBItemCollectionInterface>)itemCollection items];
        if (items.count == 0)
        {
            finish(@[], nil);
            return;
        }

        dispatch_group_t allItemsGroup = dispatch_group_create();

        [items enumerateObjectsUsingBlock:^(id<PBItemInterface> item, NSUInteger index, BOOL *stop) {
            NSMutableDictionary<NSString *, NSData *> *snapshot = [NSMutableDictionary dictionary];
            NSMutableSet<NSString *> *selectedTypes = [NSMutableSet set];
            dispatch_group_t itemGroup = dispatch_group_create();

            for (NSString *marker in self.markerTypes)
            {
                // Only that the type is there matters, not what it holds.
                if ([item representationConformingToType:marker] != nil) { snapshot[marker] = [NSData data]; }
            }

            NSArray<NSArray<NSString *> *> *typeGroups = PasteboardDaemonReaderTypeGroups();
            BOOL hasOtherContent = NO;
            for (NSString *type in @[@"public.text", @"com.apple.flat-rtfd", @"com.apple.rtfd", @"public.image"])
            {
                hasOtherContent = hasOtherContent || [item representationConformingToType:type] != nil;
            }

            NSData *name = [item respondsToSelector:@selector(suggestedName)] ? [item.suggestedName dataUsingEncoding:NSUTF8StringEncoding] : nil;
            BOOL isNamed = name.length > 0 || [item representationConformingToType:@"public.file-url"] != nil;

            if (!hasOtherContent)
            {
                typeGroups = [typeGroups arrayByAddingObject:PasteboardDaemonReaderDocumentTypes()];
                if (name.length > 0) { snapshot[PasteboardDaemonReaderSuggestedNameKey] = name; }
            }

            void (^load)(id<PBItemRepresentationInterface>, NSString *) = ^(id<PBItemRepresentationInterface> representation, NSString *typeIdentifier) {
                if ([selectedTypes containsObject:typeIdentifier]) { return; }

                [selectedTypes addObject:typeIdentifier];

                dispatch_group_enter(itemGroup);

                [representation loadDataWithCompletion:^(NSData * _Nullable data, NSError * _Nullable loadError) {
                    if (loadError != nil)
                    {
                        NSLog(@"Failed to load pasteboard representation %@: %@", typeIdentifier, loadError);
                    }
                    else if (data.length > 0)
                    {
                        @synchronized(snapshot)
                        {
                            snapshot[typeIdentifier] = data;
                        }
                    }

                    dispatch_group_leave(itemGroup);
                }];
            };

            void (^loadFirstType)(NSArray<NSString *> *) = ^(NSArray<NSString *> *typeGroup) {
                id<PBItemRepresentationInterface> representation = nil;
                NSString *requestedType = nil;

                for (NSString *typeIdentifier in typeGroup)
                {
                    representation = [item representationConformingToType:typeIdentifier];
                    if (representation != nil)
                    {
                        requestedType = typeIdentifier;
                        break;
                    }
                }

                if (representation == nil) { return; }

                NSString *typeIdentifier = representation.typeIdentifier ?: requestedType;
                if (typeIdentifier.length == 0) { return; }
                load(representation, typeIdentifier);
            };

            for (NSArray<NSString *> *typeGroup in typeGroups) { loadFirstType(typeGroup); }

            void (^storeItem)(void) = ^{
                NSDictionary<NSString *, NSData *> *itemSnapshot;
                @synchronized(snapshot)
                {
                    itemSnapshot = [snapshot copy];
                }

                if (itemSnapshot.count > 0)
                {
                    @synchronized(snapshots)
                    {
                        snapshots[@(index)] = itemSnapshot;
                    }
                }
            };

            dispatch_group_enter(allItemsGroup);
            dispatch_group_notify(itemGroup, queue, ^{
                // The rest is kept first, so a document that takes too long doesn't take it along.
                storeItem();

                BOOL mayBeFile = NO;
                @synchronized(snapshot)
                {
                    mayBeFile = hasOtherContent && (isNamed || PasteboardDaemonReaderHasFileName(snapshot));
                    if (mayBeFile && name.length > 0) { snapshot[PasteboardDaemonReaderSuggestedNameKey] = name; }
                }

                if (mayBeFile) { loadFirstType(PasteboardDaemonReaderDocumentTypes()); }

                // The app's own formats, or whatever there is if nothing above was found.
                BOOL hasAdditionalTypes = NO;
                if (self.additionalTypes != nil && [item respondsToSelector:@selector(representations)])
                {
                    NSArray<id<PBItemRepresentationInterface>> *representations = item.representations;
                    NSArray<NSString *> *loadedTypes;
                    @synchronized(snapshot) { loadedTypes = snapshot.allKeys; }

                    NSArray<NSString *> *types = self.additionalTypes([(NSArray *)representations valueForKey:@"typeIdentifier"], loadedTypes);
                    for (id<PBItemRepresentationInterface> representation in representations)
                    {
                        if (![types containsObject:representation.typeIdentifier]) { continue; }
                        hasAdditionalTypes = YES;
                        load(representation, representation.typeIdentifier);
                    }
                }

                dispatch_group_notify(itemGroup, queue, ^{
                    if (mayBeFile || hasAdditionalTypes) { storeItem(); }
                    dispatch_group_leave(allItemsGroup);
                });
            });
        }];

        dispatch_group_notify(allItemsGroup, queue, ^{
            NSArray<NSDictionary<NSString *, NSData *> *> *itemSnapshots = orderedSnapshots();

            // Log only the type identifiers; the data is the user's clipboard content.
            NSMutableArray<NSArray<NSString *> *> *itemTypes = [NSMutableArray arrayWithCapacity:itemSnapshots.count];
            for (NSDictionary<NSString *, NSData *> *itemSnapshot in itemSnapshots)
            {
                [itemTypes addObject:itemSnapshot.allKeys];
            }

            NSLog(@"Pasteboard daemon read %lu item(s); types: %@", (unsigned long)itemSnapshots.count, itemTypes);
            finish(itemSnapshots, nil);
        });
    }];
}

@end
