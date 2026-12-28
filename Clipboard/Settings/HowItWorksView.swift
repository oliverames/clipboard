//
//  HowItWorksView.swift
//  Clipboard
//
//  Says plainly how copies get saved, including what a public app couldn't do. Keep it in step with the README's
//  "Private interfaces and workarounds".
//

import SwiftUI

class HowItWorksViewController: ReservedRegionHostingController<AnyView>
{
    init()
    {
        super.init(rootView: AnyView(EmptyView()))

        self.rootView = AnyView(NavigationStack {
            HowItWorksView()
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

struct HowItWorksView: View
{
    var body: some View {
        Form {
            Section {
                Text("iOS doesn't let an app keep a clipboard history in the background. Clipboard gets there with private parts of iOS and a few workarounds, and this page lists all of them. Apple doesn't allow private parts in App Store apps, so Clipboard isn't there.")
            }

            Section("When You Copy Something") {
                Fact(symbolName: "location.fill", tint: .green, title: "Clipboard is already running",
                     detail: "Always location access keeps it awake in the background. It needs the access, not the location, which it never saves or sends.")
                Fact(symbolName: "ear", tint: .blue, title: "It hears that something was copied",
                     detail: "A private part of iOS tells it. In the background it learns only that there was a copy, not what it was.")
                Fact(symbolName: "bell.badge.fill", tint: .red, title: "It posts a notification",
                     detail: "iOS shows the copy to two things Clipboard can use: its banner once you swipe down on it, and a Shortcuts automation that the notification starts. The one you chose saves the copy.")
                Fact(symbolName: "iphone", tint: .indigo, title: "On screen, it reads the copy itself",
                     detail: "While Clipboard is open, it needs no notification. It asks iOS's clipboard service directly, which gives every format the copy came in.")
            }

            Section {
                Fact(symbolName: "ear", tint: .orange, title: "Hearing copies in the background",
                     detail: "The public version only works while an app is on screen.", name: "PBServerConnection, com.apple.pasteboard.changed")
                Fact(symbolName: "doc.on.clipboard", tint: .orange, title: "Reading a copy on screen",
                     detail: "If this stops working, Clipboard uses the public way.", name: "PBServerConnection, PBItem")
                Fact(symbolName: "lock.fill", tint: .orange, title: "Knowing when your iPhone locks",
                     detail: "Used to take its notification off the Lock Screen.", name: "com.apple.springboard.lockstate")
                Fact(symbolName: "puzzlepiece.extension.fill", tint: .orange, title: "Starting its own extension",
                     detail: "A last try when Save by Itself is chosen and notifications are off. iPhones have refused it so far.", name: "NSExtension")
                Fact(symbolName: "keyboard.fill", tint: .orange, title: "Opening Clipboard from its keyboard",
                     detail: "Keyboards aren't given a way to open an app.", name: "UIApplication.sharedApplication")
                Fact(symbolName: "curlybraces", tint: .orange, title: "Stopping a script that never ends",
                     detail: "Only for JavaScript in My Filters. Scripts don't run if this stops working.", name: "JSContextGroupSetExecutionTimeLimit")
            } header: {
                Text("Private Parts of iOS")
            } footer: {
                Text("Apple doesn't document these, and any iOS update can change or remove them. If copies stop being saved after an update, this is the likely reason.")
            }

            Section {
                Fact(symbolName: "location.fill", tint: .gray, title: "Location",
                     detail: "Meant for apps that use your location. Clipboard uses it to keep running, which App Review also wouldn't accept.")
                Fact(symbolName: "square.2.layers.3d.fill", tint: .gray, title: "Notifications and Shortcuts",
                     detail: "Both are used as Apple allows. Together they get around a closed app not seeing copies.")
                Fact(symbolName: "square.text.square.fill", tint: .gray, title: "The widget",
                     detail: "It also tries to read the copy whenever it runs, and Clipboard asks it to when its own extension fails. iPhones have refused that so far.")
            } header: {
                Text("Public Features, Used Differently")
            }

            Section {
                Fact(symbolName: "lock.shield.fill", tint: .green, title: "iOS still protects your copies",
                     detail: "Clipboard doesn't break into anything or need a jailbreak. It still needs your permission to paste, use your location and notify you, and it can't read a copy that iOS hides from it.")
                Fact(symbolName: "iphone.gen3", tint: .green, title: "Your history stays here",
                     detail: CloudSync.isAvailable
                        ? "It's on this iPhone, and in your private iCloud storage if you turn on Sync with iCloud. Link previews contact the pages you copy, and crash reports never include what you copied. You can turn both off in Settings."
                        : "It's on this iPhone only. Link previews contact the pages you copy, and crash reports never include what you copied. You can turn both off in Settings.")

                Link(destination: URL(string: "https://github.com/oliverames/clipboard#private-interfaces-and-workarounds")!) {
                    Label("Read the Details on GitHub", systemImage: "arrow.up.right.square")
                }
            } header: {
                Text("What This Means for You")
            }
        }
        .navigationTitle("How Clipboard Works")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Fact: View
{
    var symbolName: String
    var tint: Color
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    /// What iOS calls it, for anyone who wants to look it up.
    var name: String?

    @ScaledMetric(relativeTo: .headline)
    private var iconWidth = 28.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: self.symbolName)
                .foregroundStyle(self.tint)
                .frame(width: self.iconWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(self.title).font(.headline)
                Text(self.detail).font(.subheadline).foregroundStyle(.secondary)

                if let name = self.name
                {
                    Text(verbatim: name).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
