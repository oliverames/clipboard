//
//  PasteStackActivityController.swift
//  Clipboard
//
//  Keeps the Paste Stack's Live Activity in step with the stack. The keyboard and Shortcuts change the stack too,
//  but only the app can start a Live Activity, and only while it's on screen.
//

import ActivityKit
import CoreData
import CoreLocation
import UIKit

import ClipboardKit

@MainActor
final class PasteStackActivityController: NSObject
{
    static let shared = PasteStackActivityController()

    private let locationManager = CLLocationManager()
    private var task: Task<Void, Never>?

    /// Set until the stack ends, so that swiping the activity away keeps it away.
    private var wasShown = false

    func start()
    {
        self.locationManager.delegate = self

        // A clipping in the stack can be trashed, renamed or locked, which leaves the stack itself as it was.
        NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: DatabaseManager.shared.persistentContainer.viewContext, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }

        for name in [Notification.Name.backgroundSavingDidChange, UIApplication.didBecomeActiveNotification]
        {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
    }

    /// One change at a time, or an older one could land last.
    func update()
    {
        self.task = Task { [previous = self.task] in
            await previous?.value
            await self.apply()
        }
    }

    private func apply() async
    {
        let activities = Activity<PasteStackAttributes>.activities

        // Nothing to look up, which is nearly always so. This runs for every change in what's being saved.
        guard PasteStack.current.isActive || !activities.isEmpty || self.wasShown else { return }

        let context = DatabaseManager.shared.persistentContainer.viewContext
        guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else { return }

        guard let state = PasteStack.activityState(in: context) else
        {
            self.wasShown = false
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }

        let content = ActivityContent(state: state, staleDate: nil)
        if let activity = activities.first(where: { $0.activityState == .active })
        {
            self.wasShown = true
            if activity.content.state != state { await activity.update(content) }
        }
        // Without location access iOS suspends the app, and what the keyboard pastes would go unnoticed.
        else if UIApplication.shared.applicationState == .active, self.locationManager.authorizationStatus == .authorizedAlways, ActivityAuthorizationInfo().areActivitiesEnabled, !self.wasShown
        {
            self.wasShown = (try? Activity.request(attributes: PasteStackAttributes(), content: content)) != nil
        }
    }
}

extension PasteStackActivityController: CLLocationManagerDelegate
{
    /// Also called soon after launch, when the status is first known.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager)
    {
        Task { @MainActor in self.update() }
    }
}
