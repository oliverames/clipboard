//
//  DiagnosticsView.swift
//  Clipboard
//
//  How many copies were saved or missed, and the logs behind those numbers. None of it includes what was copied.
//

import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

import ClipboardKit

struct DiagnosticsView: View
{
    @AppStorage("captureDiagnosticsEnabled", store: UserDefaults.shared) private var isEnabled = true

    @AppStorage(CrashReporting.preferenceKey) private var shareCrashReports = true
    @State private var stats = CaptureStats()
    @State private var recent: [CaptureLedgerEntry] = []
    @State private var startDate = UserDefaults.shared.statisticsStartDate
    @State private var hasCopiedLogs = false
    @State private var isConfirmingClear = false

    private nonisolated static let recentLimit = 150

    var body: some View
    {
        Form {
            Section {
                // On unless turned off. A build without a DSN can't report, so the switch says so.
                Toggle("Share Crash Reports", isOn: Binding(
                    get: { CrashReporting.isConfigured && self.shareCrashReports },
                    set: { self.shareCrashReports = $0; CrashReporting.setEnabled($0) }
                ))
                .disabled(!CrashReporting.isConfigured)
            } footer: {
                Text(CrashReporting.isConfigured
                    ? "Sends crash, freeze and error details so problems can be fixed. They never include what you copied, your clippings' titles, links or file names, your location, or your IP address."
                    : "This build doesn't include crash reporting.")
            }

            Section {
                Toggle("Verbose Logging", isOn: self.$isEnabled)
            } footer: {
                Text("Records each step of saving a copy, which the statistics are counted from. It never records what you copied.")
            }

            Section {
                LabeledContent("Miss Rate", value: self.missRateText)
                LabeledContent("Copies", value: self.stats.copies.formatted())
                LabeledContent("Saved", value: self.stats.copiesSaved.formatted())
                LabeledContent("Skipped on Purpose", value: self.stats.copiesSkipped.formatted())
                LabeledContent("Missed", value: self.stats.copiesMissed.formatted())

                if self.stats.copiesPending > 0
                {
                    LabeledContent("Being Saved", value: self.stats.copiesPending.formatted())
                }

                Button("Reset Statistics", action: self.resetStatistics)
            } header: {
                Text("Statistics")
            } footer: {
                Text(self.statisticsNote)
            }

            Section {
                Button(self.hasCopiedLogs ? "Copied" : "Copy All Logs", systemImage: self.hasCopiedLogs ? "checkmark" : "doc.on.doc", action: self.copyLogs)
                ShareLink(item: DiagnosticsReport(), preview: SharePreview("Clipboard Logs")) { Label("Share Logs", systemImage: "square.and.arrow.up") }
                Button("Clear Logs", systemImage: "trash", role: .destructive) { self.isConfirmingClear = true }
                    .confirmationDialog("Clear all logs?", isPresented: self.$isConfirmingClear, titleVisibility: .visible) {
                        Button("Clear Logs", role: .destructive, action: self.clearLogs)
                    } message: {
                        Text("This also resets the statistics. Your clippings stay.")
                    }
            } header: {
                Text("Logs")
            } footer: {
                Text("The logs include the app and iOS versions, your saving settings and recent events.")
            }

            Section("Steps") {
                LabeledContent("Changes Heard", value: self.stats.changesHeard.formatted())
                LabeledContent("Notifications Sent", value: self.stats.notifications.formatted())
                LabeledContent("Shortcut Runs", value: self.stats.shortcutRuns.formatted())
                LabeledContent("Reads When Opened", value: self.stats.foregroundReads.formatted())
                LabeledContent("Widget Requests", value: self.stats.reloadsRequested.formatted())
                LabeledContent("Widget Runs", value: self.stats.widgetRuns.formatted())
                LabeledContent("Reads iOS Refused", value: self.stats.readsRefused.formatted())
                LabeledContent("Failed Saves", value: self.stats.storeUnavailables.formatted())
            }

            if !self.recent.isEmpty
            {
                Section("Recent Events") {
                    ForEach(Array(self.recent.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.event.rawValue)
                                Spacer()
                                Text(entry.date, format: .dateTime.hour().minute().second())
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }

                            if let details = entry.details
                            {
                                Text(details)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
        .refreshable { await self.reload() }
        .task { await self.reload() }
    }

    private var missRateText: String
    {
        guard let missRate = self.stats.missRate else { return "—" }
        return missRate.formatted(.percent.precision(.fractionLength(0)))
    }

    private var statisticsNote: String
    {
        let note = NSLocalizedString("The miss rate is the share of copies that should have been saved and weren't.", comment: "")
        guard let startDate = self.startDate ?? self.stats.firstEventDate else { return note }
        return note + " " + String(format: NSLocalizedString("Counted since %@.", comment: ""), startDate.formatted(date: .abbreviated, time: .shortened))
    }

    private func resetStatistics()
    {
        UserDefaults.shared.statisticsStartDate = Date()
        UserDefaults.shared.clearMissedCopies()
        NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        self.startDate = UserDefaults.shared.statisticsStartDate
        Haptics.selection()
        Task { await self.reload() }
    }

    private func clearLogs()
    {
        CaptureLedger.shared.clear()
        Diagnostics.shared.clear()
        self.resetStatistics()
    }

    private func copyLogs()
    {
        Task {
            let report = await DiagnosticsReport.make()

            // The marker keeps the logs out of the history.
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: report, UTI.clipping: [:]]])
            Haptics.success()

            self.hasCopiedLogs = true
            try? await Task.sleep(for: .seconds(2))
            self.hasCopiedLogs = false
        }
    }

    private func reload() async
    {
        let startDate = self.startDate
        (self.stats, self.recent) = await Task.detached {
            let entries = CaptureLedger.shared.loadEntries()
            return (CaptureLedger.stats(from: entries, since: startDate), entries.suffix(Self.recentLimit).reversed())
        }.value
    }
}

private extension CaptureLedgerEntry
{
    var details: String?
    {
        let parts = [
            self.source == .app ? nil : self.source.rawValue,
            self.changeCount.flatMap { $0 == 0 ? nil : "#\($0)" },
            self.attempt.map { "attempt \($0)" },
            self.note
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Everything that helps find out why a copy wasn't saved, as text. It's only put together when it's shared.
struct DiagnosticsReport: Transferable
{
    static var transferRepresentation: some TransferRepresentation
    {
        DataRepresentation(exportedContentType: .plainText) { _ in Data(await Self.make().utf8) }
            .suggestedFileName("Clipboard Logs.txt")
    }

    static func make() async -> String
    {
        let defaults = UserDefaults.shared
        let info = Bundle.main.infoDictionary
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let status = await BackgroundSavingStatus.current()
        let system = await "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"

        return await Task.detached {
            let entries = CaptureLedger.shared.loadEntries()
            let stats = CaptureLedger.stats(from: entries, since: defaults.statisticsStartDate)
            let date = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

            var lines = [
                "Clipboard \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), \(system)",
                "Created: \(Date().formatted(date))",
                "Test store: \(TestStore.isActive ? "on" : "off")",
                "Status: \(status.title)",
                "Saving method: \(defaults.backgroundSavingMethod)",
                "Location: \(CLLocationManager().authorizationStatus.rawValue), notifications: \(settings.authorizationStatus.rawValue), alert style: \(settings.alertStyle.rawValue), Lock Screen: \(settings.lockScreenSetting.rawValue)",
                "Skips passwords: \(defaults.skipsLikelySecrets), history limit: \(defaults.historyLimit.rawValue), verbose logging: \(defaults.captureDiagnosticsEnabled)",
                "Last automatic save: \(defaults.lastAutomaticSaveDate?.formatted(date) ?? "never"), last missed copy: \(defaults.lastMissedCopyDate?.formatted(date) ?? "never")",
                "Copies: \(stats.copies), saved: \(stats.copiesSaved), skipped: \(stats.copiesSkipped), missed: \(stats.copiesMissed), pending: \(stats.copiesPending)",
                "Counted since: \((defaults.statisticsStartDate ?? stats.firstEventDate)?.formatted(date) ?? "nothing recorded")",
                "",
                "== Events =="
            ]
            lines += entries.map { "\($0.date.formatted(date)) \($0.source.rawValue) \($0.event.rawValue) \($0.details ?? "")" }
            lines += ["", "== App log ==", Diagnostics.shared.contents()]
            return lines.joined(separator: "\n")
        }.value
    }
}
