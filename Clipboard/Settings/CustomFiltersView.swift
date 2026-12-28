//
//  CustomFiltersView.swift
//  Clipboard
//
//  The person's own filters, which Copy As and the keyboard offer beside the built-in ones.
//

import SwiftUI

import ClipboardKit

struct CustomFiltersView: View
{
    @State private var filters = CustomFilter.saved
    @State private var editedFilter: CustomFilter?

    var body: some View {
        List {
            ForEach(self.filters) { (filter) in
                Button { self.editedFilter = filter } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(filter.name).foregroundStyle(Color.primary)
                        Text(filter.steps.map(\.title).joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .onDelete { self.filters.remove(atOffsets: $0) }
            .onMove { self.filters.move(fromOffsets: $0, toOffset: $1) }
        }
        .overlay {
            if self.filters.isEmpty
            {
                ContentUnavailableView("No Filters", systemImage: "camera.filters", description: Text("A filter runs several changes on a clipping at once, such as trimming it and putting it in quotation marks. Find yours in Copy As."))
            }
        }
        .navigationTitle("My Filters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("New Filter", systemImage: "plus") { self.editedFilter = CustomFilter() } }
        .onChange(of: self.filters) { CustomFilter.saved = self.filters }
        .sheet(item: self.$editedFilter) { (filter) in
            CustomFilterEditor(filter: filter) { (filter) in
                if let index = self.filters.firstIndex(where: { $0.id == filter.id }) { self.filters[index] = filter }
                else { self.filters.append(filter) }
            }
        }
    }
}

private struct CustomFilterEditor: View
{
    /// Steps can be equal, so each row needs an identity of its own.
    private struct Row: Identifiable
    {
        let id = UUID()
        var step: CustomFilter.Step
    }

    var filter: CustomFilter
    var onSave: (CustomFilter) -> Void

    @State private var name: String
    @State private var rows: [Row]
    @State private var sample = "  Hello, World  "

    @Environment(\.dismiss)
    private var dismiss

    private var editedFilter: CustomFilter {
        var filter = self.filter
        filter.name = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        filter.steps = self.rows.map(\.step)
        return filter
    }

    init(filter: CustomFilter, onSave: @escaping (CustomFilter) -> Void)
    {
        self.filter = filter
        self.onSave = onSave
        self._name = State(initialValue: filter.name)
        self._rows = State(initialValue: filter.steps.map { Row(step: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: self.$name) }

                Section {
                    ForEach(self.$rows) { StepRow(step: $0.step) }
                        .onDelete { self.rows.remove(atOffsets: $0) }
                        .onMove { self.rows.move(fromOffsets: $0, toOffset: $1) }

                    Menu("Add Step", systemImage: "plus") {
                        Button("Find and Replace", systemImage: "magnifyingglass") { self.add(.replace(find: "", replacement: "", isPattern: false)) }
                        Button("Add Text Around", systemImage: "quote.opening") { self.add(.surround(before: "", after: "")) }

                        ForEach(ClippingTransform.Group.allCases, id: \.self) { (group) in
                            Menu(group.title) {
                                ForEach(ClippingTransform.allCases.filter { $0.group == group }, id: \.self) { (transform) in
                                    Button(transform.title, systemImage: transform.symbolName) { self.add(.transform(transform)) }
                                }
                            }
                        }
                    }
                } header: {
                    Text("Steps")
                } footer: {
                    Text("Steps run from top to bottom. Touch and hold one to move it.")
                }

                Section {
                    TextField("Sample Text", text: self.$sample, axis: .vertical)

                    Text(self.editedFilter.apply(to: self.sample) ?? NSLocalizedString("This filter can't be used on that text.", comment: ""))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text("Try It")
                }
            }
            .navigationTitle(self.filter.steps.isEmpty ? "New Filter" : "Edit Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { self.dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm) {
                        self.onSave(self.editedFilter)
                        self.dismiss()
                    }
                    .disabled(self.editedFilter.name.isEmpty || self.rows.isEmpty || !self.rows.allSatisfy(\.step.isValid))
                }
            }
        }
    }

    private func add(_ step: CustomFilter.Step)
    {
        withAnimation { self.rows.append(Row(step: step)) }
    }
}

private struct StepRow: View
{
    @Binding var step: CustomFilter.Step

    var body: some View {
        switch self.step
        {
        case .transform(let transform):
            Label(transform.title, systemImage: transform.symbolName)

        case .replace(let find, let replacement, let isPattern):
            VStack(alignment: .leading, spacing: 10) {
                Text(self.step.title).font(.footnote).foregroundStyle(.secondary)
                self.field("Find", text: find) { self.step = .replace(find: $0, replacement: replacement, isPattern: isPattern) }
                self.field("Replace With", text: replacement) { self.step = .replace(find: find, replacement: $0, isPattern: isPattern) }
                Toggle("Regular Expression", isOn: Binding(get: { isPattern }, set: { self.step = .replace(find: find, replacement: replacement, isPattern: $0) }))

                if !self.step.isValid { Text("This pattern isn't complete.").font(.footnote).foregroundStyle(.red) }
            }

        case .surround(let before, let after):
            VStack(alignment: .leading, spacing: 10) {
                Text(self.step.title).font(.footnote).foregroundStyle(.secondary)
                self.field("Before", text: before) { self.step = .surround(before: $0, after: after) }
                self.field("After", text: after) { self.step = .surround(before: before, after: $0) }
            }
        }
    }

    /// Quotes and dashes have to stay as typed.
    private func field(_ title: LocalizedStringKey, text: String, onChange: @escaping (String) -> Void) -> some View
    {
        TextField(title, text: Binding(get: { text }, set: onChange))
            .font(.body.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.asciiCapable)
    }
}

private extension CustomFilter.Step
{
    var title: String {
        switch self
        {
        case .transform(let transform): return transform.title
        case .replace: return NSLocalizedString("Find and Replace", comment: "")
        case .surround: return NSLocalizedString("Add Text Around", comment: "")
        }
    }
}
