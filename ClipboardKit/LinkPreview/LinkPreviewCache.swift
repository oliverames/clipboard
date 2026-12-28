//
//  LinkPreviewCache.swift
//  ClipboardKit
//
//  Persists link previews to disk.
//
//  Site icons and titles rarely change, so keeping them on disk means the app
//  doesn't have to ask the network for them again every time it launches.
//

import UIKit
import ImageIO
import UniformTypeIdentifiers

/// A cached link preview, as stored on disk.
struct LinkPreviewEntry: Codable
{
    var url: String
    var title: String?
    var iconFileName: String?
    var photoFileName: String?
    var date: Date

    /// Which version of the fetch made it. Nil for previews from before versions, which had low-resolution icons.
    var version: Int?

    /// Whether to fetch it again the next time its link is on screen.
    var isOutdated: Bool {
        if self.version != LinkPreviewCache.version { return true }

        let isEmpty = (self.title == nil && self.iconFileName == nil && self.photoFileName == nil)
        return isEmpty && self.date.timeIntervalSinceNow < -LinkPreviewCache.retryInterval
    }
}

/// Stores link previews as an index file plus an icon and a photo for each.
final class LinkPreviewCache
{
    /// Raise this when previews change, so older ones are fetched again.
    static let version = 2

    /// How long to wait before trying a link again when nothing was found.
    static let retryInterval: TimeInterval = 60 * 60 * 24

    /// How many previews to keep. Older ones are dropped so the cache can't grow forever.
    private let maximumEntries = 200

    /// Icons are small, but a very old icon isn't worth keeping around.
    private let maximumAge: TimeInterval = 60 * 60 * 24 * 30

    private let directory: URL
    private let indexURL: URL

    private let queue = DispatchQueue(label: "com.oliverames.clipboard.linkpreviewcache", qos: .utility)

    init()
    {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.oliverames.clipboard")
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())

        self.directory = base.appendingPathComponent("LinkPreviews", isDirectory: true)
        self.indexURL = self.directory.appendingPathComponent("index.json")

        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: nil)
    }
}

extension LinkPreviewCache
{
    /// Reads every cached preview from disk.
    func loadEntries(completion: @escaping ([LinkPreviewEntry]) -> Void)
    {
        self.queue.async {
            let entries: [LinkPreviewEntry]

            if let data = try? Data(contentsOf: self.indexURL),
               let decoded = try? JSONDecoder().decode([LinkPreviewEntry].self, from: data)
            {
                entries = decoded
            }
            else
            {
                entries = []
            }

            completion(entries)
        }
    }

    /// Saves a preview, replacing any earlier version of it.
    func save(_ entry: LinkPreviewEntry, icon: Data?, photo: Data?)
    {
        self.queue.async {
            var entries = self.currentEntries()

            // The keyboard fetches no photos, and may not know about one the app has saved since.
            var entry = entry
            entry.photoFileName = entry.photoFileName ?? entries.first { $0.url == entry.url }?.photoFileName
            entries.removeAll { $0.url == entry.url }

            entries.append(entry)

            for (data, fileName) in [(icon, entry.iconFileName), (photo, entry.photoFileName)]
            {
                guard let data, let fileName else { continue }
                try? data.write(to: self.fileURL(for: fileName), options: .atomic)
            }

            self.write(self.pruned(entries))
        }
    }

    func fileURL(for fileName: String) -> URL
    {
        return self.directory.appendingPathComponent(fileName)
    }

    /// Shrinks an image to the size it's shown at. Decodes only what that size needs. Returns nil for data that isn't an image.
    static func resizedData(from data: Data, maximumPixelSize: Int, type: UTType) -> Data?
    {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }

        // An .ico file holds several sizes.
        let widths = (0 ..< CGImageSourceGetCount(source)).map { index in
            (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0
        }
        let largest = widths.indices.max { widths[$0] < widths[$1] } ?? 0

        // This never enlarges a smaller image.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, largest, options) else { return nil }

        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result as Data : nil
    }

    /// Loads a cached icon from disk.
    func icon(named fileName: String) -> UIImage?
    {
        guard let data = try? Data(contentsOf: self.directory.appendingPathComponent(fileName)) else { return nil }
        return UIImage(data: data)
    }
}

private extension LinkPreviewCache
{
    func currentEntries() -> [LinkPreviewEntry]
    {
        guard let data = try? Data(contentsOf: self.indexURL),
              let decoded = try? JSONDecoder().decode([LinkPreviewEntry].self, from: data) else { return [] }

        return decoded
    }

    func write(_ entries: [LinkPreviewEntry])
    {
        let entries = entries.sorted { $0.date > $1.date }
        let data = try? JSONEncoder().encode(entries)

        if let data = data
        {
            try? data.write(to: self.indexURL, options: .atomic)
        }
    }

    /// Drops the oldest previews, and any images that are no longer referenced.
    func pruned(_ entries: [LinkPreviewEntry]) -> [LinkPreviewEntry]
    {
        var entries = entries.sorted { $0.date > $1.date }

        if entries.count > self.maximumEntries
        {
            entries = Array(entries.prefix(self.maximumEntries))
        }

        let expirationDate = Date().addingTimeInterval(-self.maximumAge)
        entries.removeAll { $0.date < expirationDate }

        let referenced = Set(entries.flatMap { [$0.iconFileName, $0.photoFileName].compactMap { $0 } })

        if let files = try? FileManager.default.contentsOfDirectory(atPath: self.directory.path)
        {
            for file in files where file != self.indexURL.lastPathComponent && !referenced.contains(file)
            {
                try? FileManager.default.removeItem(at: self.directory.appendingPathComponent(file))
            }
        }

        return entries
    }
}

extension LinkPreviewCache
{
    /// A stable, unique file name for a URL's images.
    static func fileName(for url: String) -> String
    {
        var hash: UInt64 = 5381
        for byte in url.utf8
        {
            hash = (hash &* 33) &+ UInt64(byte)
        }

        return String(format: "%016llx", hash)
    }
}
