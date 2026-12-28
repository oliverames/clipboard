//
//  EditSmartListView.swift
//  Clipboard
//
//  Names a list, gives it a symbol and a color, and chooses what a smart list takes in.
//

import SwiftUI

import ClipboardKit

struct EditListView: View
{
    var isNew: Bool
    var isSmart: Bool
    var onSave: (_ name: String, _ icon: String?, _ color: ClippingList.Color?, _ rule: ListRule, _ isLocked: Bool, _ isShelf: Bool) -> Void

    @State var name = ""
    @State var icon: String?
    @State var color: ClippingList.Color?
    @State var rule = ListRule()
    @State var isLocked = false
    @State var isShelf = false

    @Environment(\.dismiss)
    private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: self.icon ?? ClippingList.defaultSymbolName(isSmart: self.isSmart))
                            .font(.system(size: 22)) // The tile has one size.
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(self.tint, in: .rect(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)

                        TextField("Name", text: self.$name)
                            .font(.title3.weight(.semibold))
                            .textInputAutocapitalization(.words)
                    }
                }

                if self.isSmart
                {
                    self.rules
                }
                else
                {
                    self.shelf
                    self.lock
                }

                Section("Color") {
                    self.grid(ClippingList.Color.allCases, selection: self.$color, title: \.title) { (color, isSelected) in
                        Circle()
                            .fill(Color(uiColor: color.uiColor))
                            .frame(width: 30, height: 30)
                            .padding(4)
                            .overlay { if isSelected { Circle().strokeBorder(Color(uiColor: color.uiColor), lineWidth: 2) } }
                    }
                }

                Section("Symbol") {
                    self.grid(ClippingList.icons, selection: self.$icon, title: Self.title(forSymbol:)) { (icon, isSelected) in
                        Image(systemName: icon)
                            .font(.system(size: 17))
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(self.tint))
                            .frame(width: 40, height: 40)
                            .background(isSelected ? AnyShapeStyle(self.tint) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .navigationTitle(self.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { self.dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm) {
                        self.onSave(self.name.trimmingCharacters(in: .whitespacesAndNewlines), self.icon, self.color, self.rule, self.isLocked, self.isShelf)
                        self.dismiss()
                    }
                    .disabled(self.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (self.isSmart && self.rule.isEmpty))
                }
            }
        }
    }

    private var tint: Color { self.color.map { Color(uiColor: $0.uiColor) } ?? .accentColor }

    private var title: LocalizedStringKey {
        if self.isSmart { return self.isNew ? "New Smart List" : "Edit Smart List" }
        return self.isNew ? "New List" : "Edit List"
    }

    /// Choosing the current one again goes back to the usual one.
    private func grid<Value: Hashable>(_ values: [Value], selection: Binding<Value?>, title: @escaping (Value) -> String, @ViewBuilder label: @escaping (Value, Bool) -> some View) -> some View
    {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
            ForEach(values, id: \.self) { (value) in
                let isSelected = (selection.wrappedValue == value)
                Button { selection.wrappedValue = isSelected ? nil : value } label: {
                    label(value, isSelected)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(value))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private static func title(forSymbol symbolName: String) -> String
    {
        symbolName == "chevron.left.forwardslash.chevron.right" ? NSLocalizedString("Code", comment: "") : symbolName.split(separator: ".")[0].capitalized
    }

    private var shelf: some View {
        Section {
            Toggle("Use as a Shelf", isOn: Binding(get: { self.isShelf && !self.isLocked }, set: { self.isShelf = $0 }))
                .disabled(self.isLocked)
        } footer: {
            Text("A place to hold a few things for a while. Clippings leave this list once you drag them into another app or share them, and stay in your history.")
        }
    }

    private var lock: some View {
        Section {
            Toggle("Lock This List", isOn: self.$isLocked)
                .disabled(!ListLock.isAvailable && !self.isLocked)
        } footer: {
            if ListLock.isAvailable
            {
                Text("Face ID, Touch ID or your passcode opens it, until you leave Clipboard. Its clippings stay out of the history, search, other lists, the keyboard, the widget, Spotlight and Shortcuts.")
            }
            else
            {
                Text("To lock a list, first set a passcode for this device.")
            }
        }
    }

    private var rules: some View {
        Section {
            Picker("Type", selection: self.$rule.kind) {
                Text("Any").tag(ListRule.Kind?.none)
                ForEach(ListRule.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }

            Picker("Category", selection: self.$rule.category) {
                Text("Any").tag(SmartCategory?.none)
                ForEach(SmartCategory.allCases) { Text($0.title).tag(Optional($0)) }
            }

            Picker("Copied", selection: self.$rule.days) {
                Text("Any Time").tag(Int?.none)
                Text("In the Last Day").tag(Optional(1))
                Text("In the Last Week").tag(Optional(7))
                Text("In the Last Month").tag(Optional(30))
            }

            LabeledContent("Contains") {
                TextField("Any Text", text: self.$rule.text)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        } header: {
            Text("Rules")
        } footer: {
            Text("Clippings that match every rule appear in the list by themselves.")
        }
    }
}

private extension ListRule.Kind
{
    var title: String {
        switch self
        {
        case .text: return NSLocalizedString("Text", comment: "")
        case .richText: return NSLocalizedString("Rich Text", comment: "")
        case .image: return NSLocalizedString("Images", comment: "")
        case .link: return NSLocalizedString("Links", comment: "")
        case .code: return NSLocalizedString("Code", comment: "")
        case .color: return NSLocalizedString("Colors", comment: "")
        case .document: return NSLocalizedString("Documents", comment: "")
        }
    }
}
