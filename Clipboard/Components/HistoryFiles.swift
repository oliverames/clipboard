//
//  HistoryFiles.swift
//  Clipboard
//
//  Exporting a list or the history to a file, and importing one.
//

import CoreData
import SwiftUI
import UniformTypeIdentifiers

import ClipboardKit

enum HistoryFiles
{
    private static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)

    static func exportHistory() async throws -> URL
    {
        try await self.export(named: String(format: NSLocalizedString("Clipboard %@", comment: "Date"), Date().formatted(.iso8601.year().month().day()))) {
            try DatabaseManager.shared.exportHistory(to: $0)
        }
    }

    static func export(listID: NSManagedObjectID, named name: String, clippings: [NSManagedObjectID]) async throws -> URL
    {
        try await self.export(named: name) { try DatabaseManager.shared.export(listID: listID, clippings: clippings, to: $0) }
    }

    private static func export(named name: String, _ write: @escaping (URL) throws -> Void) async throws -> URL
    {
        try await Task.detached(priority: .userInitiated) {
            self.deleteExports()
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)

            let fileName = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
            let url = self.directory.appendingPathComponent(fileName, isDirectory: false).appendingPathExtension("clippings")
            try write(url)
            return url
        }.value
    }

    /// The file is only needed until it's been shared.
    static func deleteExports()
    {
        try? FileManager.default.removeItem(at: self.directory)
    }

    /// Reads a file that another app may own.
    static func read<T>(_ url: URL, _ body: @escaping (URL) throws -> T) async throws -> T
    {
        try await Task.detached(priority: .userInitiated) {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            return try body(url)
        }.value
    }

    /// Imports the file, and says what came of it.
    @MainActor static func importMessage(for url: URL) async -> (title: String, message: String?)
    {
        do
        {
            let result = try await self.read(url) { try DatabaseManager.shared.importArchive(from: $0) }
            SmartCategorizer.shared.run()
            SpotlightIndexer.shared.update()

            guard result.added > 0 else { return (NSLocalizedString("Nothing New to Add", comment: ""), NSLocalizedString("Your history already has everything in this file.", comment: "")) }

            let added = String(format: NSLocalizedString(result.added == 1 ? "Added %d Clipping" : "Added %d Clippings", comment: ""), result.added)
            guard result.known > 0 else { return (added, nil) }
            return (added, String(format: NSLocalizedString(result.known == 1 ? "%d was already here." : "%d were already here.", comment: ""), result.known))
        }
        catch
        {
            Diagnostics.shared.log("Failed to import a file: \((error as NSError).domain) \((error as NSError).code)")
            return (NSLocalizedString("Couldn't Import the File", comment: ""), error.localizedDescription)
        }
    }

    /// Asks before importing a file that was opened from another app, because someone else may have sent it.
    @MainActor static func open(_ url: URL, from presenter: UIViewController)
    {
        func show(_ title: String, _ message: String?, actions: [UIAlertAction])
        {
            let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
            actions.forEach(alertController.addAction)

            var front = presenter
            while let presented = front.presentedViewController, !presented.isBeingDismissed { front = presented }
            front.present(alertController, animated: true)
        }

        let okay = UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default)

        Task {
            do
            {
                let summary = try await self.read(url) { try ClippingArchive.summary(of: $0) }
                let title = summary.listName.map { String(format: NSLocalizedString("Import “%@”?", comment: "List name"), $0) } ?? NSLocalizedString("Import This History?", comment: "")
                let count = String(format: NSLocalizedString(summary.clippingCount == 1 ? "It has %d clipping." : "It has %d clippings.", comment: ""), summary.clippingCount)

                show(title, count + " " + NSLocalizedString("They're added to yours, and nothing is replaced.", comment: ""), actions: [
                    .cancel,
                    UIAlertAction(title: NSLocalizedString("Import", comment: ""), style: .default) { _ in
                        Task {
                            let (title, message) = await self.importMessage(for: url)
                            show(title, message, actions: [okay])
                        }
                    }
                ])
            }
            catch
            {
                show(NSLocalizedString("Couldn't Import the File", comment: ""), error.localizedDescription, actions: [okay])
            }
        }
    }
}

/// The export and import rows in Settings.
struct HistoryFilesSection: View
{
    private struct ExportedFile: Identifiable
    {
        let url: URL
        var id: URL { self.url }
    }

    @State private var isWorking = false
    @State private var isImporting = false
    @State private var exportedFile: ExportedFile?
    @State private var result: (title: String, message: String?)?

    var body: some View {
        Section {
            Button("Export Everything…", action: self.export)
                .sheet(item: self.$exportedFile, onDismiss: HistoryFiles.deleteExports) { (file) in
                    ActivityView(url: file.url).presentationDetents([.medium, .large])
                }

            Button("Import…") { self.isImporting = true }
                .fileImporter(isPresented: self.$isImporting, allowedContentTypes: [.clippingArchive]) { (result) in
                    guard case .success(let url) = result else { return }
                    self.isWorking = true
                    Task {
                        self.result = await HistoryFiles.importMessage(for: url)
                        self.isWorking = false
                    }
                }
        } header: {
            HStack {
                Text("Backup")
                if self.isWorking { ProgressView() }
            }
        } footer: {
            Text("The file has your history, lists and My Filters. Locked lists, sign-in codes, the Trash and Older Clippings aren't in it. It isn't encrypted, so keep it somewhere private.")
        }
        .disabled(self.isWorking)
        .alert(self.result?.title ?? "", isPresented: Binding(get: { self.result != nil }, set: { if !$0 { self.result = nil } })) {
            Button("OK") {}
        } message: {
            if let message = self.result?.message { Text(message) }
        }
    }

    private func export()
    {
        self.isWorking = true
        Task {
            do { self.exportedFile = ExportedFile(url: try await HistoryFiles.exportHistory()) }
            catch { self.result = (NSLocalizedString("Couldn't Export the History", comment: ""), error.localizedDescription) }
            self.isWorking = false
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable
{
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [self.url], applicationActivities: nil) }
    func updateUIViewController(_ viewController: UIActivityViewController, context: Context) {}
}
