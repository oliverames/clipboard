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
    case blocked(reason: String)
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
            return .blocked(reason: NSLocalizedString("Location Isn't Set to Always", comment: ""))
        }

        if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        {
            return .blocked(reason: NSLocalizedString("Notifications Are Off", comment: ""))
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
        case .blocked(let reason): return reason
        case .notSetUp: return NSLocalizedString("Background Saving Not Set Up", comment: "")
        case .missedLastCopy: return NSLocalizedString("Last Copy Wasn't Saved", comment: "")
        case .on: return NSLocalizedString("Background Saving On", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .paused: return "pause.circle.fill"
        case .off: return "circle.slash"
        case .blocked, .notSetUp, .missedLastCopy: return "exclamationmark.triangle.fill"
        case .on: return "checkmark.circle.fill"
        }
    }

    var isOn: Bool {
        if case .on = self { return true }
        return false
    }
}
