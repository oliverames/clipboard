//
//  SceneDelegate.swift
//  Clipboard
//
//  Created by Riley Testut on 10/30/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import UIKit
import CoreSpotlight
import ClipboardKit

import Roxas

class SceneDelegate: UIResponder, UIWindowSceneDelegate
{
    var window: UIWindow?

    /// The clipping tapped in the widget, until it's copied.
    private var requestedClippingURL: URL?

    /// Whether the Save Current Copy control opened the app, until the copy is saved.
    private var isSaveRequested = false
    private var saveObservation: NSObjectProtocol?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions)
    {
        // Use this method to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
        // If using a storyboard, the `window` property will automatically be initialized and attached to the scene.
        // This delegate does not imply the connecting scene or session are new (see `application:configurationForConnectingSceneSession` instead).
        guard scene is UIWindowScene else { return }

        // The storyboard's history is the narrow layout. The split view adds columns where there's room for them.
        if let navigationController = self.window?.rootViewController as? UINavigationController
        {
            self.window?.rootViewController = LibrarySplitViewController(compactNavigationController: navigationController)
        }
        
        self.saveObservation = NotificationCenter.default.addObserver(forName: SaveCurrentCopyIntent.didRequestSave, object: nil, queue: .main) { [weak self] _ in
            guard let self, UserDefaults.shared.hasCompletedOnboarding else { return }
            self.isSaveRequested = true
            if self.window?.windowScene?.activationState == .foregroundActive { self.saveCurrentCopy() }
        }

        if let context = connectionOptions.urlContexts.first
        {
            self.open(context)
        }

        connectionOptions.userActivities.forEach(self.showFoundClipping)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity)
    {
        self.showFoundClipping(userActivity)
    }

    func sceneWillEnterForeground(_ scene: UIScene)
    {
        // Called as the scene transitions from the background to the foreground.
        // Use this method to undo the changes made on entering the background.
        
        Diagnostics.shared.log("Scene will enter foreground")

        ApplicationMonitor.shared.pasteboardMonitor.willEnterForeground()

        guard DatabaseManager.shared.isStarted else { return }
        DatabaseManager.shared.refresh()
    }

    func sceneDidBecomeActive(_ scene: UIScene)
    {
        // Sort what was copied while the app was away.
        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }
            DatabaseManager.shared.scheduleDeletions()
            DispatchQueue.main.async {
                SmartCategorizer.shared.run()
                SpotlightIndexer.shared.update()
            }
        }

        guard self.requestedClippingURL == nil else { return self.copyRequestedClipping() }

        // Don't ask to paste before setup has explained why.
        guard UserDefaults.shared.hasCompletedOnboarding else { return }

        #if DEBUG
        // Demo runs are for screenshots, so keep the paste alert off the screen.
        guard !DemoClippings.isRequested else { return }
        #endif

        guard !self.isSaveRequested else { return self.saveCurrentCopy() }

        // The store is still loading when this is a fresh launch, so wait for it.
        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }

            DispatchQueue.main.async {
                ApplicationMonitor.shared.pasteboardMonitor.savePasteboardUponBecomingActive()
            }
        }
    }
    
    func sceneDidEnterBackground(_ scene: UIScene)
    {
        // Called as the scene transitions from the foreground to the background.
        // Use this method to save data, release shared resources, and store enough scene-specific state information
        // to restore the scene back to its current state.
        
        Diagnostics.shared.log("Scene did enter background")
        
        #if targetEnvironment(simulator)
        // Audio extension hack to access pasteboard doesn't work in simulator, so for testing just start background task.
        RSTBeginBackgroundTask("com.rileytestut.Clip.simulatorBackgroundTask")
        #endif
        
        ApplicationMonitor.shared.pasteboardMonitor.didEnterBackground()
        DatabaseManager.shared.purge()
    }
    
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>)
    {
        guard let context = URLContexts.first else { return }
        self.open(context)
    }
}

