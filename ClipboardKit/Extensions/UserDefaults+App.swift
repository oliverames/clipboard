//
//  UserDefaults+App.swift
//  Clipboard
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation

import Roxas

@objc public enum HistoryLimit: Int, CaseIterable
{
    case _10 = 10
    case _25 = 25
    case _50 = 50
    case _100 = 100
}

public extension UserDefaults
{
    static let shared: UserDefaults = {
        guard let appGroup = Bundle.main.appGroups.first else { return .standard }
        
        let sharedUserDefaults = UserDefaults(suiteName: appGroup)!
        return sharedUserDefaults
    }()
    
    @NSManaged var historyLimit: HistoryLimit
    @NSManaged var maximumClippingSize: Int
    @NSManaged var generateLinkPreviews: Bool
    @NSManaged var allowsShortcutsHistory: Bool
    @NSManaged var hasCompletedOnboarding: Bool

    /// Sorts clippings into `SmartCategory` groups with the on-device model.
    @NSManaged var usesSmartCategories: Bool
    
    /// Reads the general pasteboard from the private pasteboard daemon, which keeps the original types.
    @NSManaged var usesPasteboardDaemonReader: Bool

    /// Whether copies made in other apps are saved. Use `backgroundSavingMethod`, which reads this and `showsCopyBanners`.
    @NSManaged var usesCopyNotifications: Bool

    /// Whether each of those copies gets a banner to swipe down on, instead of being saved by the automation.
    @NSManaged var showsCopyBanners: Bool

    /// When the pasteboard was last read outside the app and its copy saved.
    @NSManaged var lastBackgroundReadDate: Date?

    /// When the automation last passed on a copy, which shows that it's set up and works.
    @NSManaged var lastAutomaticSaveDate: Date?

    /// When a copy last went unsaved because nothing read it in time.
    @NSManaged var lastMissedCopyDate: Date?

    /// The date of the newest clipping saved by a shortcut, which can hold fewer formats than the copy did.
    @NSManaged var lastShortcutClippingDate: Date?

    /// Copies announced with a notification that nothing saved in time.
    @NSManaged var missedCopyCount: Int

    /// Skips text that looks like a password, a key or a sign-in code. See `PrivateCopy`.
    @NSManaged var skipsLikelySecrets: Bool

    /// Until when nothing is saved. The distant future means until the person resumes.
    @NSManaged var savingPauseEndDate: Date?

    /// Whether the current copy was made during a pause, so it isn't saved once the pause ends.
    @NSManaged var hasSkippedCopy: Bool

    /// Records a content-free ledger of capture events into the App Group so the
    /// background pipeline can be measured. See `CaptureLedger`.
    @NSManaged var captureDiagnosticsEnabled: Bool

    /// The pasteboard change count of the most recently saved clipping, shared
    /// across the app and its extensions so a change count is only saved once.
    /// A value of 0 means nothing has been saved yet.
    @NSManaged var lastSavedChangeCount: Int

    /// When `lastSavedChangeCount` was recorded. Change counts start over when the device restarts.
    @NSManaged var lastSavedChangeCountDate: Date?
}

public extension UserDefaults
{
    static let shortPause: TimeInterval = 10 * 60

    var isSavingPaused: Bool { (self.savingPauseEndDate ?? .distantPast) > Date() }

    func pauseSaving(until date: Date)
    {
        self.savingPauseEndDate = date
    }

    func resumeSaving()
    {
        self.savingPauseEndDate = nil
    }

    func registerAppDefaults()
    {
        // Capture diagnostics default on for development and device measurement,
        // off for a shipped release so a shipped build keeps no ledger.
        #if DEBUG
        let captureDiagnosticsDefault = true
        #else
        let captureDiagnosticsDefault = false
        #endif

        self.register(defaults: [
            #keyPath(UserDefaults.historyLimit): HistoryLimit._100.rawValue,
            #keyPath(UserDefaults.maximumClippingSize): 10 * .bytesPerMegabyte,
            #keyPath(UserDefaults.usesCopyNotifications): true,
            #keyPath(UserDefaults.generateLinkPreviews): true,
            #keyPath(UserDefaults.usesSmartCategories): true,
            #keyPath(UserDefaults.usesPasteboardDaemonReader): true,
            #keyPath(UserDefaults.captureDiagnosticsEnabled): captureDiagnosticsDefault
        ])
    }
}
