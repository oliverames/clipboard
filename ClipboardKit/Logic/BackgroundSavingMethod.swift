//
//  BackgroundSavingMethod.swift
//  ClipboardKit
//
//  How copies made in other apps are saved. Every route that can save one asks here first, so none of them
//  saves in a way the person didn't choose.
//

import Foundation

public enum BackgroundSavingMethod: String, CaseIterable
{
    /// A banner appears for each copy, and swiping down on it saves the copy.
    case banner
    /// A Shortcuts automation saves each copy, with nothing to do.
    case automatic
    case off
}

/// What is about to save a copy.
public enum SavingRoute: CaseIterable
{
    /// The app, while it's on screen.
    case app
    /// The Add Clipping action.
    case shortcut
    /// The capture extension or the widget, which save without asking.
    case captureExtension
    /// The notification, when it's swiped down.
    case notification
}

public extension UserDefaults
{
    /// Kept in two settings, so choices made in earlier builds still count.
    var backgroundSavingMethod: BackgroundSavingMethod {
        get {
            guard self.usesCopyNotifications else { return .off }
            return self.showsCopyBanners ? .banner : .automatic
        }
        set {
            self.usesCopyNotifications = (newValue != .off)
            self.showsCopyBanners = (newValue == .banner)
        }
    }

    /// Stores a method if there's none yet, so a later change to the default can't change it. Someone whose shortcut
    /// has been saving copies chose it by setting it up, even if they never touched the setting.
    func chooseBackgroundSavingMethodIfNeeded()
    {
        guard self.object(forKey: #keyPath(UserDefaults.usesCopyNotifications)) == nil else { return }
        self.backgroundSavingMethod = (self.lastAutomaticSaveDate == nil) ? .banner : .automatic
    }

    func allowsSaving(by route: SavingRoute) -> Bool
    {
        guard !self.isSavingPaused else { return false }

        switch route
        {
        case .app: return true
        case .shortcut, .captureExtension: return self.backgroundSavingMethod == .automatic
        case .notification: return self.backgroundSavingMethod == .banner
        }
    }
}
