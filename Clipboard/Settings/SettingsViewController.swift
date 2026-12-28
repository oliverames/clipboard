//
//  SettingsViewController.swift
//  Clipboard
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import SwiftUI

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

    init(page: SettingsPage? = nil)
    {
        super.init(rootView: AnyView(EmptyView()))

        self.rootView = AnyView(SettingsView(page: page, onShowSetupGuide: { [weak self] in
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

/// The pages of Settings.
enum SettingsPage: String, CaseIterable
{
    case saving, passwords, links
    case history, iCloud, categories, system
    case howItWorks, diagnostics, about

    var title: String {
        switch self
        {
        case .saving: return NSLocalizedString("Background Saving", comment: "")
        case .passwords: return NSLocalizedString("Passwords & Codes", comment: "")
        case .links: return NSLocalizedString("Links", comment: "")
        case .history: return NSLocalizedString("History", comment: "")
        case .iCloud: return NSLocalizedString("iCloud", comment: "")
        case .categories: return NSLocalizedString("Categories & Filters", comment: "")
        case .system: return NSLocalizedString("Spotlight & Shortcuts", comment: "")
        case .howItWorks: return NSLocalizedString("How Clipboard Works", comment: "")
        case .diagnostics: return NSLocalizedString("Diagnostics", comment: "")
        case .about: return NSLocalizedString("About", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .saving: return "square.and.arrow.down.fill"
        case .passwords: return "key.fill"
        case .links: return "link"
        case .history: return "clock.fill"
        case .iCloud: return "icloud.fill"
        case .categories: return "sparkles"
        case .system: return "magnifyingglass"
        case .howItWorks: return "questionmark"
        case .diagnostics: return "stethoscope"
        case .about: return "info"
        }
    }

    var color: Color {
        switch self
        {
        case .saving: return .green
        case .passwords: return .red
        case .links: return .blue
        case .history: return .orange
        case .iCloud: return .cyan
        case .categories: return .purple
        case .system: return .indigo
        case .howItWorks: return .blue
        case .diagnostics, .about: return .gray
        }
    }

    @MainActor @ViewBuilder var content: some View {
        switch self
        {
        case .saving: SavingSettingsView()
        case .passwords: PasswordSettingsView()
        case .links: LinkSettingsView()
        case .history: HistorySettingsView()
        case .iCloud: CloudSettingsView()
        case .categories: CategorySettingsView()
        case .system: SystemSettingsView()
        case .howItWorks: HowItWorksView()
        case .diagnostics: DiagnosticsView()
        case .about: AboutSettingsView()
        }
    }
}

struct SettingsView: View
{
    var onShowSetupGuide: () -> Void

    @Environment(\.dismiss)
    private var dismiss

    @State private var path: [SettingsPage]
    @State private var savingStatus: BackgroundSavingStatus?
    @State private var historyLimit = UserDefaults.shared.historyLimit
    @ObservedObject private var cloudSync = CloudSync.shared

    init(page: SettingsPage? = nil, onShowSetupGuide: @escaping () -> Void)
    {
        self._path = State(initialValue: page.map { [$0] } ?? [])
        self.onShowSetupGuide = onShowSetupGuide
    }

    var body: some View {
        NavigationStack(path: self.$path) {
            Form {
                Section("Saving") {
                    self.row(.saving, value: self.savingStatus?.summary, needsAttention: self.savingStatus?.needsAttention == true)
                    self.row(.passwords)
                    self.row(.links)
                }

                Section("Library") {
                    self.row(.history, value: self.historyLimit.title)
                    if CloudSync.isAvailable { self.row(.iCloud, value: self.cloudSync.status.summary, needsAttention: self.cloudSync.status.needsAttention) }
                    self.row(.categories)
                    self.row(.system)
                }

                Section("Help") {
                    self.row(.howItWorks)
                    Button(action: self.onShowSetupGuide) {
                        SettingsRow(title: NSLocalizedString("Setup Guide", comment: ""), symbolName: "list.number", color: .teal)
                    }
                    .tint(.primary)
                    self.row(.diagnostics)
                    self.row(.about)
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) {
                        self.dismiss()
                    }
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                page.content
                    .contentMargins(.top, 8, for: .scrollContent)
                    .navigationTitle(page.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: self.path) { self.historyLimit = UserDefaults.shared.historyLimit }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { self.savingStatus = await .current() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .backgroundSavingDidChange).receive(on: RunLoop.main)) { _ in
            Task { self.savingStatus = await .current() }
        }
        .task { self.savingStatus = await .current() }
    }

    private func row(_ page: SettingsPage, value: String? = nil, needsAttention: Bool = false) -> some View
    {
        NavigationLink(value: page) {
            SettingsRow(title: page.title, symbolName: page.symbolName, color: page.color, value: value, needsAttention: needsAttention)
        }
    }
}

/// A row with a colored icon, and what it's set to at the end.
private struct SettingsRow: View
{
    let title: String
    let symbolName: String
    let color: Color
    var value: String?
    var needsAttention = false

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @ScaledMetric(relativeTo: .body)
    private var scaledSide: CGFloat = 30

    var body: some View {
        let layout = self.dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        let side = min(self.scaledSide, 36)

        layout {
            Image(systemName: self.symbolName)
                .font(.system(size: side * 0.52, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(self.color.gradient, in: .rect(cornerRadius: side * 0.25, style: .continuous))
                .accessibilityHidden(true)

            Text(self.title)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let value = self.value
            {
                Text(value)
                    .foregroundStyle(self.needsAttention ? .orange : .secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension BackgroundSavingStatus
{
    var summary: String {
        switch self
        {
        case .paused: return NSLocalizedString("Paused", comment: "")
        case .off: return NSLocalizedString("Off", comment: "")
        case .on: return NSLocalizedString("On", comment: "")
        case .needsLocation, .needsNotifications, .needsBanners: return NSLocalizedString("Not Saving", comment: "")
        case .missedLastCopy: return NSLocalizedString("Missed a Copy", comment: "")
        }
    }

    var needsAttention: Bool {
        switch self
        {
        case .paused, .off, .on: return false
        case .needsLocation, .needsNotifications, .needsBanners, .missedLastCopy: return true
        }
    }
}

extension HistoryLimit
{
    var title: String { String(format: NSLocalizedString("Last %d", comment: "The number of clippings to keep"), self.rawValue) }
}

private extension CloudSync.Status
{
    var summary: String {
        if self == .off { return NSLocalizedString("Off", comment: "") }
        return self.needsAttention ? NSLocalizedString("Not Syncing", comment: "") : NSLocalizedString("On", comment: "")
    }

    var needsAttention: Bool {
        switch self
        {
        case .noAccount, .storageFull, .failed: return true
        case .off, .syncing, .upToDate, .waiting: return false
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
struct AutomationSetupView: View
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