private extension SceneDelegate
{
    func open(_ context: UIOpenURLContext)
    {
        if context.url.isFileURL
        {
            // It can wait for a new launch to have a window and a history.
            return DatabaseManager.shared.prepare { (result) in
                guard case .success = result else { return }
                DispatchQueue.main.async {
                    guard let presenter = self.window?.rootViewController else { return }
                    HistoryFiles.open(context.url, from: presenter)
                }
            }
        }

        guard context.url.scheme?.lowercased() == "clipboard" else { return }
        
        switch context.url.host?.lowercased()
        {
        #if DEBUG
        case "daemon-reader":
            let components = URLComponents(url: context.url, resolvingAgainstBaseURL: false)
            let value = components?.queryItems?.first(where: { $0.name == "enabled" })?.value?.lowercased()
            
            switch value
            {
            case "1", "true", "yes", "on": UserDefaults.shared.usesPasteboardDaemonReader = true
            case "0", "false", "no", "off": UserDefaults.shared.usesPasteboardDaemonReader = false
            default: break
            }
            
            NSLog("Pasteboard daemon reader enabled: %d", UserDefaults.shared.usesPasteboardDaemonReader)
            
            if components?.queryItems?.contains(where: { $0.name == "read" && $0.value == "1" }) == true
            {
                NSLog("Reading pasteboard from daemon on demand.")
                ApplicationMonitor.shared.pasteboardMonitor.savePasteboardUsingDaemonReader()
            }
        #endif

        case "copy":
            // The widget's clippings open this. An extension can't write to the pasteboard while the phone shows another app.
            let components = URLComponents(url: context.url, resolvingAgainstBaseURL: false)
            guard let itemURL = components?.queryItems?.first(where: { $0.name == "id" })?.value.flatMap(URL.init(string:)) else { return }

            self.requestedClippingURL = itemURL

            // iOS hides the pasteboard until the scene is active, and `sceneDidBecomeActive` continues from there.
            if self.window?.windowScene?.activationState == .foregroundActive { self.copyRequestedClipping() }

        case "save":
            // Opening the app saves the copy. When it's already open, as beside another app on iPad, nothing else would.
            guard self.window?.windowScene?.activationState == .foregroundActive else { return }
            self.saveCurrentCopy()

        case "settings":
            let openURL = URL(string: UIApplication.openSettingsURLString)!
            UIApplication.shared.open(openURL, options: [:], completionHandler: nil)
            
        default:
            break
        }
    }

    /// Opens the clipping that was chosen in Spotlight.
    func showFoundClipping(_ userActivity: NSUserActivity)
    {
        guard userActivity.activityType == CSSearchableItemActionType,
              let itemURL = (userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(URL.init(string:)) else { return }

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }

            DispatchQueue.main.async {
                guard let item = DatabaseManager.shared.clipping(at: itemURL), !item.isLocked else { return }
                (self.window?.rootViewController as? LibrarySplitViewController)?.open(item)
            }
        }
    }

    /// Copies the clipping tapped in the widget, once the copy it replaces is saved.
    func copyRequestedClipping()
    {
        guard let itemURL = self.requestedClippingURL else { return }
        self.requestedClippingURL = nil

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }

            DispatchQueue.main.async {
                let pasteboardMonitor = ApplicationMonitor.shared.pasteboardMonitor
                pasteboardMonitor.savePasteboardUponBecomingActive {
                    guard let item = DatabaseManager.shared.clipping(at: itemURL), !item.isLocked else { return }
                    UIPasteboard.general.copy(item)
                    self.window?.rootViewController?.confirm()
                }

                // The tapped clipping waits for the answer. The note above the history may be out of sight.
                if pasteboardMonitor.hasPossiblyPausedCopy { self.askAboutPossiblyPausedCopy() }
            }
        }
    }

    func saveCurrentCopy()
    {
        self.isSaveRequested = false

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }

            DispatchQueue.main.async {
                // Asking for it is a reason to try again if the last read failed.
                ApplicationMonitor.shared.pasteboardMonitor.willEnterForeground()
                ApplicationMonitor.shared.pasteboardMonitor.savePasteboardUponBecomingActive {
                    guard !UserDefaults.shared.needsCapture(changeCount: UIPasteboard.general.changeCount) else { return }
                    self.window?.rootViewController?.confirm(NSLocalizedString("Clipboard Is Up to Date", comment: ""))
                }
            }
        }
    }

    func askAboutPossiblyPausedCopy()
    {
        func answer(_ handler: @escaping (PasteboardMonitor) -> Void) -> (UIAlertAction) -> Void
        {
            return { _ in
                handler(ApplicationMonitor.shared.pasteboardMonitor)
                NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
            }
        }

        let alertController = UIAlertController(title: NSLocalizedString("Save the Current Copy First?", comment: ""),
                                                message: NSLocalizedString("You may have copied it while saving was paused, so Clipboard left it out. The clipping you tapped is about to replace it.", comment: ""),
                                                preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: NSLocalizedString("Don't Save", comment: ""), style: .cancel, handler: answer { $0.discardPossiblyPausedCopy() }))
        alertController.addAction(UIAlertAction(title: NSLocalizedString("Save Copy", comment: ""), style: .default, handler: answer { $0.savePossiblyPausedCopy() }))

        var presenter = self.window?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        guard !(presenter is UIAlertController) else { return }
        presenter?.present(alertController, animated: true)
    }
}
