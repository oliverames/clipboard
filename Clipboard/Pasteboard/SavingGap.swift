//
//  SavingGap.swift
//  Clipboard
//
//  Finds out when the app wasn't running, such as after iOS ended it, so the history can say that copies may be missing.
//

import CoreLocation
import Foundation

import ClipboardKit

struct SavingGap: Codable
{
    var startDate: Date
    var endDate: Date

    var message: String {
        let interval = (self.startDate ..< self.endDate).formatted(date: .abbreviated, time: .shortened)
        return String(format: NSLocalizedString("Clipboard wasn't running, so it saved nothing you copied then: %@.", comment: "[date and time range]"), interval)
    }

    private static let heartbeatInterval: TimeInterval = 60

    /// A gap the person hasn't dismissed yet.
    static var current: SavingGap? {
        get { UserDefaults.standard.data(forKey: "SavingGap").flatMap { try? JSONDecoder().decode(SavingGap.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "SavingGap") }
    }

    private static var lastRunningDate: Date? {
        get { UserDefaults.standard.object(forKey: "LastRunningDate") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "LastRunningDate") }
    }

    /// Notes how long the app wasn't running, and starts keeping track of when it is. Call this once, at launch.
    static func startTracking()
    {
        let now = Date()
        let defaults = UserDefaults.shared

        if let lastRunningDate = self.lastRunningDate, now.timeIntervalSince(lastRunningDate) > 2 * self.heartbeatInterval,
           defaults.hasCompletedOnboarding, defaults.backgroundSavingMethod != .off, !defaults.isSavingPaused,
           CLLocationManager().authorizationStatus == .authorizedAlways
        {
            self.current = SavingGap(startDate: self.current?.startDate ?? lastRunningDate, endDate: now)
        }

        self.lastRunningDate = now

        let timer = Timer(timeInterval: self.heartbeatInterval, repeats: true) { _ in self.lastRunningDate = Date() }
        timer.tolerance = self.heartbeatInterval / 4
        RunLoop.main.add(timer, forMode: .common)
    }
}
