//
//  LinkPreviewStore.swift
//  ClipboardKit
//

import UIKit
import Combine
import LinkPresentation
import UniformTypeIdentifiers

/// Presentation helpers shared by the history list and the keyboard.
public extension PasteboardItem
{
    /// The web link this clipping holds, if any.
    var linkURL: URL? {
        guard self.combinedText == nil else { return nil }
        return LinkPreviewStore.linkURL(for: self.preferredRepresentation)
    }

    /// The text this clipping shows before any link preview arrives.
    var contentText: String? {
        if let text = self.combinedText { return text }
        guard let representation = self.preferredRepresentation else { return nil }
        return representation.stringValue ?? representation.attributedStringValue?.string ?? representation.urlValue?.absoluteString
    }

    /// The text to search or measure. It takes the copy's plain text when there is one, because reading formatted text is slow.
    var searchableText: String? {
        self.combinedText ?? self.representations.first { $0.type == .text && $0.itemIndex == 0 }?.stringValue ?? self.contentText
    }

    /// What to call the clipping when it has no text: a document's name, or how many images or documents there are.
    var filesTitle: String? {
        guard let type = self.preferredRepresentation?.type, type == .image || type == .document else { return nil }

        let files = self.files
        guard files.count > 1 else { return files.first?.documentName }

        let types = Set(files.map(\.type))
        if types == [.image] { return String(format: NSLocalizedString("%d Images", comment: ""), files.count) }
        if types == [.document] { return String(format: NSLocalizedString("%d Documents", comment: ""), files.count) }
        return String(format: NSLocalizedString("%d Files", comment: ""), files.count)
    }

    /// What names the clipping in a list: the title someone gave it, its text, the words in its image, or its files.
    var listTitle: String? {
        if let title = self.customTitle ?? self.contentText ?? self.filesTitle { return title }
        guard self.hasRecognizedText, let text = self.recognizedText else { return nil }
        return text.prefix(300).split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// A short relative age, such as "now", "36s", "5m", or "2d".
    func ageText(relativeTo now: Date = Date()) -> String
    {
        if now.timeIntervalSince(self.date) < 2
        {
            return NSLocalizedString("now", comment: "")
        }

        return PasteboardItem.ageFormatter.string(from: self.date, to: now) ?? ""
    }

    private static let ageFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.second, .minute, .hour, .day]
        return formatter
    }()
}

public struct LinkPreview
{
    /// New for each fetch, so views know to load the photo again.
    let id = UUID()

    public var title: String?
    public var icon: UIImage?

    /// The page's photo, if it was fetched since the app started.
    var photo: UIImage?

    /// Where an earlier photo is saved. It's only read when it's shown.
    var photoURL: URL?

    public var hasPhoto: Bool { self.photo != nil || self.photoURL != nil }

    public func loadPhoto() async -> UIImage?
    {
        if let photo = self.photo { return photo }
        guard let photoURL = self.photoURL else { return nil }
        return await UIImage(contentsOfFile: photoURL.path)?.byPreparingForDisplay()
    }
}

/// Fetches titles, site icons and page photos for web links.
///
/// Fetching only happens when a row for a link is displayed, and only when Generate Link Previews is on.
/// Clipboard monitoring never calls into this store.
@MainActor
public final class LinkPreviewStore: ObservableObject
{
    public static let shared = LinkPreviewStore()

    @Published public private(set) var previews = [URL: LinkPreview]()

    /// Fetches run a few at a time, in the order their links came on screen.
    private static let maximumFetches = 3
    private var waitingURLs = [URL]()
    private var fetchingURLs = Set<URL>()

    /// Previews to fetch again once their link is on screen. The old preview shows until then.
    private var outdatedURLs = Set<URL>()
    private var iconFileNames = [URL: String]()
    private var photoFileNames = [URL: String]()

    private let cache = LinkPreviewCache()

    /// Cached previews are read from disk, so wait for them before deciding to fetch.
    private var isCacheLoaded = false
    private var deferredFetches = Set<URL>()

    /// How many previews were restored from disk.
    public private(set) var cachedPreviewCount = 0

    private init()
    {
        self.cache.loadEntries { [weak self, cache] (entries) in
            // This runs on the cache's queue, where decoding every icon doesn't hold up the app.
            let previews = entries.reduce(into: [URL: LinkPreview]()) { (previews, entry) in
                guard let url = URL(string: entry.url) else { return }
                let icon = entry.iconFileName.flatMap { cache.icon(named: $0) }
                // Extensions get little memory, so there an icon is only decoded once it shows.
                previews[url] = LinkPreview(title: entry.title, icon: Self.isExtension ? icon : icon?.preparingForDisplay() ?? icon, photoURL: entry.photoFileName.map { cache.fileURL(for: $0) })
            }

            Task { @MainActor in
                guard let self = self else { return }

                for entry in entries
                {
                    guard let url = URL(string: entry.url) else { continue }
                    self.iconFileNames[url] = entry.iconFileName
                    self.photoFileNames[url] = entry.photoFileName
                    if entry.isOutdated { self.outdatedURLs.insert(url) }
                }

                // All at once, because every change here updates the rows on screen.
                self.previews = previews
                self.cachedPreviewCount = entries.count
                self.isCacheLoaded = true

                let deferred = self.deferredFetches
                self.deferredFetches.removeAll()

                for url in deferred
                {
                    self.fetchPreviewIfNeeded(for: url)
                }
            }
        }
    }
}

