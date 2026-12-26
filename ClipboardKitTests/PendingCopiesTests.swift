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
}
