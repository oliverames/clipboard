//
//  EditSmartListView.swift
//  Clipboard
//
//  Names a smart list and chooses what goes in it.
//

import SwiftUI

import ClipboardKit

struct EditSmartListView: View
{
    var isNew: Bool
    var onSave: (_ name: String, _ rule: ListRule) -> Void

    @State var name = ""
    @State var rule = ListRule()

    @Environment(\.dismiss)
    private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: self.$name) }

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
            .navigationTitle(self.isNew ? "New Smart List" : "Edit Smart List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { self.dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm) {
                        self.onSave(self.name.trimmingCharacters(in: .whitespacesAndNewlines), self.rule)
                        self.dismiss()
                    }
                    .disabled(self.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || self.rule.isEmpty)
                }
            }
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
