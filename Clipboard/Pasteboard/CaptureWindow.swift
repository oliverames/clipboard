//
//  CaptureWindow.swift
//  Clipboard
//
//  A small Picture in Picture window that stays up while other apps are in front.
//
//  iOS hides the general pasteboard from an app in the background, but not while the app has a
//  Picture in Picture window up. The window shows one still picture and plays no sound.
//

import AVKit
import UIKit

import ClipboardKit

final class CaptureWindow: NSObject
{
    static let shared = CaptureWindow()

    /// A wide, short shape takes the least room on screen.
    private static let size = CGSize(width: 640, height: 160)

    /// How often, and how many times, to try starting the window. It can't start until the scene is active.
    private static let startInterval: TimeInterval = 0.5
    private static let maximumStartAttempts = 20

    private var controller: AVPictureInPictureController?
    private var sourceView: SampleBufferView?
    private var isStarting = false

    /// Shows or removes the window to match the setting. Starting it only works while the app is active.
    func update()
    {
        if UserDefaults.shared.usesCaptureWindow
        {
            guard !self.isStarting, self.controller?.isPictureInPictureActive != true else { return }
            self.isStarting = true
            self.start(attempt: 1)
        }
        else
        {
            self.stop()
        }
    }
}

private extension CaptureWindow
{
    func start(attempt: Int)
    {
        guard UserDefaults.shared.usesCaptureWindow, AVPictureInPictureController.isPictureInPictureSupported() else { return self.finishStarting("not available") }

        if self.controller?.isPictureInPictureActive == true { return self.finishStarting("started") }
        guard attempt <= Self.maximumStartAttempts else { return self.finishStarting("gave up") }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow
        {
            self.prepare(in: window)
            if self.controller?.isPictureInPicturePossible == true { self.controller?.startPictureInPicture() }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startInterval) {
            self.start(attempt: attempt + 1)
        }
    }

    func finishStarting(_ result: String)
    {
        self.isStarting = false
        Diagnostics.shared.log("Capture window: \(result)")
    }

    func prepare(in window: UIWindow)
    {
        guard self.sourceView?.window !== window else { return }
        self.stop()

        do
        {
            // Mixing leaves whatever else is playing alone.
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
        }
        catch
        {
            Diagnostics.shared.log("Capture window: audio session failed: \(error)")
        }

        // The picture has to come from a view in the active scene, so keep it there behind the app's own views.
        let sourceView = SampleBufferView(frame: CGRect(x: 0, y: 0, width: Self.size.width / 4, height: Self.size.height / 4))
        sourceView.isAccessibilityElement = false
        window.insertSubview(sourceView, at: 0)

        if let frame = Self.makeFrame() { sourceView.displayLayer.sampleBufferRenderer.enqueue(frame) }

        let controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: sourceView.displayLayer, playbackDelegate: self))
        controller.delegate = self
        controller.requiresLinearPlayback = true

        self.sourceView = sourceView
        self.controller = controller
    }

    func stop()
    {
        guard let controller = self.controller else { return }

        controller.delegate = nil
        controller.stopPictureInPicture()
        self.controller = nil

        self.sourceView?.removeFromSuperview()
        self.sourceView = nil

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// The window's one picture: the app's clipboard symbol.
    static func makeFrame() -> CMSampleBuffer?
    {
        var pixelBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        CVPixelBufferCreate(nil, Int(Self.size.width), Int(Self.size.height), kCVPixelFormatType_32BGRA, attributes, &pixelBuffer)
        guard let pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: Int(Self.size.width), height: Int(Self.size.height),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }

        context.translateBy(x: 0, y: Self.size.height)
        context.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(context)
        UIColor(red: 0.95, green: 0.55, blue: 0.15, alpha: 1).setFill()
        UIRectFill(CGRect(origin: .zero, size: Self.size))

        let configuration = UIImage.SymbolConfiguration(pointSize: 80, weight: .semibold)
        if let symbol = UIImage(systemName: "doc.on.clipboard.fill", withConfiguration: configuration)?.withTintColor(.white, renderingMode: .alwaysOriginal)
        {
            symbol.draw(at: CGPoint(x: (Self.size.width - symbol.size.width) / 2, y: (Self.size.height - symbol.size.height) / 2))
        }
        UIGraphicsPopContext()

        guard let format = try? CMVideoFormatDescription(imageBuffer: pixelBuffer) else { return nil }
        let timing = CMSampleTimingInfo(duration: .positiveInfinity, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        return try? CMSampleBuffer(imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: timing)
    }
}

extension CaptureWindow: AVPictureInPictureControllerDelegate
{
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error)
    {
        Diagnostics.shared.log("Capture window: failed to start: \(error.localizedDescription)")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController)
    {
        // It comes back the next time the app is opened.
        Diagnostics.shared.log("Capture window: closed")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void)
    {
        completionHandler(true)
    }
}

extension CaptureWindow: AVPictureInPictureSampleBufferPlaybackDelegate
{
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void)
    {
        completionHandler()
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange
    {
        // An endless range shows as live, with no progress bar.
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
}

private final class SampleBufferView: UIView
{
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer { self.layer as! AVSampleBufferDisplayLayer }
}
