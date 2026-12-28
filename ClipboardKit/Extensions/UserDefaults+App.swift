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
    case _250 = 250
    case _500 = 500
}

public extension UserDefaults
{
    static let shared: UserDefaults = {
        guard let appGroup = Bundle.main.appGroups.first else { return .standard }
        
        let sharedUserDefaults = UserDefaults(suiteName: appGroup)!
        return sharedUserDefaults
    }()
    
    // Each setting is stored under its own name. These are written out rather than left to Roxas's runtime
    // accessors, which don't exist when UserDefaults was used before Roxas loaded, as in a test bundle.
    @objc dynamic var historyLimit: HistoryLimit {
        get { HistoryLimit(rawValue: self.integer(forKey: #function)) ?? ._100 }
        set { self.set(newValue.rawValue, forKey: #function) }
    }
    @objc dynamic var maximumClippingSize: Int {
        get { self.integer(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    @objc dynamic var generateLinkPreviews: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    @objc dynamic var allowsShortcutsHistory: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    /// Lets Spotlight find clippings from the Home Screen.
    @objc dynamic var showsInSpotlight: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    /// Keeps the history the same on the person's devices. See `DatabaseManager+Sync`.
    @objc dynamic var syncsWithICloud: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    /// Tells this device's copies from the others'. The app sets it, and the extensions read it.
    @objc dynamic var syncDeviceID: String? {
        get { self.string(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    @objc dynamic var hasCompletedOnboarding: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Sorts clippings into `SmartCategory` groups with the on-device model.
    @objc dynamic var usesSmartCategories: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
    
    /// Reads the general pasteboard from the private pasteboard daemon, which keeps the original types.
    @objc dynamic var usesPasteboardDaemonReader: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether copies made in other apps are saved. Use `backgroundSavingMethod`, which reads this and `showsCopyBanners`.
    @objc dynamic var usesCopyNotifications: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether each of those copies gets a banner to swipe down on, instead of being saved by the automation.
    @objc dynamic var showsCopyBanners: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// When the copy notification was pulled down, while it's still open. The app doesn't remove it then.
    @objc dynamic var copyNotificationOpenDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// Where a copy notification's `userInfo` says which copy it's for.
    static let copyIdentifierKey = "copyIdentifier"

    /// The copy the latest notification is for. Each notification replaces the last, under the same identifier.
    @objc dynamic var notifiedCopyIdentifier: String? {
        get { self.string(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Clears the open date of a notification that's closing, and says whether to remove it.
    /// If a newer copy's notification took its place meanwhile, both that notification and its open date stay.
    func closeCopyNotification(for copyIdentifier: String?, openedAt openDate: Date) -> Bool
    {
        if self.copyNotificationOpenDate == openDate { self.copyNotificationOpenDate = nil }
        return copyIdentifier == self.notifiedCopyIdentifier
    }

    /// When the pasteboard was last read outside the app and its copy saved.
    @objc dynamic var lastBackgroundReadDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// When the automation last passed on a copy, which shows that it's set up and works.
    @objc dynamic var lastAutomaticSaveDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// When a copy last went unsaved because nothing read it in time.
    @objc dynamic var lastMissedCopyDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// The date of the newest clipping saved by a shortcut, which can hold fewer formats than the copy did.
    @objc dynamic var lastShortcutClippingDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// When a shortcut last read a copy that is now in the history.
    @objc dynamic var lastShortcutReadDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether opening the app pastes a copy again to add formatting that the shortcut didn't get.
    @objc dynamic var pastesMissingFormatting: Bool {
        get { self.object(forKey: #function) as? Bool ?? true }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether that copy was saved as an image or formatted text, rather than as words or a link.
    @objc dynamic var lastShortcutReadWasRich: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether the note about replacing an older shortcut is done with, because the new one has run or the note was closed.
    @objc dynamic var hidesOldShortcutNote: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether to say that the person's shortcut no longer saves images. Until build 24 one action took everything.
    /// The new shortcut checks each copy before it saves, so one that has saved without ever checking is an older one.
    var needsOldShortcutNote: Bool {
        self.backgroundSavingMethod == .automatic && self.lastShortcutClippingDate != nil && !self.hidesOldShortcutNote
    }

    /// What the newest clipping held, if it was deleted for good. The copy can still be on the pasteboard then, and reading
    /// it again mustn't bring it back. These are hashes, and the next clipping saved clears them.
    @objc dynamic var deletedCopyDigests: [String] {
        get { self.stringArray(forKey: #function) ?? [] }
        set { self.set(newValue.isEmpty ? nil : newValue, forKey: #function) }
    }

    /// Copies announced with a notification that nothing saved in time.
    @objc dynamic var missedCopyCount: Int {
        get { self.integer(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Forgets the copies that may be missing, so nothing says that one was missed until the next time.
    func clearMissedCopies()
    {
        self.missedCopyCount = 0
        self.lastMissedCopyDate = nil
    }

    /// Skips text that looks like a password, a key or a sign-in code. See `PrivateCopy`.
    @objc dynamic var skipsLikelySecrets: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Saves sign-in codes for a few minutes only, even when other likely secrets are skipped.
    @objc dynamic var deletesSignInCodes: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Takes the trackers out of a copied link before it's saved. See `LinkCleaner`.
    @objc dynamic var cleansLinks: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether copying a text or link that's in the history already moves it to the top, instead of saving it twice.
    @objc dynamic var movesRepeatedCopies: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Whether copying a clipping leaves the formatting of its text behind.
    @objc dynamic var copiesPlainText: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// Until when nothing is saved. The distant future means until the person resumes.
    @objc dynamic var savingPauseEndDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// When the app last looked at the pasteboard while it was open. A copy it finds later was made after this.
    @objc dynamic var pasteboardCheckDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// When the statistics in Diagnostics were last reset. They leave out anything before then.
    @objc dynamic var statisticsStartDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }

    /// Records a content-free ledger of capture events into the App Group, which the statistics in Diagnostics are
    /// counted from, and the app's own log. See `CaptureLedger`.
    @objc dynamic var captureDiagnosticsEnabled: Bool {
        get { self.bool(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// The pasteboard change count of the most recently saved clipping, shared
    /// across the app and its extensions so a change count is only saved once.
    /// A value of 0 means nothing has been saved yet.
    @objc dynamic var lastSavedChangeCount: Int {
        get { self.integer(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }

    /// When `lastSavedChangeCount` was recorded. Change counts start over when the device restarts.
    @objc dynamic var lastSavedChangeCountDate: Date? {
        get { self.object(forKey: #function) as? Date }
        set { self.set(newValue, forKey: #function) }
    }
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
        // The end date stays, because the app may still have to tell which copies were made during the pause.
        self.savingPauseEndDate = min(Date(), self.savingPauseEndDate ?? Date())
    }

    enum PausedCopyAnswer
    {
        case save
        case skip
        /// The copy could be from the pause or from after it.
        case unknown
    }

    /// Whether to save the current copy, given the last pause. iOS doesn't say when a copy was made.
    ///
    /// - Parameter heardDate: When the app last heard of a copy, or nil if it hasn't since it started. iOS can suspend the
    ///   app, so a newer copy may have gone unheard. Only one heard after the pause is sure to be from after it.
    func pausedCopyAnswer(heardAt heardDate: Date?) -> PausedCopyAnswer
    {
        guard !self.isSavingPaused else { return .skip }

        let lastSureDate = max(self.pasteboardCheckDate ?? .distantPast, heardDate ?? .distantPast)
        guard let pauseEndDate = self.savingPauseEndDate, pauseEndDate >= lastSureDate else { return .save }
        return .unknown
    }

    func registerAppDefaults()
    {
        self.register(defaults: [
            #keyPath(UserDefaults.historyLimit): HistoryLimit._100.rawValue,
            #keyPath(UserDefaults.maximumClippingSize): 10 * .bytesPerMegabyte,
            #keyPath(UserDefaults.generateLinkPreviews): true,
            #keyPath(UserDefaults.usesSmartCategories): true,
            #keyPath(UserDefaults.movesRepeatedCopies): true,
            #keyPath(UserDefaults.usesPasteboardDaemonReader): true,
            #keyPath(UserDefaults.captureDiagnosticsEnabled): true
        ])

        self.chooseBackgroundSavingMethodIfNeeded()
    }
}
