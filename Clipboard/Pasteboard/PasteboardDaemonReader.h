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

/// Reads the general pasteboard. The completion handler is always called on the main queue.
///
/// This only works while iOS shows the app the pasteboard: when it's active, or in the background
/// with `CaptureWindow` up.
- (void)readGeneralPasteboardWithCompletionHandler:(PasteboardDaemonReaderCompletion)completionHandler;

@end

NS_ASSUME_NONNULL_END
