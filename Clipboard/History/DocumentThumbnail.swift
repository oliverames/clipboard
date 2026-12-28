//
//  DocumentThumbnail.swift
//  Clipboard
//
//  A picture of a document's first page, a contact, a font or whatever else Quick Look can draw.
//

import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers

enum DocumentThumbnail
{
    /// Nil for files Quick Look has nothing but an icon for.
    static func make(from data: Data, typeIdentifier: String, size: CGSize) async -> UIImage?
    {
        guard let type = UTType(typeIdentifier), let fileExtension = type.preferredFilenameExtension else { return nil }

        // Quick Look only reads files.
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + fileExtension)
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? data.write(to: url, options: .completeFileProtection)) != nil else { return nil }

        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
    }
}
