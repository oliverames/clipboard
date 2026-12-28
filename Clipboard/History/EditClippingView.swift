//
//  EditClippingView.swift
//  Clipboard
//
//  Writes a new clipping, or changes one's title, text and note.
//

import SwiftUI
import UniformTypeIdentifiers

import ClipboardKit

struct EditClippingView: View
{
    /// Nil for a new clipping.
    var item: PasteboardItem?

    /// Called with what was written, unless the person cancels.
    var onSave: (_ title: String, _ text: String?, _ note: String) -> Void

    @State private var title: String
    @State private var text: String
    @State private var note: String
    @State private var pasteError: String?

    private let originalText: String?

    @Environment(\.dismiss)
    private var dismiss

    @FocusState
    private var isTextFocused: Bool

    init(item: PasteboardItem? = nil, onSave: @escaping (_ title: String, _ text: String?, _ note: String) -> Void)
    {
        self.item = item
        self.onSave = onSave

        let text = (item == nil) ? "" : (item?.isTextEditable == true ? item?.contentText : nil)
        self.originalText = text
        self._title = State(initialValue: item?.customTitle ?? "")
        self._text = State(initialValue: text ?? "")
        self._note = State(initialValue: item?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if self.item == nil
                {
                    // iOS lets this button read the clipboard without asking, whatever Paste from Other Apps is set to.
                    Section {
                        PasteButton(supportedContentTypes: [.text, .url, .image, .pdf, .data]) { (itemProviders) in
                            DatabaseManager.shared.saveDroppedItems(itemProviders, asOneClipping: true) { (result) in
                                switch result
                                {
                                case .success, .failure(PasteboardError.duplicateItem): self.dismiss()
                                case .failure(let error): self.pasteError = error.localizedDescription
                                }
                            }
                        }
                        .buttonBorderShape(.capsule)
                    } footer: {
                        Text(self.pasteError ?? NSLocalizedString("Saves what you copied, whatever kind it is. Or write something below.", comment: ""))
                    }
                }

                if self.originalText != nil
                {
                    Section {
                        TextField("Text", text: self.$text, axis: .vertical)
                            .lineLimit(5 ... 16)
                            .focused(self.$isTextFocused)
                    } header: {
                        Text("Text")
                    } footer: {
                        if self.item?.hasFormatting == true, self.text != self.originalText
                        {
                            Text("Changing the text removes its formatting.")
                        }
                        else
                        {
                            Text("{{date}}, {{time}}, {{uuid}} and {{clipboard}} are replaced when you choose Fill In Placeholders in Copy As.")
                        }
                    }
                }

                Section("Title") {
                    TextField("Optional", text: self.$title)
                }

                Section {
                    TextField("Optional", text: self.$note, axis: .vertical)
                        .lineLimit(2 ... 8)
                } header: {
                    Text("Note")
                } footer: {
                    Text("Search looks through titles and notes too.")
                }
            }
            .navigationTitle(self.item == nil ? "New Clipping" : "Edit Clipping")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { self.dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm, action: self.save)
                        .disabled(self.originalText != nil && self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { self.isTextFocused = (self.item == nil) }
        }
        .interactiveDismissDisabled(self.text != (self.originalText ?? "") || self.title != (self.item?.customTitle ?? "") || self.note != (self.item?.note ?? ""))
    }

    private func save()
    {
        self.onSave(self.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    self.text == self.originalText ? nil : self.text,
                    self.note.trimmingCharacters(in: .whitespacesAndNewlines))
        self.dismiss()
    }
}
