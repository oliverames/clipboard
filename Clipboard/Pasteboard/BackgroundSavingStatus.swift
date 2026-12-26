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
    /// The setting is on, but the automation has never saved anything.
    case notSetUp
    /// The newest copy wasn't saved.
    case missedLastCopy
    case on(lastSaved: Date)

    static func current() async -> BackgroundSavingStatus
    {
        let defaults = UserDefaults.shared

        if defaults.isSavingPaused, let endDate = defaults.savingPauseEndDate { return .paused(until: endDate) }
        guard defaults.usesCopyNotifications else { return .off }

        if CLLocationManager().authorizationStatus != .authorizedAlways
        {
            return .needsLocation
        }

        if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        {
            return .needsNotifications
        }

        guard let lastSaved = defaults.lastAutomaticSaveDate else { return .notSetUp }
        if let lastMissed = defaults.lastMissedCopyDate, lastMissed > lastSaved { return .missedLastCopy }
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
        case .notSetUp: return NSLocalizedString("Background Saving Not Set Up", comment: "")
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
        case .notSetUp: return NSLocalizedString("Not Set Up", comment: "")
        case .missedLastCopy: return NSLocalizedString("Copy Missed", comment: "")
        case .on: return NSLocalizedString("Background On", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .paused: return "pause.circle.fill"
        case .off: return "circle.slash"
        case .needsLocation, .needsNotifications, .notSetUp, .missedLastCopy: return "exclamationmark.triangle.fill"
        case .on: return "checkmark.circle.fill"
        }
    }

    var isOn: Bool {
        if case .on = self { return true }
        return false
    }
}
