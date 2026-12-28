import Foundation
import Testing

@testable import ClipboardKit

struct PendingCopiesTests
{
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func oneReadSavesOnlyTheNewestOfSeveralCopies()
    {
        var pending = PendingCopies()
        for offset in [0.0, 1, 2] { _ = pending.add(date: self.start + offset) }

        let result = pending.settle(readAt: self.start + 1.5)
        #expect(result.settled.count == 2)
        #expect(result.missedCount == 1)
        #expect(pending.copies.map(\.date) == [self.start + 2])
    }

    @Test func repeatedWritesCountAsOneCopy()
    {
        var pending = PendingCopies()
        #expect(pending.add(date: self.start) != nil)
        #expect(pending.add(date: self.start + 0.1) == nil)
        #expect(pending.settle(readAt: self.start + 1).missedCount == 0)
    }

    @Test func aSettledCopyDoesNotExpire()
    {
        var pending = PendingCopies()
        let copy = pending.add(date: self.start)!
        _ = pending.settle(readAt: self.start + 1)
        #expect(pending.expire(copy) == false)
    }

    @Test func openingTheAppReadsOnlyWhatTheShortcutDidNotSave()
    {
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(defaults.shortcutCopyState(heardAt: self.start, offersRichFormats: false) == .noShortcut)

        defaults.markShortcutRead(startedAt: self.start + 2, isRich: false)
        #expect(defaults.shortcutCopyState(heardAt: self.start, offersRichFormats: false) == .saved)
        #expect(defaults.shortcutCopyState(heardAt: nil, offersRichFormats: false) == .notHeard)
        #expect(defaults.shortcutCopyState(heardAt: self.start + 1.8, offersRichFormats: false) == .tooSoon)
        #expect(defaults.shortcutCopyState(heardAt: self.start + 5, offersRichFormats: false) == .notSaved)
        #expect(defaults.shortcutCopyState(heardAt: self.start, offersRichFormats: true) == .formattingMissing)

        defaults.markShortcutRead(startedAt: self.start + 3, isRich: true)
        #expect(defaults.shortcutCopyState(heardAt: self.start, offersRichFormats: true) == .saved)
        #expect(defaults.shortcutCopyState(heardAt: self.start + 2.065, offersRichFormats: true) == .saved, "A fast run, as an iPhone logged it")
    }

    @Test func openingTheAppGivesTheShortcutAMomentToFinish()
    {
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.backgroundSavingMethod = .automatic
        #expect(defaults.shortcutWait(for: .notSaved, heardAt: self.start, now: self.start + 1) == 3)
        #expect(defaults.shortcutWait(for: .notSaved, heardAt: self.start, now: self.start + 4) == nil)
        #expect(defaults.shortcutWait(for: .notHeard, heardAt: nil, now: self.start) == nil)
        #expect(defaults.shortcutWait(for: .noShortcut, heardAt: self.start, now: self.start) == nil)

        defaults.backgroundSavingMethod = .banner
        #expect(defaults.shortcutWait(for: .notSaved, heardAt: self.start, now: self.start) == nil)
    }
}
