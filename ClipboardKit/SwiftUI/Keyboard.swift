//
//  Keyboard.swift
//  ClipboardKit
//
//  Created by Riley Testut on 5/25/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import SwiftUI
import CoreData
import UIKit

import Roxas

@objc
private protocol RSTApplication: AnyObject
{
    @objc(openURL:options:completionHandler:)
    func open(_ url: URL, options: [UIApplication.OpenExternalURLOptionsKey : Any], completionHandler completion: (@MainActor @Sendable (Bool) -> Void)?)
}

public struct Keyboard: View
{
    private enum Tab: Hashable
    {
        case recent
        case pinned
        case favorites
        case list(NSManagedObjectID)

        /// Clippings that contain the word before the cursor. A keyboard can't have a search field of its own.
        case search
    }

    private let inputViewController: UIInputViewController?
    private let needsInputModeSwitchKey: Bool
    private let hasFullAccess: Bool

    @FetchRequest(fetchRequest: PasteboardItem.historyFetchRequest())
    private var pasteboardItems: FetchedResults<PasteboardItem>

    @FetchRequest(entity: ClippingList.entity(), sortDescriptors: [NSSortDescriptor(key: "name", ascending: true, selector: #selector(NSString.localizedStandardCompare(_:)))])
    private var lists: FetchedResults<ClippingList>

    @State
    private var tab = Tab.recent

    /// The word before the cursor, typed on another keyboard.
    @State
    private var typedWord = ""

    @State
    private var stack = PasteStack.current

    @Environment(\.managedObjectContext)
    private var context

    @Environment(\.horizontalSizeClass)
    private var horizontalSizeClass

    @ScaledMetric(relativeTo: .title2)
    private var switchKeyboardButtonSize = 44.0

    /// Two keys fit beside each other on every iPhone, and one at the largest text sizes.
    @ScaledMetric(relativeTo: .subheadline)
    private var keyWidth = 140.0

    @ScaledMetric(relativeTo: .subheadline)
    private var keyHeight = 84.0

    @State
    private var feedbackTrigger = 0

    /// Posted when the text around the cursor changes.
    public static let textDidChangeNotification = Notification.Name("KeyboardTextDidChangeNotification")

    /// Posted when the keyboard comes back on screen, since the Paste Stack may have changed meanwhile.
    public static let didAppearNotification = Notification.Name("KeyboardDidAppearNotification")

    public init(inputViewController: UIInputViewController?,
                needsInputModeSwitchKey: Bool? = nil,
                hasFullAccess: Bool? = nil)
    {
        self.inputViewController = inputViewController
        self.needsInputModeSwitchKey = needsInputModeSwitchKey ?? inputViewController?.needsInputModeSwitchKey ?? false
        self.hasFullAccess = hasFullAccess ?? inputViewController?.hasFullAccess ?? true
    }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            if !self.hasFullAccess
            {
                ContentUnavailableView {
                    Label("Full Access Is Off", systemImage: "lock.fill")
                } description: {
                    Text("To show your clippings here, turn on Allow Full Access for the Clipboard keyboard in Settings.")
                } actions: {
                    Button("Open Settings", action: self.openSettings)
                        .buttonStyle(.glassProminent)

                    Button("Insert Random UUID", action: self.pasteUUID)
                        .buttonStyle(.glass)
                }
                .scrollIndicators(.hidden)
            }
            else if self.pasteboardItems.isEmpty
            {
                ContentUnavailableView {
                    Label("No Clippings", systemImage: "doc.on.clipboard")
                } description: {
                    Text("Text you copy appears here, ready to insert.")
                }
            }
            else
            {
                let items = self.visibleItems

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: self.keyWidth), spacing: 8)], spacing: 8) {
                        ForEach(items, id: \.objectID) { self.key(for: $0) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
                // Keeps the last row clear of the floating globe button.
                .contentMargins(.bottom, self.needsInputModeSwitchKey ? self.switchKeyboardButtonSize + 16 : 0, for: .scrollContent)
                // Only the scrolling list extends under the bottom edge. Horizontal safe area stays honored
                // so row content (including the trailing Copy button) clears any reserved region on iPhone Duo.
                .ignoresSafeArea(.container, edges: .bottom)
                .overlay {
                    if items.isEmpty { ContentUnavailableView("No Clippings Here", systemImage: "tray") }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if !self.stack.isEmpty { self.stackBar }
                        self.tabBar
                    }
                }
            }

