import Foundation
import Testing

@testable import ClipboardKit

struct BackgroundSavingMethodTests
{
    private let suiteName = "BackgroundSavingMethodTests-\(UUID().uuidString)"

    private func withDefaults(_ body: (UserDefaults) -> Void)
    {
        let defaults = UserDefaults(suiteName: self.suiteName)!
        defer { defaults.removePersistentDomain(forName: self.suiteName) }
        body(defaults)
    }

    @Test(arguments: [
        (BackgroundSavingMethod.automatic, [SavingRoute.app, .shortcut, .captureExtension]),
        (.banner, [.app, .notification]),
        (.off, [.app])
    ])
    func onlyTheChosenMethodSaves(_ method: BackgroundSavingMethod, _ routes: [SavingRoute])
    {
        self.withDefaults { defaults in
            defaults.backgroundSavingMethod = method
            #expect(SavingRoute.allCases.filter(defaults.allowsSaving) == routes)

            defaults.pauseSaving(until: .distantFuture)
            #expect(!SavingRoute.allCases.contains(where: defaults.allowsSaving))
        }
    }

    /// The app often hears a copy but can't tell which one, so the pause's own dates decide.
    @Test func aCopyIsOnlySkippedForThePauseItWasMadeIn()
    {
        self.withDefaults { defaults in
            #expect(defaults.pausedCopyAnswer(heardAt: nil) == .save, "There was never a pause")

            let beforePause = Date(timeIntervalSinceNow: -60)
            defaults.pasteboardCheckDate = beforePause
            defaults.pauseSaving(until: .distantFuture)
            #expect(defaults.pausedCopyAnswer(heardAt: beforePause) == .skip)

            defaults.resumeSaving()
            let pauseEnd = defaults.savingPauseEndDate ?? .distantPast
            #expect(defaults.pausedCopyAnswer(heardAt: beforePause) == .unknown, "iOS may have suspended the app, which hears nothing then")
            #expect(defaults.pausedCopyAnswer(heardAt: pauseEnd) == .unknown, "It could still be from the pause")
            #expect(defaults.pausedCopyAnswer(heardAt: nil) == .unknown, "The app was closed when it was made")
            #expect(defaults.pausedCopyAnswer(heardAt: pauseEnd + 1) == .save, "It was made after the pause")

            defaults.pasteboardCheckDate = pauseEnd + 1
            #expect(defaults.pausedCopyAnswer(heardAt: nil) == .save, "The app has looked since the pause")
        }
    }

    /// The keys are written out because earlier builds stored them. Renaming one would lose the choice.
    @Test(arguments: [
        (["usesCopyNotifications": true], BackgroundSavingMethod.automatic),
        (["usesCopyNotifications": true, "showsCopyBanners": true], .banner),
        (["usesCopyNotifications": false], .off),
        (["usesCopyNotifications": false, "showsCopyBanners": true], .off)
    ])
    func anUpdateKeepsTheChoice(_ stored: [String: Bool], _ method: BackgroundSavingMethod)
    {
        self.withDefaults { defaults in
            stored.forEach { defaults.set($1, forKey: $0) }
            defaults.set(25, forKey: "historyLimit")

            defaults.registerAppDefaults()

            #expect(defaults.backgroundSavingMethod == method)
            #expect(defaults.historyLimit == ._25)
        }
    }

    /// Swiping a banner sets the same date as the shortcut does, so the date says nothing about the method.
    @Test(arguments: [nil, Date()])
    func aBannerIsTheDefault(_ lastSaveDate: Date?)
    {
        self.withDefaults { defaults in
            defaults.lastAutomaticSaveDate = lastSaveDate
            defaults.registerAppDefaults()
            #expect(defaults.backgroundSavingMethod == .banner)
        }
    }

    @Test func onlyAnOlderShortcutGetsTheNote()
    {
        self.withDefaults { defaults in
            defaults.backgroundSavingMethod = .automatic
            #expect(!defaults.needsOldShortcutNote, "No shortcut has saved anything")

            defaults.lastShortcutClippingDate = Date()
            #expect(defaults.needsOldShortcutNote)

            defaults.backgroundSavingMethod = .banner
            #expect(!defaults.needsOldShortcutNote)

            defaults.backgroundSavingMethod = .automatic
            defaults.hidesOldShortcutNote = true
            #expect(!defaults.needsOldShortcutNote)
        }
    }

    /// Holding one notification open while the next copy arrived used to remove the new copy's notification.
    @Test func closingANotificationLeavesANewerOne()
    {
        self.withDefaults { defaults in
            let firstOpenDate = Date(), secondOpenDate = firstOpenDate.addingTimeInterval(5)

            defaults.notifiedCopyIdentifier = "first"
            defaults.copyNotificationOpenDate = firstOpenDate
            defaults.notifiedCopyIdentifier = "second"
            defaults.copyNotificationOpenDate = secondOpenDate

            #expect(!defaults.closeCopyNotification(for: "first", openedAt: firstOpenDate))
            #expect(defaults.copyNotificationOpenDate == secondOpenDate)

            #expect(defaults.closeCopyNotification(for: "second", openedAt: secondOpenDate))
            #expect(defaults.copyNotificationOpenDate == nil)
        }
    }
}
