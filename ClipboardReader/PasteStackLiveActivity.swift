//
//  PasteStackLiveActivity.swift
//  ClipboardReader
//
//  The Paste Stack in the Dynamic Island and on the Lock Screen, so it's clear what the next paste is.
//

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

import ClipboardKit

struct PasteStackLiveActivity: Widget
{
    private static let amber = Color(red: 0.95, green: 0.55, blue: 0.15)

    var body: some WidgetConfiguration
    {
        ActivityConfiguration(for: PasteStackAttributes.self) { (context) in
            LockScreenView(state: context.state)
                .padding(16)
                .activityBackgroundTint(nil)
        } dynamicIsland: { (context) in
            let state = context.state

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    // More words than this don't fit beside the camera.
                    Label(state.remaining == 0 ? "Collect" : "Next", systemImage: "square.stack.3d.up.fill")
                        .lineLimit(1)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Self.amber)
                        .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text(state.progress)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 12) {
                        NextClipping(state: state)
                        Spacer(minLength: 0)
                        ClearButton()
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Self.amber)
            } compactTrailing: {
                Text(state.remaining, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(Self.amber)
                    .accessibilityLabel(Text(state.progress))
            } minimal: {
                Text(state.remaining, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(Self.amber)
                    .accessibilityLabel(Text("Paste Stack, \(state.progress)"))
            }
            .keylineTint(Self.amber)
        }
    }
}

private struct NextClipping: View
{
    var state: PasteStackAttributes.ContentState

    var body: some View
    {
        if self.state.remaining == 0
        {
            Text("Copy a few things, and they line up here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        else
        {
            HStack(spacing: 10) {
                KindTile(kind: self.state.nextKind)

                Text(self.state.nextTitle)
                    .font(.subheadline)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Next: \(self.state.nextTitle)"))
        }
    }
}

/// Anyone can see the Lock Screen, so this says what kind of clipping is next and not what's in it.
private struct LockScreenView: View
{
    var state: PasteStackAttributes.ContentState

    var body: some View
    {
        HStack(spacing: 12) {
            KindTile(kind: self.state.remaining == 0 ? nil : self.state.nextKind)

            VStack(alignment: .leading, spacing: 2) {
                Text(self.state.remaining == 0 ? "Collecting Copies" : "Paste Stack")
                    .font(.headline)

                Text(self.state.remaining == 0 ? "They line up here as you copy." : "Next: \(self.state.nextKind.title) · \(self.state.progress)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)
            ClearButton()
        }
    }
}

private struct KindTile: View
{
    var kind: ClippingKind?

    private var color: Color { self.kind?.color ?? .orange }

    var body: some View
    {
        Image(systemName: self.kind?.symbolName ?? "square.stack.3d.up.fill")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(self.color)
            .frame(width: 36, height: 36)
            .background(self.color.opacity(0.18), in: .rect(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

private struct ClearButton: View
{
    var body: some View
    {
        Button("Clear Paste Stack", systemImage: "xmark", intent: ClearPasteStackIntent())
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .buttonBorderShape(.circle)
            .tint(.gray)
    }
}

private extension PasteStackAttributes.ContentState
{
    var progress: String { String.localizedStringWithFormat(NSLocalizedString("%d left", comment: "How many clippings are still to paste"), self.remaining) }
}

#Preview("Paste Stack", as: .content, using: PasteStackAttributes()) {
    PasteStackLiveActivity()
} contentStates: {
    PasteStackAttributes.ContentState(remaining: 3, total: 5, nextTitle: "Order #48213 ships Tuesday", nextKind: .text)
    PasteStackAttributes.ContentState(remaining: 0, total: 0, nextTitle: "", nextKind: nil)
}
