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
    /// The newest copy wasn't saved.
    case missedLastCopy
    case on(lastSaved: Date?)

    static func current() async -> BackgroundSavingStatus
    {
        let defaults = UserDefaults.shared

        if defaults.isSavingPaused, let endDate = defaults.savingPauseEndDate { return .paused(until: endDate) }
        guard defaults.usesCopyNotifications else { return .off }

        if CLLocationManager().authorizationStatus != .authorizedAlways
        {
            return .needsLocation
        }

        // The automation and the banner both need the notification.
        if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus != .authorized
        {
            return .needsNotifications
        }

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
        case .needsNotifications: return NSLocalizedString("Notifications Are Off", comment: "")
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
        case .needsNotifications: return NSLocalizedString("Needs Alerts", comment: "")
        case .missedLastCopy: return NSLocalizedString("Copy Missed", comment: "")
        case .on: return NSLocalizedString("Background On", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .paused: return "pause.circle.fill"
        case .off: return "circle.slash"
        case .needsLocation, .needsNotifications, .missedLastCopy: return "exclamationmark.triangle.fill"
        case .on: return "checkmark.circle.fill"
        }
    }

    var isOn: Bool {
        if case .on = self { return true }
        return false
    }
}
