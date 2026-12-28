//
//  SettingsViewController.swift
//  Clipboard
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import SwiftUI
import CoreLocation
import WidgetKit

import ClipboardKit

extension Notification.Name
{
    /// Posted when a setting that changes how the history draws changes.
    static let settingsDidChange = Notification.Name("SettingsDidChangeNotification")
}

class SettingsViewController: ReservedRegionHostingController<AnyView>
{
    /// Called when the person asks to see the setup steps again.
    var onShowSetupGuide: (() -> Void)?

    init()
    {
        super.init(rootView: AnyView(EmptyView()))

        self.rootView = AnyView(SettingsView(onShowSetupGuide: { [weak self] in
            self?.onShowSetupGuide?()
        }))
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The shortcut's setup page on its own, for the note above the history.
class ShortcutSetupViewController: ReservedRegionHostingController<AnyView>
{
    init()
    {
        super.init(rootView: AnyView(EmptyView()))

        self.rootView = AnyView(NavigationStack {
            AutomationSetupView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", role: .confirm) { [weak self] in self?.dismiss(animated: true) }
                    }
                }
        })
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }
}

struct SettingsView: View
{
    var onShowSetupGuide: () -> Void

    @Environment(\.dismiss)
    private var dismiss

    @State private var historyLimit = UserDefaults.shared.historyLimit
    @State private var generateLinkPreviews = UserDefaults.shared.generateLinkPreviews
    @State private var usesSmartCategories = UserDefaults.shared.usesSmartCategories
    @State private var savingMethod = UserDefaults.shared.backgroundSavingMethod
    @State private var backgroundSavingStatus: BackgroundSavingStatus?
    @State private var notificationAdvice: String?
    @State private var missedCopyCount = UserDefaults.shared.missedCopyCount
    @State private var skipsLikelySecrets = UserDefaults.shared.skipsLikelySecrets
    @State private var deletesSignInCodes = UserDefaults.shared.deletesSignInCodes
    @State private var cleansLinks = UserDefaults.shared.cleansLinks
    @State private var isClearingRecent = false
    @State private var showsInSpotlight = UserDefaults.shared.showsInSpotlight
    @ObservedObject private var cloudSync = CloudSync.shared
    @State private var syncsWithICloud = UserDefaults.shared.syncsWithICloud
    @State private var isDeletingFromICloud = false
    @State private var iCloudDeletionError: String?
    @State private var allowsShortcutsHistory = UserDefaults.shared.allowsShortcutsHistory
    @State private var locationStatus = CLLocationManager().authorizationStatus

