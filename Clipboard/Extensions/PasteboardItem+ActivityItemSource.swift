//
//  PasteboardItem+ActivityItemSource.swift
//  Clipboard
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import LinkPresentation
import MobileCoreServices
import UniformTypeIdentifiers

import ClipboardKit

extension UIActivityViewController
{
    /// Shares the clippings, and takes them off their shelves once that's done.
    @MainActor static func sharing(_ items: [PasteboardItem]) async -> UIActivityViewController
    {
        var activityItems = [Any]()
        for item in items where !item.isGone { activityItems += await item.activityItems() }

        let activityViewController = UIActivityViewController(activityItems: activityItems, applicationActivities: [CopyClippingsActivity(items: items)])
        activityViewController.excludedActivityTypes = [.copyToPasteboard]
        activityViewController.completionWithItemsHandler = { (_, isCompleted, _, _) in
            if isCompleted { DatabaseManager.shared.takeOffShelves(items) }
        }
        return activityViewController
    }
}

/// Copies as the rest of the app does: every format, and marked as the app's own copy. The system's Copy keeps neither.
private final class CopyClippingsActivity: UIActivity
{
    private let items: [PasteboardItem]

    init(items: [PasteboardItem])
    {
        self.items = items
        super.init()
    }

    override class var activityCategory: UIActivity.Category { .action }
    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("com.oliverames.clipboard.copy") }
    override var activityTitle: String? { NSLocalizedString("Copy", comment: "") }
    override var activityImage: UIImage? { UIImage(systemName: "doc.on.doc") }

    override func canPerform(withActivityItems activityItems: [Any]) -> Bool { true }

    override func perform()
    {
        UIPasteboard.general.copy(self.items.filter { !$0.isGone })
        self.activityDidFinish(true)
    }
}

extension PasteboardItem
{
    /// What to hand the share sheet. Documents and sets of images go as files, so each keeps its name.
    @MainActor func activityItems() async -> [Any]
    {
        let files = self.files
        let itemCount = self.itemCount
        let needsFiles = files.count > 1 || files.contains(where: { $0.type == .document }) || (itemCount > 1 && !files.isEmpty)

        let urls = needsFiles ? await self.writeFiles() : []
        guard itemCount == 1 else
        {
            // Several things copied together, such as two links, all go.
            let others = self.representationsByItem.filter { (representations) in urls.isEmpty || !representations.contains(where: \.type.isFile) }
            return others.compactMap { ClippingPart(item: self, representations: $0) } + urls
        }
        guard !urls.isEmpty else { return [self] }

        let hasText = self.preferredRepresentation?.type != .image && self.preferredRepresentation?.type != .document
        return (hasText ? [self] : []) + urls
    }

    /// Writes the clipping's images and documents to temporary files, away from the main thread because they can be large.
    @MainActor func writeFiles() async -> [URL]
    {
        let objectID = self.objectID
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()

        return await context.perform {
            (try? context.existingObject(with: objectID) as? PasteboardItem)?.writeTemporaryFiles() ?? []
        }
    }

    private func writeTemporaryFiles() -> [URL]
    {
        let clippingsDirectory = FileManager.default.temporaryDirectory.appending(path: "Clippings", directoryHint: .isDirectory)

        // A preview or a share that's still open needs its files, so only old ones go.
        for url in (try? FileManager.default.contentsOfDirectory(at: clippingsDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        {
            guard let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, date.timeIntervalSinceNow < -60 * 60 else { continue }
            try? FileManager.default.removeItem(at: url)
        }

        let directory = clippingsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        return self.files.enumerated().compactMap { (index, file) in
            guard let data = file.dataValue else { return nil }

            let type = UTType(file.uti)
            var name = (file.name ?? "").replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
            if name.isEmpty { name = String(format: NSLocalizedString("%@ %d", comment: "Image 2"), file.type.localizedName, index + 1) }
            if (name as NSString).pathExtension.isEmpty, let fileExtension = type?.preferredFilenameExtension { name += "." + fileExtension }

            var url = directory.appending(path: name)
            if FileManager.default.fileExists(atPath: url.path) { url = directory.appending(path: "\(index + 1) \(name)") }

            do
            {
                try data.write(to: url, options: .completeFileProtection)
                return url
            }
            catch
            {
                return nil
            }
        }
    }
}

/// One of several things copied together, for the share sheet.
private final class ClippingPart: NSObject, UIActivityItemSource
{
    let item: PasteboardItem
    let representation: PasteboardItemRepresentation

    init?(item: PasteboardItem, representations: [PasteboardItemRepresentation])
    {
        guard let representation = representations.max(by: { $0.type.priority < $1.type.priority }) else { return nil }
        self.item = item
        self.representation = representation
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any
    {
        self.representation.placeholder
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata?
    {
        self.item.activityViewControllerLinkMetadata(activityViewController)
    }

    func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String
    {
        self.representation.uti
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any?
    {
        self.representation.value
    }
}

private extension PasteboardItemRepresentation
{
    var placeholder: Any {
        switch self.type
        {
        case .text: return ""
        case .attributedText: return NSAttributedString(string: "")
        case .url: return URL(string: "http://apple.com")!
        case .image, .document, .other: return Data()
        }
    }
}

extension PasteboardItem: UIActivityItemSource
{
    public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any
    {
        return self.preferredRepresentation?.placeholder ?? NSNull()
    }
    
    /// What the top of the share sheet shows.
    public func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata?
    {
        let kind = ClippingKind(self, detectsCode: false)
        let title = self.customTitle ?? self.linkURL.flatMap { LinkPreviewStore.savedPreview(for: $0, maximumPixelSize: 1).title } ?? self.listTitle ?? kind.title

        let metadata = LPLinkMetadata()
        metadata.title = title.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return metadata
    }

    public func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String
    {
        return self.preferredRepresentation?.uti ?? kUTTypeImage as String
    }
    
    public func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any?
    {
        // _Don't_ return pasteboard value, instead return the logical object value.
        // This way, inline data such as text won't accidentally appear as attachments in some share extensions.
        return self.preferredRepresentation?.value
    }
}
