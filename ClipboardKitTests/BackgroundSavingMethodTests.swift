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

    @Test func aBannerIsTheDefaultUnlessTheShortcutWorks()
    {
        self.withDefaults { defaults in
            defaults.registerAppDefaults()
            #expect(defaults.backgroundSavingMethod == .banner)

            // A swiped banner sets this date too, and mustn't change the method.
            defaults.lastAutomaticSaveDate = Date()
            defaults.registerAppDefaults()
            #expect(defaults.backgroundSavingMethod == .banner)
        }

        self.withDefaults { defaults in
            defaults.lastAutomaticSaveDate = Date()
            defaults.registerAppDefaults()
            #expect(defaults.backgroundSavingMethod == .automatic)
        }
    }
}
