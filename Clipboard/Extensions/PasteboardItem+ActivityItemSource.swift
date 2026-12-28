//
//  PasteboardItem+ActivityItemSource.swift
//  Clipboard
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import MobileCoreServices
import UniformTypeIdentifiers

import ClipboardKit

extension PasteboardItem
{
    /// What to hand the share sheet. Documents and sets of images go as files, so each keeps its name.
    @MainActor func activityItems() async -> [Any]
    {
        let files = self.files
        guard files.count > 1 || files.contains(where: { $0.type == .document }) else { return [self] }

        let urls = await self.writeFiles()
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

extension PasteboardItem: UIActivityItemSource
{
    public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any
    {
        guard let representation = self.preferredRepresentation else { return NSNull() }
        
        switch representation.type
        {
        case .text: return ""
        case .attributedText: return NSAttributedString(string: "")
        case .url: return URL(string: "http://apple.com")!
        case .image, .document, .other: return Data()
        }
    }
    
    public func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String
    {
        return self.preferredRepresentation?.uti ?? kUTTypeImage as String
    }
    
    public func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any?
    {
        guard let representation = self.preferredRepresentation else { return nil }
        
        if activityType == UIActivity.ActivityType.copyToPasteboard
        {
            let itemProvider = NSItemProvider()            
            
            for representation in self.representations
            {
                itemProvider.registerItem(forTypeIdentifier: representation.uti) { (completionHandler, expectedClass, options) in
                    completionHandler?(representation.pasteboardValue as? NSSecureCoding, nil)
                }
            }

            // Add our own UTI representation to distinguish from other copies.
            itemProvider.registerItem(forTypeIdentifier: UTI.clipping) { (completionHandler, expectedClass, options) in
                completionHandler?([:] as NSDictionary, nil)
            }
            
            return itemProvider
        }
        else
        {
            // _Don't_ return pasteboard value, instead return the logical object value.
            // This way, inline data such as text won't accidentally appear as attachments in some share extensions.
            return representation.value
        }
    }
}
