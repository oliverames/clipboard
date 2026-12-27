//
//  BackgroundSavingStatus.swift
//  Clipboard
//
//  Whether copies made in other apps are being saved, in the words the history and Settings both show.
//

import CoreLocation
import UserNotifications

import ClipboardKit

enum BackgroundSavingStatus: Equatable
{
    case paused(until: Date)
    case off
    /// Something the feature needs is turned off.
    case needsLocation
    case needsNotifications
    case needsBanners
    /// The newest copy wasn't saved.
    case missedLastCopy
    case on(lastSaved: Date?)

    static func current() async -> BackgroundSavingStatus
    {
        let defaults = UserDefaults.shared

        if defaults.isSavingPaused, let endDate = defaults.savingPauseEndDate { return .paused(until: endDate) }
        guard defaults.backgroundSavingMethod != .off else { return .off }

        if CLLocationManager().authorizationStatus != .authorizedAlways
        {
            return .needsLocation
        }

        // The automation and the banner both need the notification.
        let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
        guard notificationSettings.authorizationStatus == .authorized else { return .needsNotifications }
        guard defaults.backgroundSavingMethod != .banner || notificationSettings.alertStyle != .none else { return .needsBanners }

        let lastSaved = defaults.lastAutomaticSaveDate
        if let lastMissed = defaults.lastMissedCopyDate, lastMissed > lastSaved ?? .distantPast { return .missedLastCopy }
        return .on(lastSaved: lastSaved)
    }

    var title: String {
        switch self
        {
        case .paused(let endDate) where endDate < .distantFuture:
            return String(format: NSLocalizedString("Paused Until %@", comment: ""), endDate.formatted(date: .omitted, time: .shortened))
        case .paused: return NSLocalizedString("Saving Is Paused", comment: "")
        case .off: return NSLocalizedString("Background Saving Off", comment: "")
        case .needsLocation: return NSLocalizedString("Location Isn't Set to Always", comment: "")
        case .needsNotifications: return NSLocalizedString("Not Saving: Notifications Are Off", comment: "")
        case .needsBanners: return NSLocalizedString("Not Saving: Banners Are Off", comment: "")
        case .missedLastCopy: return NSLocalizedString("Last Copy Wasn't Saved", comment: "")
        case .on: return NSLocalizedString("Background Saving On", comment: "")
        }
    }

    /// Fits under the history's title in the narrow column on iPhone Duo's inner display.
    var shortTitle: String {
        switch self
        {
        case .paused: return NSLocalizedString("Paused", comment: "")
        case .off: return NSLocalizedString("Background Off", comment: "")
        case .needsLocation: return NSLocalizedString("Needs Location", comment: "")
        case .needsNotifications, .needsBanners: return NSLocalizedString("Needs Alerts", comment: "")
        case .missedLastCopy: return NSLocalizedString("Copy Missed", comment: "")
        case .on: return NSLocalizedString("Background On", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .paused: return "pause.circle.fill"
        case .off: return "circle.slash"
        case .needsLocation, .needsNotifications, .needsBanners, .missedLastCopy: return "exclamationmark.triangle.fill"
        case .on: return "checkmark.circle.fill"
        }
    }

    var isOn: Bool {
        if case .on = self { return true }
        return false
    }

    /// Whether something isn't as the person would want it, so it's worth saying outside Settings.
    var needsAttention: Bool { !self.isOn && self != .off }

    /// What in iOS's settings can make the notifications stay or show on the Lock Screen. The app can't change these.
    static func notificationAdvice() async -> String?
    {
        guard UserDefaults.shared.backgroundSavingMethod != .off else { return nil }

        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return nil }

        switch (settings.lockScreenSetting == .enabled, settings.alertStyle == .alert)
        {
        case (true, true): return NSLocalizedString("Clipboard removes its notifications when your iPhone locks. To make sure none ever show on the Lock Screen, turn off Lock Screen in its notification settings. Also set Banner Style to Temporary, so banners go away by themselves.", comment: "")
        case (true, false): return NSLocalizedString("Clipboard removes its notifications when your iPhone locks. To make sure none ever show on the Lock Screen, turn off Lock Screen in its notification settings.", comment: "")
        case (false, true): return NSLocalizedString("Clipboard's banners are set to stay on screen. Set Banner Style to Temporary in its notification settings, so they go away by themselves.", comment: "")
        case (false, false): return nil
        }
    }

    /// Why nothing is being saved, when notifications are the reason.
    var notificationProblem: String? {
        switch self
        {
        case .needsNotifications: return NSLocalizedString("Copies from other apps aren't being saved. Clipboard can't read them itself, so it needs its notification to start the shortcut or show the banner.", comment: "")
        case .needsBanners: return NSLocalizedString("Copies from other apps aren't being saved. You chose to save them from a banner, but banners are turned off for Clipboard.", comment: "")
        default: return nil
        }
    }
}
