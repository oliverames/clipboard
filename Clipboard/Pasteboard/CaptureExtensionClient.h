//
//  CaptureExtensionClient.h
//  Clipboard
//
//  Starts the ClipboardCapture extension and has it save the current copy.
//

#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs the capture extension through the private `NSExtension` host API.
///
/// iOS lets an app extension read the pasteboard while the app is in the background, and the app
/// can start its own extension at any time, so this isn't rationed the way widget reloads are.
///
/// The public route, `AppExtensionProcess`, starts an extension just as well but can't be used.
/// The system won't treat an extension on an app-defined extension point as part of the app, so it
/// never gets the app's Paste from Other Apps permission, and Settings has no switch for it.
@interface CaptureExtensionClient : NSObject

/// Saves the current copy. The completion handler is called once, on the main queue, with an
/// error if the extension didn't run or couldn't read the copy.
+ (void)captureWithLocation:(nullable CLLocation *)location completionHandler:(void (^)(NSError * _Nullable error))completionHandler;

@end

NS_ASSUME_NONNULL_END
