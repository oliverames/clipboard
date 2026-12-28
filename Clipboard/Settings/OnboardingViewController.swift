//
//  OnboardingViewController.swift
//  Clipboard
//
//  The setup steps capture depends on. This screen only explains them and links to Settings;
//  the permission prompts themselves come from the capture code.
//

import UIKit
import SwiftUI

class OnboardingViewController: ReservedRegionHostingController<AnyView>
{
    var onFinish: (() -> Void)?

    init()
    {
        super.init(rootView: AnyView(EmptyView()))

        self.rootView = AnyView(OnboardingView(onFinish: { [weak self] in
            self?.onFinish?()
        }))
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct OnboardingStep: Identifiable
{
    var id: Int
    var symbolName: String
    var tint: Color
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    var opensSettings: Bool
    var allowsNotifications = false
    var offersSkippingSecrets = false
    var isOptional = false
}

struct OnboardingView: View
{
    var onFinish: () -> Void

    @State private var skipsLikelySecrets = UserDefaults.shared.skipsLikelySecrets
    @State private var isShowingHowItWorks = false

    @ScaledMetric(relativeTo: .largeTitle)
    private var heroSize = 88.0

    @ScaledMetric(relativeTo: .headline)
    private var stepIconSize = 40.0

    private let steps = [
        OnboardingStep(id: 1, symbolName: "hand.raised.fill", tint: .blue,
                       title: "Allow paste access",
                       detail: "In Settings, go to Privacy & Security, then Paste from Other Apps, then Clipboard, and choose Allow. The option appears after Clipboard reads the clipboard once.",
                       opensSettings: true),
        OnboardingStep(id: 2, symbolName: "location.fill", tint: .green,
                       title: "Keep Clipboard running",
                       detail: "In Settings, go to Clipboard, then Location, and choose Always. Clipboard doesn't need your location, and never saves it. iOS would stop the app without this access, and then it couldn't notice copies you make in other apps. If you swipe it away in the app switcher, open it again to resume.",
                       opensSettings: true),
        OnboardingStep(id: 3, symbolName: "bell.badge.fill", tint: .red,
                       title: "Save copies from other apps",
                       detail: "Allow notifications. iOS hides copies from a closed app, so a banner appears for each one. Swipe down on it to save the copy. It never says what you copied, and it goes away by itself. In Clipboard's settings you can choose an experimental shortcut that saves copies for you, or choose not to save. Without this, opening Clipboard saves the latest copy.",
                       opensSettings: false, allowsNotifications: true, isOptional: true),
        OnboardingStep(id: 4, symbolName: "key.fill", tint: .purple,
                       title: "Skip passwords and codes",
                       detail: "Clipboard can leave out text that looks like a password, a key or a sign-in code. It's a guess: it catches most random passwords and codes, but not ones made of plain words. You can change this in Clipboard's settings.",
                       opensSettings: false, offersSkippingSecrets: true, isOptional: true),
        OnboardingStep(id: 5, symbolName: "square.grid.2x2.fill", tint: .orange,
                       title: "Add the Clipboard widget",
                       detail: "Tap Save on the widget right after you copy, and Clipboard opens and saves it. Touch and hold your Home Screen, tap Edit, then Add Widget, and choose Clipboard.",
                       opensSettings: false, isOptional: true),
        OnboardingStep(id: 6, symbolName: "square.2.layers.3d.fill", tint: .indigo,
                       title: "Let Shortcuts read clippings",
                       detail: "In Clipboard's settings, open Spotlight & Shortcuts and turn on Allow Shortcuts Access. A locked iPhone never returns clipboard history.",
                       opensSettings: false, isOptional: true)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    Image(.welcomeIcon)
                        .resizable()
                        .frame(width: self.heroSize, height: self.heroSize)
                        .accessibilityHidden(true)

                    Text("Welcome to Clipboard")
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)

                    Text(CloudSync.isAvailable
                        ? "Clipboard keeps a history of what you copy, so nothing you copied is lost. It all stays on this iPhone unless you turn on Sync with iCloud."
                        : "Clipboard keeps a history of what you copy, so nothing you copied is lost. It all stays on this iPhone.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                self.howItWorks

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(self.steps) { step in
                        self.stepView(step)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 40)
            .padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            Button(action: self.onFinish) {
                Text("Get Started")
                    .font(.headline)
                    .frame(maxWidth: 480)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background {
                // Steps scroll under the button, so fade them out behind it.
                LinearGradient(stops: [.init(color: Color(uiColor: .systemGroupedBackground).opacity(0), location: 0), .init(color: Color(uiColor: .systemGroupedBackground), location: 0.4)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Before You Start")
                .font(.headline)

            Text("iOS has no public way to keep a clipboard history in the background. Clipboard uses private parts of iOS to hear each copy, and location access to stay running. Apple doesn't allow that in App Store apps, and an iOS update could break it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("How Clipboard Works") { self.isShowingHowItWorks = true }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .sheet(isPresented: self.$isShowingHowItWorks) {
            NavigationStack {
                HowItWorksView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark", role: .confirm) { self.isShowingHowItWorks = false }
                        }
                    }
            }
        }
    }

    private func stepView(_ step: OnboardingStep) -> some View
    {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: step.symbolName)
                .font(.system(size: self.stepIconSize * 0.45, weight: .semibold))
                .foregroundStyle(step.tint)
                .frame(width: self.stepIconSize, height: self.stepIconSize)
                .background(step.tint.opacity(0.15), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(step.title)
                        .font(.headline)

                    if step.isOptional
                    {
                        Text("Optional")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }
                }

                Text(step.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if step.opensSettings
                {
                    Button("Open Settings") {
                        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 2)
                }

                if step.offersSkippingSecrets
                {
                    Toggle("Skip Passwords and Codes", isOn: self.$skipsLikelySecrets)
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 2)
                        .onChange(of: self.skipsLikelySecrets) { _, value in UserDefaults.shared.skipsLikelySecrets = value }
                }

                if step.allowsNotifications
                {
                    Button("Allow Notifications") {
                        Task { await CopyNotifier.shared.turnOnNotifications() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Step \(step.id)"))
    }
}
