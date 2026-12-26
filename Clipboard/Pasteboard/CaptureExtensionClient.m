//
//  CaptureExtensionClient.m
//  Clipboard
//

#import "CaptureExtensionClient.h"

static NSString * const CaptureExtensionClientErrorDomain = @"com.oliverames.clipboard.CaptureExtensionClient";

/// Longer than the extension's own limit, so it gets to answer first.
static const NSTimeInterval CaptureExtensionClientTimeout = 15;

typedef NS_ENUM(NSInteger, CaptureExtensionClientErrorCode) {
    CaptureExtensionClientErrorUnavailable = 1,
    CaptureExtensionClientErrorInterrupted,
    CaptureExtensionClientErrorTimedOut,
};

// Mirrors the private host side of Foundation's NSExtension. Declared as a protocol so there is
// no link-time dependency on the private class.
@protocol NSExtensionHostInterface <NSObject>
- (void)setRequestCompletionBlock:(void (^)(NSUUID *requestIdentifier, NSArray *items))block;
- (void)setRequestCancellationBlock:(void (^)(NSUUID *requestIdentifier, NSError *error))block;
- (void)setRequestInterruptionBlock:(void (^)(NSUUID *requestIdentifier))block;
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *requestIdentifier))completion;
@end

@protocol NSExtensionHostClassInterface <NSObject>
- (nullable id<NSExtensionHostInterface>)extensionWithIdentifier:(NSString *)identifier error:(NSError **)error;
@end

static NSError *CaptureExtensionClientMakeError(CaptureExtensionClientErrorCode code, NSString *description)
{
    return [NSError errorWithDomain:CaptureExtensionClientErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: description}];
}

@implementation CaptureExtensionClient

+ (void)captureWithLocation:(CLLocation *)location completionHandler:(void (^)(NSError * _Nullable))completionHandler
{
    // The extension can answer, stop or time out, so only the first of those counts. Holding the
    // extension object until then also keeps its process running.
    __block id<NSExtensionHostInterface> extension = nil;
    __block BOOL isFinished = NO;
    void (^finish)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (isFinished) { return; }
            isFinished = YES;
            extension = nil;
            completionHandler(error);
        });
    };

    Class extensionClass = NSClassFromString(@"NSExtension");
    if (![extensionClass respondsToSelector:@selector(extensionWithIdentifier:error:)])
    {
        return finish(CaptureExtensionClientMakeError(CaptureExtensionClientErrorUnavailable, @"This version of iOS doesn't have the extension host API."));
    }

    NSString *identifier = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".ClipboardCapture"];
    NSError *error = nil;
    extension = [(id<NSExtensionHostClassInterface>)extensionClass extensionWithIdentifier:identifier error:&error];
    if (extension == nil)
    {
        return finish(error ?: CaptureExtensionClientMakeError(CaptureExtensionClientErrorUnavailable, @"The capture extension wasn't found."));
    }

    // NSExtension returns a private subclass, so these can only be checked on the object itself.
    for (NSString *name in @[@"setRequestCompletionBlock:", @"setRequestCancellationBlock:", @"setRequestInterruptionBlock:", @"beginExtensionRequestWithInputItems:completion:"])
    {
        if (![extension respondsToSelector:NSSelectorFromString(name)])
        {
            return finish(CaptureExtensionClientMakeError(CaptureExtensionClientErrorUnavailable, [@"The extension host API has no " stringByAppendingString:name]));
        }
    }

    [extension setRequestCompletionBlock:^(NSUUID *requestIdentifier, NSArray *items) {
        finish(nil);
    }];
    [extension setRequestCancellationBlock:^(NSUUID *requestIdentifier, NSError *error) {
        finish(error ?: CaptureExtensionClientMakeError(CaptureExtensionClientErrorInterrupted, @"The capture extension gave up."));
    }];
    [extension setRequestInterruptionBlock:^(NSUUID *requestIdentifier) {
        finish(CaptureExtensionClientMakeError(CaptureExtensionClientErrorInterrupted, @"The capture extension stopped."));
    }];

    NSExtensionItem *item = [[NSExtensionItem alloc] init];
    if (location != nil)
    {
        item.userInfo = @{@"latitude": @(location.coordinate.latitude), @"longitude": @(location.coordinate.longitude)};
    }
    [extension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *requestIdentifier) {
        if (requestIdentifier == nil)
        {
            finish(CaptureExtensionClientMakeError(CaptureExtensionClientErrorUnavailable, @"The capture extension didn't start."));
        }
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(CaptureExtensionClientTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        finish(CaptureExtensionClientMakeError(CaptureExtensionClientErrorTimedOut, @"The capture extension didn't answer."));
    });
}

@end
