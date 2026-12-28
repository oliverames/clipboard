//
//  SettingsPages.swift
//  Clipboard
//
//  The pages behind the rows in Settings.
//

import CoreLocation
import SwiftUI
import WidgetKit

import ClipboardKit

struct SavingSettingsView: View
{
    @State private var method = UserDefaults.shared.backgroundSavingMethod
    @State private var pastesMissingFormatting = UserDefaults.shared.pastesMissingFormatting
    @State private var status: BackgroundSavingStatus?
    @State private var notificationAdvice: String?
    @State private var missedCopyCount = UserDefaults.shared.missedCopyCount
    @State private var locationStatus = CLLocationManager().authorizationStatus

    /// Whether the Clipboard widget is on the Home Screen. Nil until the system answers.
    @State private var hasWidget: Bool?

    var body: some View {
        Form {
            Section {
                if let status = self.status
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

                if let problem = self.status?.notificationProblem
                {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(problem)
                            .font(.subheadline)
                        Button("Turn On Notifications", action: self.turnOnNotifications)
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }

                if self.method != .off, self.missedCopyCount > 0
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

            Section {
                Picker("When Clipboard Is Closed", selection: self.$method) {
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
                Text("Opening Clipboard always saves the latest copy.")
            }

            if self.method == .automatic
            {
                Section {
                    NavigationLink { AutomationSetupView() } label: { Label("Set Up the Shortcut", systemImage: "square.2.layers.3d") }
                } footer: {
                    if UserDefaults.shared.needsOldShortcutNote { Text("Images need the new shortcut.") }
                }

                Section {
                    Toggle("Add Missing Formatting", isOn: self.$pastesMissingFormatting)
                        .onChange(of: self.pastesMissingFormatting) { _, value in UserDefaults.shared.pastesMissingFormatting = value }
                } footer: {
                    Text("Some apps give the shortcut only the words of a copy. Opening Clipboard then pastes it once more to add bold text, links and the like, and iOS shows that it pasted. Turn this off to keep just the words.")
                }
            }

            Section {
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

                // The app can't read the paste setting, so this is always here to check it.
                Button("Location and Paste Settings", systemImage: "gear") {
                    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                }
            } header: {
                Text("What It Uses")
            } footer: {
                Text("Always location access keeps Clipboard running, so it hears each copy through a private part of iOS. Your location is never saved.")
            }

            if let notificationAdvice = self.notificationAdvice
            {
                Section {
                    Button("Notification Settings", systemImage: "bell.badge", action: self.turnOnNotifications)
                } header: {
                    Text("Notifications")
                } footer: {
                    Text(notificationAdvice)
                }
            }
        }
        .onChange(of: self.method) { _, value in
            UserDefaults.shared.backgroundSavingMethod = value
            ApplicationMonitor.shared.updateLocation()
            Haptics.selection()

            Task {
                if value != .off { await CopyNotifier.shared.requestAuthorization() }
                await self.updateNotificationStatus()
                NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
            }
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

    private var locationStatusText: String {
        switch self.locationStatus
        {
        case .authorizedAlways: return NSLocalizedString("On", comment: "")
        case .authorizedWhenInUse: return NSLocalizedString("Needs Always", comment: "")
        case .denied, .restricted: return NSLocalizedString("Off", comment: "")
        default: return NSLocalizedString("Not Set Up", comment: "")
        }
    }

    private func updateStatus() async
    {
        await self.updateNotificationStatus()

        guard let configurations = try? await WidgetCenter.shared.currentConfigurations() else { return }
        self.hasWidget = !configurations.isEmpty
    }

    private func updateNotificationStatus() async
    {
        self.status = await .current()
        self.notificationAdvice = await BackgroundSavingStatus.notificationAdvice()
    }

    private func turnOnNotifications()
    {
        Task {
            await CopyNotifier.shared.turnOnNotifications()
            await self.updateNotificationStatus()
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }
    }
}

struct PasswordSettingsView: View
{
    @State private var skipsLikelySecrets = UserDefaults.shared.skipsLikelySecrets
    @State private var deletesSignInCodes = UserDefaults.shared.deletesSignInCodes

    var body: some View {
        Form {
            Section {
                Toggle("Skip Passwords and Codes", isOn: self.$skipsLikelySecrets)
            } footer: {
                Text("Doesn't save text that looks like a password, a key or a sign-in code. It's a guess: it catches most random passwords and codes but not ones made of plain words, and it can skip other text by mistake.\n\nCopies an app marks as private are always skipped when iOS shows the mark, but Shortcuts doesn't pass it on.")
            }

            Section {
                Toggle("Keep Sign-In Codes for 5 Minutes", isOn: self.$deletesSignInCodes)
            } footer: {
                Text("Saves a sign-in code, then deletes it after 5 minutes or when you copy it from Clipboard. It never goes to the Trash. Pin it to keep it.")
            }
        }
        .onChange(of: self.skipsLikelySecrets) { _, value in UserDefaults.shared.skipsLikelySecrets = value }
        .onChange(of: self.deletesSignInCodes) { _, value in UserDefaults.shared.deletesSignInCodes = value }
    }
}

struct LinkSettingsView: View
{
    @State private var cleansLinks = UserDefaults.shared.cleansLinks
    @State private var generateLinkPreviews = UserDefaults.shared.generateLinkPreviews

    var body: some View {
        Form {
            Section {
                Toggle("Clean Copied Links", isOn: self.$cleansLinks)
            } footer: {
                Text("Removes the parts of a link that track who shared it before saving it. What's on the clipboard doesn't change until you copy the link from here.")
            }

            Section {
                Toggle("Link Previews", isOn: self.$generateLinkPreviews)
            } footer: {
                Text("Downloads each copied page's title and icon. Opening a link this way can count as a visit, or use up a one-time link.")
            }
        }
        .onChange(of: self.cleansLinks) { _, value in UserDefaults.shared.cleansLinks = value }
        .onChange(of: self.generateLinkPreviews) { _, value in UserDefaults.shared.generateLinkPreviews = value }
    }
}

struct HistorySettingsView: View
{
    @State private var historyLimit = UserDefaults.shared.historyLimit
    @State private var movesRepeatedCopies = UserDefaults.shared.movesRepeatedCopies
    @State private var isClearingRecent = false

    var body: some View {
        Form {
            Section {
                Picker("Keep Clippings", selection: self.$historyLimit) {
                    ForEach(HistoryLimit.allCases, id: \.self) { limit in
                        Text(limit.title).tag(limit)
                    }
                }
            } footer: {
                Text("Pinned clippings, favorites and clippings in a list are always kept. Others past the limit stay in Older Clippings for up to 30 days, or less if they take a lot of space.")
            }

            Section {
                Toggle("Combine Repeated Copies", isOn: self.$movesRepeatedCopies)
            } footer: {
                Text("When you copy text or a link that's already in the history, it moves to the top instead of appearing twice. It keeps its title, note, pin and lists.")
            }

            Section {
                Button("Clear Last 15 Minutes", role: .destructive) { self.isClearingRecent = true }
                    .confirmationDialog("Delete What You Copied in the Last 15 Minutes?", isPresented: self.$isClearingRecent, titleVisibility: .visible) {
                        Button("Delete", role: .destructive, action: self.clearRecentClippings)
                    } message: {
                        Text("Pinned clippings, favorites and clippings in a list stay. You can't undo this.")
                    }
            }

            HistoryFilesSection()
        }
        .onChange(of: self.movesRepeatedCopies) { _, value in UserDefaults.shared.movesRepeatedCopies = value }
        .onChange(of: self.historyLimit) { _, value in
            UserDefaults.shared.historyLimit = value
            Haptics.selection()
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
}

struct CloudSettingsView: View
{
    @ObservedObject private var cloudSync = CloudSync.shared
    @State private var syncsWithICloud = UserDefaults.shared.syncsWithICloud
    @State private var isDeleting = false
    @State private var deletionError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: self.$syncsWithICloud)

                if self.syncsWithICloud
                {
                    LabeledContent("Status") { Text(self.cloudSync.status.title) }
                }
            } footer: {
                Text("Keeps your history and lists the same on your devices, in your private iCloud storage.")
            }

            Section("Stays on This Device") {
                Label("Sign-in codes", systemImage: "key")
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Locked lists")
                        Text("Locking a list takes its clippings out of iCloud and off your other devices.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "lock")
                }
            }

            if self.syncsWithICloud || self.deletionError != nil
            {
                Section {
                    Button("Delete from iCloud", role: .destructive) { self.isDeleting = true }
                        .confirmationDialog("Delete Your Clippings from iCloud?", isPresented: self.$isDeleting, titleVisibility: .visible) {
                            Button("Delete from iCloud", role: .destructive, action: self.deleteFromICloud)
                        } message: {
                            Text("Syncing turns off on all your devices, and each one keeps the clippings it has. You can't undo this.")
                        }
                } footer: {
                    if let error = self.deletionError { Text(error).foregroundStyle(.red) }
                }
            }
        }
        .onChange(of: self.syncsWithICloud) { _, value in
            guard value != UserDefaults.shared.syncsWithICloud else { return }
            self.deletionError = nil
            CloudSync.shared.setEnabled(value)
        }
        .onChange(of: self.cloudSync.status) {
            // Another device or a change of account can turn it off.
            self.syncsWithICloud = UserDefaults.shared.syncsWithICloud
        }
    }

    private func deleteFromICloud()
    {
        Task {
            do { try await CloudSync.shared.deleteFromICloud() }
            catch { self.deletionError = error.localizedDescription }
            self.syncsWithICloud = UserDefaults.shared.syncsWithICloud
        }
    }
}

struct CategorySettingsView: View
{
    @State private var usesSmartCategories = UserDefaults.shared.usesSmartCategories
    @State private var copiesPlainText = UserDefaults.shared.copiesPlainText

    var body: some View {
        Form {
            Section {
                Toggle("Smart Categories", isOn: self.$usesSmartCategories)
            } footer: {
                Text(["Sorts clippings by what they're about, such as orders, places or contacts. This happens on your device, and nothing you copy is sent anywhere.", self.usesSmartCategories ? SmartCategorizer.unavailableReason : nil].compactMap { $0 }.joined(separator: " "))
            }

            Section {
                NavigationLink("My Filters") { CustomFiltersView() }
            } footer: {
                Text("Your own changes for Copy As, such as finding and replacing text.")
            }

            Section {
                Toggle("Always Copy Plain Text", isOn: self.$copiesPlainText)
            } footer: {
                Text("Leaves fonts, colors and other formatting behind when you copy a clipping from Clipboard, its keyboard or its widget. The clipping keeps them, and Copy As has With Formatting for when you need them.")
            }
        }
        .onChange(of: self.copiesPlainText) { _, value in UserDefaults.shared.copiesPlainText = value }
        .onChange(of: self.usesSmartCategories) { _, value in
            UserDefaults.shared.usesSmartCategories = value
            SmartCategorizer.shared.run()
            NotificationCenter.default.post(name: .settingsDidChange, object: nil)
        }
    }
}

struct SystemSettingsView: View
{
    @State private var showsInSpotlight = UserDefaults.shared.showsInSpotlight
    @State private var allowsShortcutsHistory = UserDefaults.shared.allowsShortcutsHistory

    var body: some View {
        Form {
            Section {
                Toggle("Show in Spotlight", isOn: self.$showsInSpotlight)
            } footer: {
                Text("Finds clippings when you search from the Home Screen. Sign-in codes and text that looks like a password stay out.")
            }

            Section {
                Toggle("Allow Shortcuts Access", isOn: self.$allowsShortcutsHistory)
            } footer: {
                Text("Lets shortcuts search your clippings, get the newest one, or take the next one from the Paste Stack. It only works while your iPhone is unlocked.")
            }
        }
        .onChange(of: self.showsInSpotlight) { _, value in
            UserDefaults.shared.showsInSpotlight = value
            SpotlightIndexer.shared.update()
        }
        .onChange(of: self.allowsShortcutsHistory) { _, value in UserDefaults.shared.allowsShortcutsHistory = value }
    }
}

struct AboutSettingsView: View
{
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: self.infoText("CFBundleShortVersionString"))
                LabeledContent("Build", value: self.infoText("CFBundleVersion"))
            }

            Section {
                Link("Based on Clip by Riley Testut", destination: URL(string: "https://github.com/rileytestut/Clip")!)
            }
        }
    }

    private func infoText(_ key: String) -> String
    {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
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
