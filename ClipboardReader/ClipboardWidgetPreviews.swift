//
//  ClipboardWidgetPreviews.swift
//  ClipboardReader
//
//  Previews live apart from the widget's capture code, so Xcode's preview build only
//  re-compiles the view side.
//

import SwiftUI
import WidgetKit

#Preview("Small", as: .systemSmall) {
    ClipboardWidget()
} timeline: {
    ClipboardEntry(date: .now, count: 24, lastSaved: .now)
    ClipboardEntry(date: .now, count: 1, lastSaved: .now.addingTimeInterval(-3 * 86_400))
    ClipboardEntry(date: .now, count: 24, isBlocked: true)
}

#Preview("Medium", as: .systemMedium) {
    ClipboardWidget()
} timeline: {
    ClipboardEntry(date: .now.addingTimeInterval(-300), count: 24, lastSaved: .now)
    ClipboardEntry(date: .now, count: 1, lastSaved: .now.addingTimeInterval(-3 * 86_400))
    ClipboardEntry(date: .now, count: 24, isBlocked: true)
}
