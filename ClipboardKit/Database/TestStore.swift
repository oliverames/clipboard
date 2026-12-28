//
//  TestStore.swift
//  ClipboardKit
//
//  Keeps tests on a phone away from the person's clippings and settings. The app and its extensions all follow a file in
//  the App Group, because only the app can be launched with an environment variable.
//

import Foundation

public enum TestStore
{
    private static var directoryURL: URL? {
        Bundle.main.appGroups.first.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    /// The person's settings, put away while tests run. Tests run for as long as this file exists.
    private static var settingsURL: URL? { self.directoryURL?.appendingPathComponent("Settings Before Tests.plist") }

    /// Where test clippings and logs go.
    static var testDirectoryURL: URL? { self.directoryURL?.appendingPathComponent("Tests", isDirectory: true) }

    public static let isActive: Bool = {
        #if DEBUG
        return TestStore.settingsURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        #else
        return false
        #endif
    }()

    /// What tests start without. Every other setting starts as it is, and goes back to that afterward.
    private static let clearedKeys = ["previousHistoryToken", "deletedCopyDigests", "missedCopyCount", "lastMissedCopyDate", "lastAutomaticSaveDate", "statisticsStartDate", "SavingGap", "LastRunningDate"]

    /// Starts or ends tests. Call this at launch, before anything uses the store or the settings.
    ///
    /// `CLIPBOARD_TEST_STORE=1` starts them and `0` ends them. Without either they go on, so opening the app during a test
    /// doesn't end it. A release build always ends them.
    public static func update()
    {
        guard let appGroup = Bundle.main.appGroups.first, let settingsURL = self.settingsURL, let testDirectoryURL = self.testDirectoryURL else { return }
        let hasStarted = FileManager.default.fileExists(atPath: settingsURL.path)

        #if DEBUG
        let request = ProcessInfo.processInfo.environment["CLIPBOARD_TEST_STORE"]
        #else
        let request = "0"
        #endif

        do
        {
            if request == "1", !hasStarted
            {
                // Without the settings to put back later, tests would change the real ones.
                guard let settings = UserDefaults.standard.persistentDomain(forName: appGroup), !settings.isEmpty else { return NSLog("Couldn't read the settings, so the test store stays off.") }
                try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0).write(to: settingsURL, options: .atomic)
                UserDefaults.standard.setPersistentDomain(settings.filter { !self.clearedKeys.contains($0.key) }, forName: appGroup)
                try FileManager.default.createDirectory(at: testDirectoryURL, withIntermediateDirectories: true)
            }
            else if request == "0", hasStarted
            {
                guard let settings = try PropertyListSerialization.propertyList(from: Data(contentsOf: settingsURL), format: nil) as? [String: Any] else { return }
                // The app was running, though not for the person, so the time the tests took isn't a gap.
                UserDefaults.standard.setPersistentDomain(settings.filter { $0.key != "LastRunningDate" }, forName: appGroup)
                try FileManager.default.removeItem(at: settingsURL)
                try? FileManager.default.removeItem(at: testDirectoryURL)
            }
        }
        catch
        {
            NSLog("Couldn't switch the test store: %@", String(describing: error))
        }
    }
}
