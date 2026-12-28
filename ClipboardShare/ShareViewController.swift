//
//  ShareViewController.swift
//  ClipboardShare
//
//  Saves what another app shares, without going through the pasteboard.
//

import UIKit
import SwiftUI
import CoreData

import ClipboardKit

final class ShareViewController: UIViewController
{
    private var itemProviders: [NSItemProvider] {
        (self.extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()

        UserDefaults.shared.registerAppDefaults()

        let view = ShareView(count: self.itemProviders.count,
                             onSave: { [weak self] (listID, completionHandler) in self?.save(to: listID, completionHandler: completionHandler) },
                             onClose: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })
            .environment(\.managedObjectContext, DatabaseManager.shared.persistentContainer.viewContext)

        let hostingController = UIHostingController(rootView: view)
        self.addChild(hostingController)
        hostingController.view.frame = self.view.bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)
    }

    private func save(to listID: NSManagedObjectID?, completionHandler: @escaping (Error?) -> Void)
    {
        DatabaseManager.shared.saveDroppedItems(self.itemProviders, to: listID) { (result) in
            switch result
            {
            case .success, .failure(PasteboardError.duplicateItem): completionHandler(nil)
            case .failure(let error): completionHandler(error)
            }
        }
    }
}

private struct ShareView: View
{
    var count: Int
    var onSave: (NSManagedObjectID?, @escaping (Error?) -> Void) -> Void
    var onClose: () -> Void

    @State private var lists = [ClippingList]()
    @State private var listID: NSManagedObjectID?
    @State private var isReady = false
    @State private var isSaving = false
    @State private var error: String?
    @State private var isPartlySaved = false

    @Environment(\.managedObjectContext)
    private var context

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Add to List", selection: self.$listID) {
                        Text("None").tag(NSManagedObjectID?.none)
                        ForEach(self.lists, id: \.objectID) { Text($0.name).tag(Optional($0.objectID)) }
                    }
                    .labelsHidden()
                } header: {
                    Text("Add to List")
                } footer: {
                    if let error = self.error { Text(error).foregroundStyle(.red) }
                    else if self.count > 1 { Text("\(self.count) items are saved as separate clippings.") }
                }
            }
            .pickerStyle(.inline)
            .navigationTitle("Save to Clipboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel, action: self.onClose)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if self.isSaving { ProgressView() }
                    else if self.isPartlySaved { Button("Done", role: .confirm, action: self.onClose) }
                    else { Button("Save", role: .confirm, action: self.save).disabled(!self.isReady) }
                }
            }
        }
        .onAppear(perform: self.prepare)
    }

    private func prepare()
    {
        DatabaseManager.shared.prepare { (result) in
            DispatchQueue.main.async {
                switch result
                {
                case .success:
                    self.lists = ((try? self.context.fetch(ClippingList.fetchRequest())) as? [ClippingList] ?? []).filter { !$0.isSmart }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    self.isReady = true
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }

    private func save()
    {
        self.isSaving = true
        self.onSave(self.listID) { (error) in
            self.isSaving = false
            if let error { self.error = error.localizedDescription } else { self.onClose() }
            if error is PartialSaveError { self.isPartlySaved = true }
        }
    }
}
