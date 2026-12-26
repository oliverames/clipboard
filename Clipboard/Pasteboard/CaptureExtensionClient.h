//
//  CaptureExtensionClient.h
//  Clipboard
//
//  Starts the ClipboardCapture extension and has it save the current copy.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs the capture extension through the private `NSExtension` host API.
///
/// The app can start its own extension at any time, so this isn't rationed the way widget reloads are.
/// On an iPhone running iOS 27.4 the extension runs but iOS refuses its read while another app is in front.
/// See docs/ios-pasteboard-background-access.md.
///
/// The public route, `AppExtensionProcess`, starts an extension just as well but can't be used.
/// The system won't treat an extension on an app-defined extension point as part of the app, so it
/// never gets the app's Paste from Other Apps permission, and Settings has no switch for it.
@interface CaptureExtensionClient : NSObject

/// Saves the current copy. The completion handler is called once, on the main queue, with an
/// error if the extension didn't run or couldn't read the copy.
+ (void)captureWithCompletionHandler:(void (^)(NSError * _Nullable error))completionHandler;

@end

NS_ASSUME_NONNULL_END
