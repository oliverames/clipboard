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

        #expect(!defaults.hasShortcutSavedCopy(heardAt: self.start, offersRichFormats: false))

        defaults.markShortcutRead(startedAt: self.start + 2, isRich: false)
        #expect(defaults.hasShortcutSavedCopy(heardAt: self.start, offersRichFormats: false))
        #expect(!defaults.hasShortcutSavedCopy(heardAt: nil, offersRichFormats: false), "The app wasn't running for the copy")
        #expect(!defaults.hasShortcutSavedCopy(heardAt: self.start + 1.8, offersRichFormats: false), "A newer copy")
        #expect(!defaults.hasShortcutSavedCopy(heardAt: self.start, offersRichFormats: true), "Only the address was saved")

        defaults.markShortcutRead(startedAt: self.start + 3, isRich: true)
        #expect(defaults.hasShortcutSavedCopy(heardAt: self.start, offersRichFormats: true))
    }
}