    /// Whether the Clipboard widget is on the Home Screen. Nil until the system answers.
    @State private var hasWidget: Bool?
    @AppStorage(CrashReporting.preferenceKey) private var shareCrashReports = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { HowItWorksView() } label: { Label("How Clipboard Works", systemImage: "questionmark.circle") }
                } footer: {
                    Text("Clipboard uses private parts of iOS that App Store apps can't. See which, and what each is for.")
                }

                Section {
                    Picker("When Clipboard Is Closed", selection: self.$savingMethod) {
                        ForEach(BackgroundSavingMethod.allCases, id: \.self) { method in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(method.title)
                                Text(method.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(method)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("When Clipboard Is Closed")
                } footer: {
                    Text("Clipboard only saves in the way you choose here. The first two need notifications, because iOS hides copies from a closed app: its notification shows the banner or starts the shortcut. It never says what you copied, and it goes away by itself. Whichever you choose, opening Clipboard saves the latest copy.")
                }

                Section {
                    if let problem = self.backgroundSavingStatus?.notificationProblem
                    {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(problem, systemImage: "bell.slash.fill")
                            Button("Turn On Notifications", action: self.turnOnNotifications)
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 4)
                    }

                    if let notificationAdvice = self.notificationAdvice
                    {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(notificationAdvice, systemImage: "bell.badge")
                                .font(.subheadline)
                            Button("Notification Settings", action: self.turnOnNotifications)
                                .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }

                    if let status = self.backgroundSavingStatus
                    {
                        LabeledContent {
                            if case .on(let lastSaved?) = status
                            {
                                Text(lastSaved, format: Calendar.current.isDateInToday(lastSaved) ? .dateTime.hour().minute() : .dateTime.month().day())
                                    .accessibilityLabel(Text("Last saved \(lastSaved.formatted(date: .abbreviated, time: .shortened))"))
                            }
                        } label: {
                            Label {
                                Text(status.title)
                            } icon: {
                                Image(systemName: status.symbolName)
                                    .foregroundStyle(status.isOn ? .green : (status == .off ? .secondary : .orange))
                            }
                        }
                    }

                    LabeledContent {
                        Text(self.locationStatusText)
                            .foregroundStyle(self.locationStatus == .authorizedAlways ? .green : .orange)
                    } label: {
                        Label("Location Access", systemImage: "location.fill")
                    }

                    LabeledContent {
                        if let hasWidget = self.hasWidget
                        {
                            Text(hasWidget ? "Added" : "Optional")
                                .foregroundStyle(hasWidget ? .green : .secondary)
                        }
                    } label: {
                        Label("Clipboard Widget", systemImage: "square.grid.2x2.fill")
                    }

                    if self.savingMethod == .automatic
                    {
                        NavigationLink { AutomationSetupView() } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Set Up the Shortcut")
                                    if UserDefaults.shared.needsOldShortcutNote
                                    {
                                        Text("Images need the new shortcut")
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: "square.2.layers.3d")
                            }
                        }
                    }

                    if self.savingMethod != .off
                    {
                        if self.missedCopyCount > 0
                        {
                            LabeledContent {
                                Button("Clear") {
                                    UserDefaults.shared.clearMissedCopies()
                                    NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
                                }
                            } label: {
                                Label(self.missedCopyCount == 1 ? "1 copy may be missing" : "\(self.missedCopyCount) copies may be missing", systemImage: "exclamationmark.triangle")
                            }
                        }
                    }

                    // The app can't read the paste setting, so this is always here to check it.
                    Button("Location and Paste Settings", systemImage: "gear", action: self.openSystemSettings)

                } header: {
                    Text("Background Capture")
                } footer: {
                    Text("Always location access keeps Clipboard running, so it hears each copy through a private part of iOS. Your location is never saved.")
                }

                Section {
                    Picker(selection: self.$historyLimit) {
                        ForEach(HistoryLimit.allCases, id: \.self) { limit in
                            Text("Last \(limit.rawValue)").tag(limit)
                        }
                    } label: {
                        Label("Keep Clippings", systemImage: "clock")
                    }

                    Button("Clear Last 15 Minutes", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90", role: .destructive) { self.isClearingRecent = true }
                        .confirmationDialog("Delete What You Copied in the Last 15 Minutes?", isPresented: self.$isClearingRecent, titleVisibility: .visible) {
                            Button("Delete", role: .destructive, action: self.clearRecentClippings)
                        } message: {
                            Text("Pinned clippings, favorites and clippings in a list stay. You can't undo this.")
                        }
                } header: {
                    Text("History")
                } footer: {
                    Text("Pinned clippings, favorites and clippings in a list are always kept. Others past the limit stay in Older Clippings for up to 30 days, or less if they take a lot of space.")
                }

                Section {
                    Toggle(isOn: self.$syncsWithICloud) {
                        Label("Sync with iCloud", systemImage: "icloud")
                    }

                    if self.syncsWithICloud
                    {
                        LabeledContent("Status") { Text(self.cloudSync.status.title) }

                        Button("Delete from iCloud", systemImage: "trash", role: .destructive) { self.isDeletingFromICloud = true }
                            .confirmationDialog("Delete Your Clippings from iCloud?", isPresented: self.$isDeletingFromICloud, titleVisibility: .visible) {
                                Button("Delete from iCloud", role: .destructive, action: self.deleteFromICloud)
                            } message: {
                                Text("Syncing turns off on all your devices, and each one keeps the clippings it has. You can't undo this.")
                            }
                    }

                    if let error = self.iCloudDeletionError { Text(error).font(.footnote).foregroundStyle(.red) }
                } footer: {
                    Text("Keeps your history and lists the same on your devices, in your private iCloud storage. Sign-in codes and locked lists stay on this device. Locking a list takes its clippings out of iCloud and off your other devices.")
                }

                Section {
                    Toggle(isOn: self.$skipsLikelySecrets) {
                        Label("Skip Passwords and Codes", systemImage: "key")
                    }

                    Toggle(isOn: self.$deletesSignInCodes) {
                        Label("Keep Sign-In Codes for 5 Minutes", systemImage: "timer")
                    }
                } footer: {
                    Text("Doesn't save text that looks like a password, a key or a sign-in code. It's a guess: it catches most random passwords and codes but not ones made of plain words, and it can skip other text by mistake. Copies an app marks as private are always skipped when iOS shows the mark, but Shortcuts doesn't pass it on.\n\nWith the second switch on, a sign-in code is saved, then deleted after 5 minutes or when you copy it from Clipboard. It never goes to the Trash. Pin it to keep it.")
                }

                Section {
                    Toggle(isOn: self.$cleansLinks) {
                        Label("Clean Copied Links", systemImage: "eraser")
                    }
                } footer: {
                    Text("Removes the parts of a link that track who shared it before saving it. What's on the clipboard doesn't change until you copy the link from here.")
                }

                Section {
                    Toggle(isOn: self.$usesSmartCategories) {
                        Label("Smart Categories", systemImage: "sparkles")
                    }
                } footer: {
                    Text(["Sorts clippings by what they're about, such as orders, places or contacts. This happens on your device, and nothing you copy is sent anywhere.", self.usesSmartCategories ? SmartCategorizer.unavailableReason : nil].compactMap { $0 }.joined(separator: " "))
                }

                Section {
                    Toggle(isOn: self.$generateLinkPreviews) {
                        Label("Link Previews", systemImage: "link")
                    }
                } footer: {
                    Text("Downloads each copied page's title and icon. Opening a link this way can count as a visit, or use up a one-time link.")
                }

                Section {
                    NavigationLink { CustomFiltersView() } label: { Label("My Filters", systemImage: "camera.filters") }
                } footer: {
                    Text("Your own changes for Copy As, such as finding and replacing text.")
                }

                Section {
                    Toggle(isOn: self.$showsInSpotlight) {
                        Label("Show in Spotlight", systemImage: "magnifyingglass")
                    }
                } footer: {
                    Text("Finds clippings when you search from the Home Screen. Sign-in codes and text that looks like a password stay out.")
                }

                Section {
                    Toggle(isOn: self.$allowsShortcutsHistory) {
                        Label("Allow Shortcuts Access", systemImage: "square.2.layers.3d")
                    }
                } footer: {
                    Text("Lets shortcuts get your newest text clipping, or the next one from the Paste Stack. It only works while your iPhone is unlocked.")
                }

                Section {
                    NavigationLink { DiagnosticsView() } label: { Label("Diagnostics", systemImage: "stethoscope") }

                    // On unless turned off. A build without a DSN can't report, so the switch says so.
                    Toggle(isOn: Binding(
                        get: { CrashReporting.isConfigured && self.shareCrashReports },
                        set: { self.shareCrashReports = $0; CrashReporting.setEnabled($0) }
                    )) {
                        Label("Share Crash Reports", systemImage: "ladybug")
                    }
                    .disabled(!CrashReporting.isConfigured)
                } footer: {
                    Text(CrashReporting.isConfigured
                        ? "Diagnostics is a record of recent capture attempts, for troubleshooting. Crash reports send crash, freeze and error details so problems can be fixed. They never include what you copied, your clippings' titles, links or file names, your location, or your IP address."
                        : "Diagnostics is a record of recent capture attempts, for troubleshooting. This build doesn't include crash reporting.")
                }

                Section {
                    Button("Setup Guide", systemImage: "list.number", action: self.onShowSetupGuide)
                    Link(destination: URL(string: "https://github.com/rileytestut/Clip")!) {
                        Label("Based on Clip by Riley Testut", systemImage: "heart")
                    }
                } footer: {
                    Text(self.versionText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) {
                        self.dismiss()
                    }
                }
            }
        }
        .onChange(of: self.historyLimit) { _, value in
            UserDefaults.shared.historyLimit = value
            Haptics.selection()
        }
        .onChange(of: self.generateLinkPreviews) { _, value in
            UserDefaults.shared.generateLinkPreviews = value
        }
        .onChange(of: self.usesSmartCategories) { _, value in
            UserDefaults.shared.usesSmartCategories = value
            SmartCategorizer.shared.run()
            NotificationCenter.default.post(name: .settingsDidChange, object: nil)
        }
        .onChange(of: self.savingMethod) { _, value in
            UserDefaults.shared.backgroundSavingMethod = value
            ApplicationMonitor.shared.updateLocation()
            Haptics.selection()

            Task {
                if value != .off { await CopyNotifier.shared.requestAuthorization() }
                await self.updateNotificationStatus()
                NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
            }
        }
        .onChange(of: self.skipsLikelySecrets) { _, value in
            UserDefaults.shared.skipsLikelySecrets = value
        }
        .onChange(of: self.deletesSignInCodes) { _, value in
            UserDefaults.shared.deletesSignInCodes = value
        }
        .onChange(of: self.cleansLinks) { _, value in
            UserDefaults.shared.cleansLinks = value
        }
        .onChange(of: self.syncsWithICloud) { _, value in
            guard value != UserDefaults.shared.syncsWithICloud else { return }
            self.iCloudDeletionError = nil
            CloudSync.shared.setEnabled(value)
        }
        .onChange(of: self.cloudSync.status) {
            // Another device or a change of account can turn it off.
            self.syncsWithICloud = UserDefaults.shared.syncsWithICloud
        }
        .onChange(of: self.showsInSpotlight) { _, value in
            UserDefaults.shared.showsInSpotlight = value
            SpotlightIndexer.shared.update()
        }
        .onChange(of: self.allowsShortcutsHistory) { _, value in
            UserDefaults.shared.allowsShortcutsHistory = value
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            self.locationStatus = CLLocationManager().authorizationStatus
            self.missedCopyCount = UserDefaults.shared.missedCopyCount
            Task { await self.updateStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .backgroundSavingDidChange).receive(on: RunLoop.main)) { _ in
            // Resetting the statistics clears these too.
            self.missedCopyCount = UserDefaults.shared.missedCopyCount
            Task { await self.updateNotificationStatus() }
        }
        .task { await self.updateStatus() }
    }

    private func updateStatus() async
    {
        await self.updateNotificationStatus()

        guard let configurations = try? await WidgetCenter.shared.currentConfigurations() else { return }
        self.hasWidget = !configurations.isEmpty
    }

    private func updateNotificationStatus() async
    {
        self.backgroundSavingStatus = await .current()
        self.notificationAdvice = await BackgroundSavingStatus.notificationAdvice()
    }

    private var locationStatusText: String {
        switch self.locationStatus
        {
        case .authorizedAlways: return NSLocalizedString("On", comment: "")
        case .authorizedWhenInUse: return NSLocalizedString("Needs Always", comment: "")
        case .denied, .restricted: return NSLocalizedString("Off", comment: "")
        default: return NSLocalizedString("Not Set Up", comment: "")
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return String(format: NSLocalizedString("Clipboard %@ (%@)", comment: "Clipboard [version] ([build])"), version, build)
    }

    private func turnOnNotifications()
    {
        Task {
            await CopyNotifier.shared.turnOnNotifications()
            await self.updateNotificationStatus()
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }
    }

    private func deleteFromICloud()
    {
        Task {
            do { try await CloudSync.shared.deleteFromICloud() }
            catch { self.iCloudDeletionError = error.localizedDescription }
            self.syncsWithICloud = UserDefaults.shared.syncsWithICloud
        }
    }

    private func clearRecentClippings()
    {
        let context = DatabaseManager.shared.persistentContainer.viewContext

        do
        {
            try DatabaseManager.shared.markForDeletion(copiedSince: Date().addingTimeInterval(-15 * 60), in: context)
            try DatabaseManager.shared.saveViewContext(canUndo: false)
            DatabaseManager.shared.purge()
            Haptics.warning()
        }
        catch
        {
            Diagnostics.shared.log("Failed to clear recent clippings: \(error)")
        }
    }

    private func openSystemSettings()
    {
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
    }
}