            if self.needsInputModeSwitchKey
            {
                let margin = (self.horizontalSizeClass == .regular) ? 16.0 : 8.0

                // Floating control over scrolling content, so Liquid Glass applies. Placed with padding inside
                // the safe area (not offset from the container edge) so it clears leading/bottom reserved regions.
                SwitchKeyboardButton(inputViewController: self.inputViewController,
                                     configuration: .init(textStyle: .title2))
                    .frame(width: self.switchKeyboardButtonSize, height: self.switchKeyboardButtonSize)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Next Keyboard")
                    .padding(.leading, margin)
                    .padding(.bottom, margin)
            }
        }
        .sensoryFeedback(.success, trigger: self.feedbackTrigger)
        .onReceive(NotificationCenter.default.publisher(for: Self.didAppearNotification)) { _ in
            // Ones deleted since would count in "2 of 5".
            PasteStack.removeMissing(in: self.context)
            self.stack = PasteStack.current
            self.updateTypedWord()
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.textDidChangeNotification)) { _ in self.updateTypedWord() }
        .onAppear(perform: self.updateTypedWord)
    }
}

private extension Keyboard
{
    /// Pins and favorites past the history limit are kept, so they're all here.
    var visibleItems: [PasteboardItem] {
        // Locking a list doesn't change its clippings, so the fetch doesn't notice.
        let items = self.pasteboardItems.filter { !$0.isLocked }.withinHistoryLimit
        switch self.tab
        {
        case .recent: return items
        case .pinned: return items.filter(\.isPinned)
        case .favorites: return items.filter(\.isFavorite)
        case .list(let objectID):
            if let rule = self.lists.first(where: { $0.objectID == objectID })?.rule { return items.filter(rule.matches) }
            return items.filter { $0.lists.contains { $0.objectID == objectID } }
        case .search:
            return items.filter { (item) in
                [item.customTitle, item.searchableText, item.recognizedText].contains { $0?.localizedStandardContains(self.typedWord) == true }
            }
        }
    }

    func updateTypedWord()
    {
        let text = self.inputViewController?.textDocumentProxy.documentContextBeforeInput ?? ""
        let word = text.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        self.typedWord = (2 ... 40).contains(word.count) ? word : ""
        if self.typedWord.isEmpty, self.tab == .search { self.tab = .recent }
    }

    /// Takes out the word that was only typed to search with.
    func deleteTypedWord()
    {
        guard self.tab == .search, let proxy = self.inputViewController?.textDocumentProxy,
              !self.typedWord.isEmpty, proxy.documentContextBeforeInput?.hasSuffix(self.typedWord) == true else { return }
        for _ in self.typedWord { proxy.deleteBackward() }
    }

