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
    @State private var result = ""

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

                    Menu {
                        Button("Find and Replace", systemImage: "magnifyingglass") { self.add(.replace(find: "", replacement: "", isPattern: false)) }
                        Button("Add Text Around", systemImage: "quote.opening") { self.add(.surround(before: "", after: "")) }
                        Button("JavaScript", systemImage: "curlybraces") { self.add(.script("return text")) }

                        ForEach(ClippingTransform.Group.allCases, id: \.self) { (group) in
                            Menu(group.title) {
                                ForEach(ClippingTransform.allCases.filter { $0.group == group }, id: \.self) { (transform) in
                                    Button(transform.title, systemImage: transform.symbolName) { self.add(.transform(transform)) }
                                }
                            }
                        }
                    } label: {
                        Label("Add Step", systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                } header: {
                    Text("Steps")
                } footer: {
                    Text("Steps run from top to bottom. Touch and hold one to move it.")
                }

                Section {
                    TextField("Sample Text", text: self.$sample, axis: .vertical)

                    Text(self.result)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text("Try It")
                }
            }
            .task(id: TryOut(steps: self.rows.map(\.step), sample: self.sample)) { await self.tryOut() }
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

    private struct TryOut: Equatable
    {
        var steps: [CustomFilter.Step]
        var sample: String
    }

    /// Off the main thread, since a script can take a while.
    private func tryOut() async
    {
        let (filter, sample) = (self.editedFilter, self.sample)

        // Waits for a pause in the typing before it runs a script.
        if filter.steps.contains(where: { if case .script = $0 { true } else { false } }) { try? await Task.sleep(for: .milliseconds(400)) }
        guard !Task.isCancelled else { return }

        let result = await Task.detached { filter.apply(to: sample) ?? filter.scriptError(on: sample) ?? NSLocalizedString("This filter can't be used on that text.", comment: "") }.value
        if !Task.isCancelled { self.result = result }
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

        case .replace(let find, _, _):
            VStack(alignment: .leading, spacing: 10) {
                Text(self.step.title).font(.footnote).foregroundStyle(.secondary)
                self.field("Find", text: self.$step.first)
                self.field("Replace With", text: self.$step.second)
                Toggle("Regular Expression", isOn: self.$step.isPattern)

                if !find.isEmpty, !self.step.isValid { Text("This pattern isn't complete.").font(.footnote).foregroundStyle(.red) }
            }

        case .surround:
            VStack(alignment: .leading, spacing: 10) {
                Text(self.step.title).font(.footnote).foregroundStyle(.secondary)
                self.field("Before", text: self.$step.first)
                self.field("After", text: self.$step.second)
            }

        case .script(let script):
            VStack(alignment: .leading, spacing: 10) {
                Text(self.step.title).font(.footnote).foregroundStyle(.secondary)
                CodeField(title: "return text", text: self.$step.first)
                if let error = FilterScript.syntaxError(in: script) { Text(error).font(.footnote).foregroundStyle(.red) }
                Text("Gets the clipping as text and returns the new text. It can't reach the internet or your files, and stops after half a second.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>) -> some View
    {
        CodeField(title: title, text: text)
    }
}

/// A text field that leaves quotes and dashes as they're typed. SwiftUI's own can't be told to.
private struct CodeField: View
{
    var title: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        CodeTextView(text: self.$text)
            .overlay(alignment: .topLeading) {
                if self.text.isEmpty
                {
                    Text(self.title)
                        .font(.callout.monospaced())
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text(self.title))
    }
}

private struct CodeTextView: UIViewRepresentable
{
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView
    {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.spellCheckingType = .no
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context)
    {
        context.coordinator.text = self.$text
        if textView.text != self.text { textView.text = self.text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize?
    {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: self.$text) }

    final class Coordinator: NSObject, UITextViewDelegate
    {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ textView: UITextView) { self.text.wrappedValue = textView.text }
    }
}

/// What the fields change, one part at a time.
private extension CustomFilter.Step
{
    var first: String {
        get {
            switch self
            {
            case .replace(let find, _, _): return find
            case .surround(let before, _): return before
            case .script(let script): return script
            case .transform: return ""
            }
        }
        set {
            switch self
            {
            case .replace(_, let replacement, let isPattern): self = .replace(find: newValue, replacement: replacement, isPattern: isPattern)
            case .surround(_, let after): self = .surround(before: newValue, after: after)
            case .script: self = .script(newValue)
            case .transform: break
            }
        }
    }

    var second: String {
        get {
            switch self
            {
            case .replace(_, let replacement, _): return replacement
            case .surround(_, let after): return after
            case .transform, .script: return ""
            }
        }
        set {
            switch self
            {
            case .replace(let find, _, let isPattern): self = .replace(find: find, replacement: newValue, isPattern: isPattern)
            case .surround(let before, _): self = .surround(before: before, after: newValue)
            case .transform, .script: break
            }
        }
    }

    var isPattern: Bool {
        get { if case .replace(_, _, let isPattern) = self { return isPattern } else { return false } }
        set { if case .replace(let find, let replacement, _) = self { self = .replace(find: find, replacement: replacement, isPattern: newValue) } }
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
        case .script: return NSLocalizedString("JavaScript", comment: "")
        }
    }
}
