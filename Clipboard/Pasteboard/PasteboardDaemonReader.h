//
//  PasteboardDaemonReader.h
//  Clipboard
//
//  Reads the general pasteboard directly from the private pasteboard daemon
//  (Pasteboard.framework) instead of going through UIPasteboard, which keeps
//  the original type identifiers.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Called with one dictionary per pasteboard item, mapping a UTI to its data.
typedef void (^PasteboardDaemonReaderCompletion)(NSArray<NSDictionary<NSString *, NSData *> *> * _Nullable items, NSError * _Nullable error);

@interface PasteboardDaemonReader : NSObject

/// YES when the private pasteboard server connection is present on this system.
+ (BOOL)isAvailable;

/// Types that say something about a copy, such as that it's private. An item that has one gets it in its dictionary, with no data.
@property (nonatomic, copy) NSArray<NSString *> *markerTypes;

/// Chooses what else to read, given every type an item has and the ones already read. Called on any queue.
@property (nonatomic, copy, nullable) NSArray<NSString *> *(^additionalTypes)(NSArray<NSString *> *types, NSArray<NSString *> *loadedTypes);

/// Reads the general pasteboard. The completion handler is always called on the main queue.
///
/// This only works while iOS shows the app the pasteboard, which is when it's active.
- (void)readGeneralPasteboardWithCompletionHandler:(PasteboardDaemonReaderCompletion)completionHandler;

@end

NS_ASSUME_NONNULL_END