    func key(for pasteboardItem: PasteboardItem) -> some View
    {
        // An image can't be typed, so a tap copies it.
        let canInsert = pasteboardItem.contentText != nil

        return Button(action: { canInsert ? self.insert(pasteboardItem) : self.copy(pasteboardItem) }) {
            ClippingKey(pasteboardItem: pasteboardItem)
                .frame(height: self.keyHeight)
        }
        .buttonStyle(.plain)
        .accessibilityHint(canInsert ? "Inserts this clipping." : "Copies this clipping.")
        .overlay(alignment: .bottomTrailing) {
            Button("Copy", systemImage: "doc.on.doc") { self.copy(pasteboardItem) }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 36)
                .contentShape(.rect)
        }
        .contextMenu {
            if canInsert
            {
                Button("Insert", systemImage: "text.insert") { self.insert(pasteboardItem) }
                self.insertAsMenu(for: pasteboardItem)
            }
            Button("Copy", systemImage: "doc.on.doc") { self.copy(pasteboardItem) }
        }
    }

    var tabBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if !self.typedWord.isEmpty { self.tabButton("“\(self.typedWord)”", systemImage: "magnifyingglass", tab: .search) }
                self.tabButton("Recent", systemImage: "clock", tab: .recent)
                self.tabButton("Pinned", systemImage: "pin", tab: .pinned)
                self.tabButton("Favorites", systemImage: "star", tab: .favorites)

                ForEach(self.lists.filter { !$0.isLocked }, id: \.objectID) { list in
                    self.tabButton(list.name, systemImage: list.symbolName, tab: .list(list.objectID), color: list.color.map { Color(uiColor: $0.uiColor) })
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func tabButton(_ title: String, systemImage: String, tab: Tab, color: Color? = nil) -> some View
    {
        let isSelected = (self.tab == tab)

        return Button { self.tab = tab } label: {
            Label { Text(LocalizedStringKey(title)) } icon: { Image(systemName: systemImage).foregroundStyle(isSelected ? .white : color ?? .primary) }
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? color ?? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Pastes the lined-up clippings one after another. The keyboard stays until the last one.
    var stackBar: some View {
        HStack(spacing: 8) {
            Button(action: self.pasteNext) {
                Label("Paste Next (\(self.stack.position) of \(self.stack.total))", systemImage: "square.stack.3d.up.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)

            Button("Skip", systemImage: "forward.end.fill") {
                _ = PasteStack.takeNext(in: self.context)
                self.stack = PasteStack.current
            }
            .frame(minWidth: 44, minHeight: 44)

            Button("Clear Paste Stack", systemImage: "xmark") {
                PasteStack.clear()
                self.stack = PasteStack.current
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    func pasteNext()
    {
        guard let item = PasteStack.takeNext(in: self.context) else { return self.stack = PasteStack.current }
        self.stack = PasteStack.current

        // An image can't be typed, so it goes on the clipboard for the person to paste.
        guard let text = item.contentText else { return self.copy(item) }
        self.feedbackTrigger += 1
        self.paste(text, switchesKeyboard: self.stack.isEmpty)
    }

    /// The transforms that suit most text. Ones that look for something take too long to try on every row.
    func insertAsMenu(for pasteboardItem: PasteboardItem) -> some View
    {
        let text = pasteboardItem.contentText ?? ""
        var transforms: [ClippingTransform] = [.trimWhitespace, .stripMarkdown, .uppercase, .lowercase, .titleCase, .camelCase, .snakeCase, .kebabCase, .urlEncode]
        if pasteboardItem.linkURL != nil { transforms.insert(.cleanLinks, at: 0) }
        if text.contains("{{") { transforms.insert(.fillPlaceholders, at: 0) }

        func insert(_ result: String?)
        {
            guard let result else { return }
            self.feedbackTrigger += 1
            self.deleteTypedWord()
            self.paste(result)
        }

        return Menu("Insert As", systemImage: "wand.and.sparkles") {
            Section {
                ForEach(CustomFilter.saved) { (filter) in Button(filter.name) { insert(filter.apply(to: text)) } }
            }

            ForEach(transforms, id: \.self) { (transform) in Button(transform.title) { insert(transform.apply(to: text)) } }
        }
    }

    /// Types the clipping without touching what's on the clipboard.
    func insert(_ pasteboardItem: PasteboardItem)
    {
        guard let text = pasteboardItem.contentText else { return }

        self.feedbackTrigger += 1
        self.deleteTypedWord()
        self.paste(text)
    }

    func copy(_ pasteboardItem: PasteboardItem)
    {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, .ignoreNextPasteboardChange, nil, nil, true)

        UIPasteboard.general.copy(pasteboardItem)
        self.feedbackTrigger += 1
    }

    func pasteUUID()
    {
        let uuid = UUID().uuidString
        self.paste(uuid)
    }

    func paste(_ text: String, switchesKeyboard: Bool = true)
    {
        self.inputViewController?.textDocumentProxy.insertText(text)
        self.inputViewController?.inputView?.playInputClick()

        guard switchesKeyboard else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.inputViewController?.advanceToNextInputMode()
        }
    }

    func openSettings()
    {
        // NSExtensionContext.openURL() can only be called from Today extensions.
        // As a workaround, we can just call UIApplication.openURL(),
        // but we can't call it directly because it's marked as unavailable for extensions.
        guard
            let application = (UIApplication.self as AnyObject).value(forKey: "sharedApplication") as? UIApplication
        else { return }

        // UIApplication.openSettingsURLString doesn't work from keyboard extension,
        // so instead we open Clipboard which will then open Settings.
        let openURL = URL(string: "clipboard://settings")!

        let tempApp = unsafeBitCast(application, to: RSTApplication.self)
        tempApp.open(openURL, options: [:], completionHandler: nil)
    }
}

struct Keyboard_Previews: PreviewProvider
{
    static var previews: some View
    {
        Preview.prepare()

        let context = DatabaseManager.shared.persistentContainer.viewContext
        let date = Date().addingTimeInterval(-1 * 60 * 60)

        _ = PasteboardItem.make(item: "Hello SwiftUI!" as NSString, date: date, context: context)
        _ = PasteboardItem.make(item: NSURL(string: "https://rileytestut.com")!, date: date, context: context)
        _ = PasteboardItem.make(item: "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum." as NSString, date: date, context: context)

        return Group {
            Keyboard(inputViewController: nil, needsInputModeSwitchKey: true)
            Keyboard(inputViewController: nil, needsInputModeSwitchKey: true, hasFullAccess: false)
        }
        .environment(\.managedObjectContext, context)
        .previewLayout(.fixed(width: 375, height: 500))
    }
}
