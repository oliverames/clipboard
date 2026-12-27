import Foundation
import Testing

@testable import ClipboardKit

struct ShortcutFileRequestsTests
{
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func overlappingRunsEachGetTheirOwnTime()
    {
        var requests = ShortcutFileRequests()
        requests.add(self.start)
        requests.add(self.start + 5)
        #expect(requests.take(at: self.start + 6) == .allowed(self.start))
        #expect(requests.take(at: self.start + 7) == .allowed(self.start + 5))
    }

    @Test func aStoppedRunDoesNotHoldBackTheNext()
    {
        var requests = ShortcutFileRequests()
        requests.add(self.start)
        requests.add(self.start + 70)
        #expect(requests.take(at: self.start + 71) == .allowed(self.start + 70))
    }

    @Test func aLateAnswerIsNotAWrongSetup()
    {
        var requests = ShortcutFileRequests()
        requests.add(self.start)
        #expect(requests.take(at: self.start + 150) == .late)
        #expect(requests.take(at: self.start + 151) == .notRequested)
    }

    @Test func anActionWithoutACheckIsAWrongSetup()
    {
        var requests = ShortcutFileRequests()
        #expect(requests.take(at: self.start) == .notRequested)

        requests.add(self.start)
        _ = requests.take(at: self.start + 1)
        #expect(requests.take(at: self.start + 200) == .notRequested)
    }
}