private extension BackgroundSavingMethod
{
    var title: LocalizedStringKey {
        switch self
        {
        case .automatic: return "Save by Itself (Experimental)"
        case .banner: return "Show a Banner"
        case .off: return "Don't Save"
        }
    }

    /// What the person will see.
    var detail: LocalizedStringKey {
        switch self
        {
        case .automatic: return "A shortcut you set up once saves each copy, and you don't do anything. It can miss copies made close together, and its notification may show."
        case .banner: return "A banner appears for each copy. Swipe down on it to save, or tap it to open Clipboard. Shortcuts that use Add Clipping save nothing."
        case .off: return "Nothing appears, and copies are only saved when you open Clipboard."
        }
    }
}

/// The finished shortcut that ships in the app. Builds made without signing it don't have one.
@MainActor private enum BundledShortcut
{
    static let url = Bundle.main.url(forResource: "Save Copy", withExtension: "shortcut")

    private static var documentController: UIDocumentInteractionController?

    /// Hands the shortcut to the Shortcuts app, which shows it with an Add Shortcut button.
    static func add()
    {
        guard let url else { return }

        UIApplication.shared.open(url) { isOpen in
            guard !isOpen, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }

            let documentController = UIDocumentInteractionController(url: url)
            self.documentController = documentController
            documentController.presentOpenInMenu(from: CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1), in: window, animated: true)
        }
    }
}