public extension LinkPreviewStore
{
    /// The title and picture saved for a link, read from disk. For the widget, which shows a few links and then stops.
    nonisolated static func savedPreview(for url: URL, maximumPixelSize: Int) -> (title: String?, image: UIImage?)
    {
        let cache = LinkPreviewCache()
        guard let entry = cache.currentEntries().first(where: { $0.url == url.absoluteString }) else { return (nil, nil) }

        let data = entry.photoFileName.flatMap { try? Data(contentsOf: cache.fileURL(for: $0)) }
        return (entry.title, data.flatMap { UIImage.thumbnail(of: $0, maximumPixelSize: maximumPixelSize) })
    }

    /// Returns the web link a clipping holds, if any.
    nonisolated static func linkURL(for representation: PasteboardItemRepresentation?) -> URL?
    {
        let candidate: URL?

        switch representation?.type
        {
        case .url: candidate = representation?.urlValue
        case .text: candidate = URL(string: representation?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        default: candidate = nil
        }

        guard let url = candidate, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    func preview(for url: URL) -> LinkPreview?
    {
        return self.previews[url]
    }

    func fetchPreviewIfNeeded(for url: URL)
    {
        guard UserDefaults.shared.generateLinkPreviews, url.scheme?.lowercased() == "https" else { return }
        guard self.previews[url] == nil || (self.outdatedURLs.contains(url) && !Self.isExtension) else { return }
        guard !self.fetchingURLs.contains(url), !self.waitingURLs.contains(url) else { return }

        // Wait for the cached previews to load, so a preview that's already on disk
        // doesn't get fetched again.
        guard self.isCacheLoaded else
        {
            self.deferredFetches.insert(url)
            return
        }

        self.waitingURLs.append(url)
        self.startWaitingFetches()
    }
}

private extension LinkPreviewStore
{
    /// Tiles are at most about 60 points wide, and a photo about 400.
    nonisolated static let iconPixelSize = 240
    nonisolated static let photoPixelSize = 1200

    /// An icon this wide fills any tile, so there's no need to look for a larger one.
    nonisolated static let sharpIconPixelSize = 120

    /// The keyboard has little memory, so it leaves photos for the app to fetch.
    nonisolated static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    func startWaitingFetches()
    {
        while self.fetchingURLs.count < Self.maximumFetches, !self.waitingURLs.isEmpty
        {
            let url = self.waitingURLs.removeFirst()
            self.fetchingURLs.insert(url)

            Task {
                await self.fetch(url)
                self.fetchingURLs.remove(url)
                self.startWaitingFetches()
            }
        }
    }

    func fetch(_ url: URL) async
    {
        let metadataProvider = LPMetadataProvider()
        metadataProvider.timeout = 10
        // Reading the page shouldn't tell the site who shared it.
        let address = LinkCleaner.clean(url)
        let metadata = try? await metadataProvider.startFetchingMetadata(for: address)

        let icon = await Self.loadIcon(for: address, systemIcon: metadata?.iconProvider)
        let photo = Self.isExtension ? nil : await Self.loadPhoto(from: metadata?.imageProvider)

        // A refresh that finds nothing, such as without a connection, keeps what an older one found.
        let existing = self.previews[url]
        let name = LinkPreviewCache.fileName(for: url.absoluteString)
        let entry = LinkPreviewEntry(url: url.absoluteString,
                                     title: metadata?.title ?? existing?.title,
                                     iconFileName: (icon != nil) ? name + ".png" : self.iconFileNames[url],
                                     photoFileName: (photo != nil) ? name + ".jpg" : self.photoFileNames[url],
                                     date: Date(),
                                     version: Self.isExtension ? nil : LinkPreviewCache.version)

        self.outdatedURLs.remove(url)
        self.iconFileNames[url] = entry.iconFileName
        self.photoFileNames[url] = entry.photoFileName
        self.cache.save(entry, icon: icon, photo: photo)
        self.previews[url] = LinkPreview(title: entry.title,
                                         icon: icon.flatMap(UIImage.init(data:)) ?? existing?.icon,
                                         photo: photo.flatMap(UIImage.init(data:)) ?? existing?.photo,
                                         photoURL: (photo == nil) ? existing?.photoURL : nil)
    }

    /// The first icon sharp enough for a tile, otherwise the largest one found.
    nonisolated static func loadIcon(for url: URL, systemIcon: NSItemProvider?) async -> Data?
    {
        if let artworkURL = await LinkIconFinder.appArtworkURL(for: url), let artwork = await LinkIconFinder.data(from: artworkURL),
           let icon = LinkPreviewCache.resizedData(from: artwork, maximumPixelSize: self.iconPixelSize, type: .png)
        {
            return icon
        }

        var best: (data: Data, width: CGFloat)?

        func consider(_ data: Data?) -> Bool
        {
            guard let data, let icon = LinkPreviewCache.resizedData(from: data, maximumPixelSize: self.iconPixelSize, type: .png),
                  let width = UIImage(data: icon)?.size.width else { return false }
            if width > (best?.width ?? 0) { best = (icon, width) }
            return width >= CGFloat(self.sharpIconPixelSize)
        }

        for iconURL in await LinkIconFinder.iconURLs(for: url).prefix(5)
        {
            if consider(await LinkIconFinder.data(from: iconURL)) { return best?.data }
        }

        _ = consider(await self.loadImageData(from: systemIcon))
        return best?.data
    }

    nonisolated static func loadPhoto(from provider: NSItemProvider?) async -> Data?
    {
        guard let data = await self.loadImageData(from: provider),
              let photo = LinkPreviewCache.resizedData(from: data, maximumPixelSize: self.photoPixelSize, type: .jpeg),
              let size = UIImage(data: photo)?.size, size.width >= 400 else { return nil }
        return photo
    }

    nonisolated static func loadImageData(from provider: NSItemProvider?) async -> Data?
    {
        guard let provider, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }

        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { (data, _) in
                continuation.resume(returning: data)
            }
        }
    }
}