/// How to add the shortcut that saves copies by itself. iOS adds it with its automation off, and only the person can turn it on.
private struct AutomationSetupView: View
{
    var body: some View
    {
        Form {
            Section {
                Text("Clipboard's notifications have to stay on, because they start this shortcut. Without them, nothing is saved until you open Clipboard.")
            }

            if BundledShortcut.url != nil
            {
                Section {
                    Button { BundledShortcut.add() } label: { Label("Add the Shortcut", systemImage: "plus.square.on.square") }
                } footer: {
                    Text("Shortcuts opens. Tap **Add Shortcut** there. If you already have one named Save Copy, choose **Replace**.")
                }

                SetupSteps(header: "Then Turn It On", steps: [
                    "In the new shortcut, tap **Edit**.",
                    "At the top, tap the arrow beside **Clipboard**, and turn on **Enabled**. Leave **Notify** off. iOS doesn't let Clipboard do this for you.",
                    "If Shortcuts has any other shortcut or automation for Clipboard, even another Save Copy, delete it, so only this one saves your copies.",
                    "Copy some text in another app, then an image. If Shortcuts asks to share either with Clipboard, choose **Always Allow**."
                ], footer: "Leave about five seconds between copies. The shortcut needs time to read each one, so of two quick copies it may only save the second. The shortcut can't tell when an app marks a copy as private, so pause saving before you copy a password.")

                Section {
                    NavigationLink("Build It by Hand") {
                        Form { ManualSetupSteps() }
                            .navigationTitle("Build It by Hand")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
            else
            {
                ManualSetupSteps()
            }
        }
        .navigationTitle("Shortcut")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The steps of the bundled shortcut, for making it from nothing.
private struct ManualSetupSteps: View
{
    var body: some View
    {
        SetupSteps(header: "Links and Text", steps: [
            "In Shortcuts, make a new shortcut.",
            "In the action library, choose **Automation**, then **Notification**, and pick **Clipboard**. Keep **Enabled** on and **Notify** off, so nothing shows when it runs.",
            "Add the action **Get Clipboard**.",
            "Add Clipboard's action **Add Clipping**.",
            "Copy something in another app. If Shortcuts asks to use the clipboard, choose **Always Allow**."
        ], footer: "This much saves links and the words of formatted text, but no images.")

        SetupSteps(header: "Images and Formatting", steps: [
            "After **Get Clipboard**, add Clipboard's action **Is Image or Formatted Text**, then the action **If**.",
            "Drag **Add Clipping** between **Otherwise** and **End If**.",
            "Add Clipboard's action **Add Image or Formatted Text**, and drag it between **If** and **Otherwise**.",
            "Check that the content of all three Clipboard actions is **Clipboard**. To change one, tap it, choose **Clear Variable**, then touch and hold **Content**."
        ], footer: "Keep Add Image or Formatted Text between If and Otherwise. Anywhere else, Shortcuts opens links you copy, sometimes without asking, which can use up a one-time link. If it asks to load a website, choose Don't Allow and check these steps.")

        Section {
            Link(destination: URL(string: "shortcuts://create-shortcut")!) {
                Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
            }
        }
    }
}

private struct SetupSteps: View
{
    let header: LocalizedStringKey
    let steps: [LocalizedStringKey]
    let footer: LocalizedStringKey

    var body: some View
    {
        Section {
            ForEach(Array(self.steps.enumerated()), id: \.offset) { index, step in
                Label { Text(step) } icon: { Image(systemName: "\(index + 1).circle.fill") }
            }
        } header: {
            Text(self.header)
        } footer: {
            Text(self.footer)
        }
    }
}
