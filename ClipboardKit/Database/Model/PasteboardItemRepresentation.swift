//
//  PasteboardItemRepresentation.swift
//  Clipboard
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import CoreData
import ImageIO
import MobileCoreServices
import UniformTypeIdentifiers

extension PasteboardItemRepresentation
{
    @objc public enum RepresentationType: Int16, CaseIterable
    {
        case text
        case attributedText
        case url
        case image
        case document

        /// A format Clipboard doesn't show, kept so that the app it came from can paste everything it copied.
        case other
        
        public var localizedName: String {
            switch self
            {
            case .text: return NSLocalizedString("Text", comment: "")
            case .attributedText: return NSLocalizedString("Text", comment: "")
            case .url: return NSLocalizedString("URL", comment: "")
            case .image: return NSLocalizedString("Image", comment: "")
            case .document: return NSLocalizedString("Document", comment: "")
            case .other: return NSLocalizedString("App Format", comment: "")
            }
        }

        public var symbolName: String {
            switch self
            {
            case .text: return "text.alignleft"
            case .attributedText: return "textformat"
            case .url: return "link"
            case .image: return "photo"
            case .document: return "doc"
            case .other: return "shippingbox"
            }
        }
    }
}

extension PasteboardItemRepresentation.RepresentationType
{
    public var isFile: Bool { self == .image || self == .document }
}

@objc(PasteboardItemRepresentation)
public class PasteboardItemRepresentation: NSManagedObject
{
    /* Properties */
    @NSManaged public private(set) var uti: String
    @NSManaged public private(set) var type: RepresentationType
    
    /// Which of the copied items this belongs to. A copy of three photos has three.
    @NSManaged public private(set) var itemIndex: Int16

    /// Its place among the clipping's representations.
    @NSManaged var orderIndex: Int16

    /// A document's file name, when the copy had one.
    @NSManaged public private(set) var name: String?

    @NSManaged private var data: Data?
    @NSManaged private var string: String?
    @NSManaged private var url: URL?
    
    /// Takes the trackers out of the link this holds, if it holds nothing else. Returns whether there were any.
    func cleanLink() -> Bool
    {
        guard let link = LinkPreviewStore.linkURL(for: self) else { return false }

        let cleanLink = LinkCleaner.clean(link)
        guard cleanLink != link else { return false }

        if self.type == .url { self.url = cleanLink } else { self.string = cleanLink.absoluteString }
        return true
    }

    /* Relationships */
    @NSManaged public var item: PasteboardItem?
    @NSManaged private var preferringItem: PasteboardItem? // Inverse of PasteboardItem.preferredRepresentation.
    
    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?)
    {
        super.init(entity: entity, insertInto: context)
    }
    
    private init(uti: String, type: RepresentationType, context: NSManagedObjectContext)
    {
        super.init(entity: PasteboardItemRepresentation.entity(), insertInto: context)
        self.uti = uti
        self.type = type
    }
    
    private convenience init(uti: String, text: String, context: NSManagedObjectContext)
    {
        self.init(uti: uti, type: .text, context: context)
        self.string = text
    }
    
    private convenience init(uti: String, data: Data, type: RepresentationType, context: NSManagedObjectContext)
    {
        self.init(uti: uti, type: type, context: context)
        self.data = data
    }
    
    private convenience init(uti: String, url: URL, context: NSManagedObjectContext)
    {
        self.init(uti: uti, type: .url, context: context)
        self.url = url
    }
    
    /// Everything it holds, for iCloud.
    var syncedContent: SyncedClipping.Representation {
        .init(uti: self.uti, type: self.type.rawValue, itemIndex: self.itemIndex, orderIndex: self.orderIndex, name: self.name, data: self.data, string: self.string, url: self.url)
    }

    convenience init?(_ content: SyncedClipping.Representation, context: NSManagedObjectContext)
    {
        guard let type = RepresentationType(rawValue: content.type) else { return nil }

        self.init(uti: content.uti, type: type, context: context)
        self.itemIndex = content.itemIndex
        self.orderIndex = content.orderIndex
        self.name = content.name
        self.data = content.data
        self.string = content.string
        self.url = content.url
    }

    static func text(_ text: String, context: NSManagedObjectContext) -> PasteboardItemRepresentation
    {
        PasteboardItemRepresentation(uti: UTType.utf8PlainText.identifier, text: text, context: context)
    }

    /// Builds representations from a snapshot read directly from the pasteboard daemon, with one dictionary per copied item.
    ///
    /// The daemon can return more types than we display, so this mirrors the limited set of
    /// representations loaded from `NSItemProvider` and picks at most one type per category.
    public static func representations(for snapshots: [[String: Data]], in context: NSManagedObjectContext, completionHandler: @escaping ([PasteboardItemRepresentation]) -> Void)
    {
        context.perform {
            let representations = self.combined(snapshots.map { self.representations(for: $0, in: context) }, in: context)

            // Empty formats are left out, but a copy of nothing else is still a copy of empty text.
            let hasOnlyEmptyText = representations.isEmpty && snapshots.contains { $0.contains { $0.value.isEmpty && PasteboardFormats.isPlainText($0.key) } }
            completionHandler(hasOnlyEmptyText ? [.text("", context: context)] : representations)
        }
    }

    /// Every format of every item, up to a total size.
    private static func combined(_ items: [[PasteboardItemRepresentation]], in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
        var combined = [PasteboardItemRepresentation]()
        var size = 0

        for (index, representations) in items.filter({ !$0.isEmpty }).enumerated()
        {
            for representation in representations
            {
                size += representation.data?.count ?? 0

                guard index == 0 || size <= self.maximumTotalSize else {
                    context.delete(representation)
                    continue
                }

                representation.itemIndex = Int16(clamping: index)
                combined.append(representation)
            }
        }

        return combined
    }

    /// Several images can be too much for an extension's memory together, even when each one is within the limit.
    private static var maximumTotalSize: Int { 3 * UserDefaults.shared.maximumClippingSize }

    /// The type to save a file as, or nil if it has none that's saved as a document.
    public static func documentType(in typeIdentifiers: some Sequence<String>) -> String?
    {
        let documentTypes: [UTType] = [.pdf, .epub, .compositeContent, .spreadsheet, .presentation, .archive, .audiovisualContent, .font, .threeDContent, .database]
        let otherTypes: [UTType] = [.text, .rtfd, .flatRTFD, .webArchive, .image, .url]

        return typeIdentifiers.first { (typeIdentifier) in
            guard let type = UTType(typeIdentifier), !otherTypes.contains(where: type.conforms) else { return false }
            return documentTypes.contains(where: type.conforms)
        }
    }

    /// Whether a document is what was copied, though it has text or a picture beside it.
    ///
    /// Some apps put a file's name or a thumbnail next to the file. Others add a PDF of whatever is copied, and that isn't
    /// worth saving, so a document only counts when something names it.
    static func isCopiedFile(_ typeIdentifier: String, text: String?, name: String?, fileURL: URL?) -> Bool
    {
        guard let type = UTType(typeIdentifier) else { return false }

        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNamed = [text, name, fileURL?.lastPathComponent].contains { (name) in
            guard let name, name.count <= 255, !name.contains(where: { $0.isNewline || $0 == "/" }) else { return false }

            let fileExtension = (name as NSString).pathExtension
            guard !fileExtension.isEmpty, let namedType = UTType(filenameExtension: fileExtension) else { return false }
            return namedType.conforms(to: type) || type.conforms(to: namedType)
        }
        if isNamed { return true }

        guard let name, !name.isEmpty else { return false }
        if let text { return text == name }

        // Only a picture is beside it. A Live Photo has a name and a video, and it's still a photo.
        return !type.conforms(to: .audiovisualContent)
    }

    /// A file that's all there is to a copied item. Empty if it's too large.
    private static func files(_ typeIdentifier: String, data: Data, name: String?, in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
        guard data.count <= UserDefaults.shared.maximumClippingSize else { return [] }

        // A color has no file, but it can be written down.
        if typeIdentifier == "com.apple.uikit.color", let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIColor.self, from: data)
        {
            return [.text(ClippingColor(color).hex, context: context), PasteboardItemRepresentation(uti: typeIdentifier, data: data, type: .other, context: context)]
        }

        let document = PasteboardItemRepresentation(uti: typeIdentifier, data: data, type: .document, context: context)
        document.name = name ?? self.name(in: data, typeIdentifier: typeIdentifier)
        return [document]
    }

    /// The person or event that a contact or calendar file is about.
    private static func name(in data: Data, typeIdentifier: String) -> String?
    {
        guard let type = UTType(typeIdentifier), type.conforms(to: .vCard) || type.conforms(to: .calendarEvent),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return nil }
        return text.firstMatch(of: #/(?:^|[\r\n])(?:FN|SUMMARY)(?:;[^:\r\n]*)?:([^\r\n]+)/#.matchingSemantics(.unicodeScalar)).map { String($0.1).replacing("\\", with: "") }
    }

    private static func representations(for snapshot: [String: Data], in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
        let snapshot = snapshot.filter { !$0.value.isEmpty }
        let typeIdentifiers = snapshot.keys.sorted()
        let suggestedName = snapshot[UTI.suggestedName].flatMap { String(data: $0, encoding: .utf8) }

        if let uti = PasteboardFormats.wholeFileType(in: typeIdentifiers, isNamed: suggestedName != nil || snapshot[UTType.fileURL.identifier] != nil), let data = snapshot[uti]
        {
            return self.files(uti, data: data, name: suggestedName, in: context)
        }

        var representations = [PasteboardItemRepresentation]()
        var usedTypeIdentifiers = Set<String>()

        func firstEntry(conformingTo typeIdentifiers: [CFString], where isAccepted: ((String) -> Bool)? = nil) -> (String, Data)?
        {
            for candidate in typeIdentifiers
            {
                for (typeIdentifier, data) in snapshot where !usedTypeIdentifiers.contains(typeIdentifier)
                {
                    guard UTTypeConformsTo(typeIdentifier as CFString, candidate) else { continue }
                    guard isAccepted?(typeIdentifier) ?? true else { continue }
                    return (typeIdentifier, data)
                }
            }
            return nil
        }

        let supportedTextUTIs = [kUTTypeUTF8PlainText, kUTTypePlainText, kUTTypeText]
        if let (uti, data) = firstEntry(conformingTo: supportedTextUTIs, where: { (uti) in
            // public.text also covers rich text, which is handled below.
            return !UTTypeConformsTo(uti as CFString, kUTTypeRTF)
                && !UTTypeConformsTo(uti as CFString, kUTTypeHTML)
                && !UTTypeConformsTo(uti as CFString, kUTTypeRTFD)
                && !UTTypeConformsTo(uti as CFString, kUTTypeFlatRTFD)
        })
        {
            if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
            {
                usedTypeIdentifiers.insert(uti)
                representations.append(PasteboardItemRepresentation(uti: uti, text: text, context: context))
            }
        }

        let supportedAttributedTextUTIs = [kUTTypeRTF, kUTTypeHTML, kUTTypeFlatRTFD, kUTTypeRTFD]
        if let (uti, data) = firstEntry(conformingTo: supportedAttributedTextUTIs)
        {
            usedTypeIdentifiers.insert(uti)
            representations.append(PasteboardItemRepresentation(uti: uti, data: data, type: .attributedText, context: context))
        }

        let supportedImageUTIs = [kUTTypePNG, kUTTypeJPEG, kUTTypeImage]
        if let (uti, data) = firstEntry(conformingTo: supportedImageUTIs, where: PasteboardFormats.isPicture), data.count <= UserDefaults.shared.maximumClippingSize
        {
            usedTypeIdentifiers.insert(uti)
            representations.append(PasteboardItemRepresentation(uti: uti, data: data, type: .image, context: context))
        }

        var supportedURLUTIs = [kUTTypeFileURL, kUTTypeURL]

        if let uti = self.documentType(in: typeIdentifiers), let data = snapshot[uti]
        {
            let isAlone = representations.isEmpty && !snapshot.keys.contains(where: self.isWebLink)
            let name = suggestedName
            let fileURL = snapshot[UTType.fileURL.identifier].flatMap(self.url)

            if isAlone || self.isCopiedFile(uti, text: representations.first { $0.type == .text }?.string, name: name, fileURL: fileURL)
            {
                let isWithinLimit = (data.count <= UserDefaults.shared.maximumClippingSize)
                if isAlone, !isWithinLimit { return [] }

                if isWithinLimit
                {
                    let document = PasteboardItemRepresentation(uti: uti, data: data, type: .document, context: context)
                    document.name = name
                    representations = self.addingDocument(document, to: representations, in: context)

                    // A copied file also has its location, which only the app it came from can open.
                    supportedURLUTIs = snapshot.keys.contains(where: self.isWebLink) ? [kUTTypeURL] : []
                    usedTypeIdentifiers.insert(UTType.fileURL.identifier)
                }
            }
        }

        if let (uti, data) = firstEntry(conformingTo: supportedURLUTIs), let url = Self.url(from: data)
        {
            usedTypeIdentifiers.insert(uti)
            representations.append(PasteboardItemRepresentation(uti: uti, url: url, context: context))
        }

        if self.isOnlyFileLocation(representations), let uti = PasteboardFormats.additionalTypes(in: typeIdentifiers, loaded: []).first, let data = snapshot[uti]
        {
            let files = self.files(uti, data: data, name: suggestedName, in: context)
            guard files.isEmpty else { representations.forEach(context.delete); return files }
        }

        let additionalTypes = PasteboardFormats.additionalTypes(in: typeIdentifiers, loaded: representations.map(\.uti))
        guard !representations.isEmpty else
        {
            return additionalTypes.first.flatMap { (uti) in snapshot[uti].map { self.files(uti, data: $0, name: suggestedName, in: context) } } ?? []
        }

        return representations + additionalTypes.compactMap { (uti) in
            guard !usedTypeIdentifiers.contains(uti), let data = snapshot[uti], data.count <= PasteboardFormats.maximumAdditionalSize else { return nil }
            return PasteboardItemRepresentation(uti: uti, data: data, type: .other, context: context)
        }
    }

    /// Only the app a file came from can open its location, so a file of a type iOS doesn't know is worth more than that.
    private static func isOnlyFileLocation(_ representations: [PasteboardItemRepresentation]) -> Bool
    {
        !representations.isEmpty && representations.allSatisfy { $0.type == .url && $0.urlValue?.isFileURL == true }
    }

    /// A document takes the place of its picture, which would count as a second file.
    private static func addingDocument(_ document: PasteboardItemRepresentation, to representations: [PasteboardItemRepresentation], in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
        representations.filter { $0.type == .image }.forEach(context.delete)
        return representations.filter { $0.type != .image } + [document]
    }

    private static func isWebLink(_ typeIdentifier: String) -> Bool
    {
        guard let type = UTType(typeIdentifier) else { return false }
        return type.conforms(to: .url) && !type.conforms(to: .fileURL)
    }

    /// A copied link and its address as text, the two formats most apps give one.
    public static func snapshot(of url: URL) -> [String: Data]
    {
        let address = Data(url.absoluteString.utf8)
        return [kUTTypeURL as String: address, kUTTypeUTF8PlainText as String: address]
    }

    private static func url(from data: Data) -> URL?
    {
        // UIPasteboard stores a link as a property list of its address and base. Its bytes also read as UTF-16 text, so this goes first.
        if data.starts(with: Data("bplist".utf8)),
           let parts = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String], let address = parts.first
        {
            return URL(string: address, relativeTo: parts.dropFirst().first.flatMap(URL.init(string:)))?.absoluteURL
        }

        let textEncodings: [String.Encoding] = [.utf8, .utf16]
        for encoding in textEncodings
        {
            guard let string = String(data: data, encoding: encoding) else { continue }

            let trimmedString = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmedString)
            {
                return url
            }
        }

        if let url = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSURL.self, from: data)
        {
            return url as URL
        }

        return URL(dataRepresentation: data, relativeTo: nil)
    }

    /// Loads the items one after another, so that several large images are never all being read at once.
    public static func representations(for itemProviders: [NSItemProvider], in context: NSManagedObjectContext, completionHandler: @escaping ([PasteboardItemRepresentation]) -> Void)
    {
        func load(_ remaining: ArraySlice<NSItemProvider>, _ loaded: [[PasteboardItemRepresentation]])
        {
            let size = loaded.joined().reduce(0) { $0 + ($1.data?.count ?? 0) }
            guard let itemProvider = remaining.first, size <= self.maximumTotalSize else { return completionHandler(self.combined(loaded, in: context)) }
            self.representations(for: itemProvider, in: context) { load(remaining.dropFirst(), loaded + [$0]) }
        }

        context.perform { load(itemProviders[...], []) }
    }

    /// Asks for everything at once and hands over the data. Items dragged from another app can only be read right after the drop.
    static func loadSnapshots(of itemProviders: [NSItemProvider], completionHandler: @escaping ([[String: Data]]) -> Void)
    {
        var snapshots = [[String: Data]](repeating: [:], count: itemProviders.count)
        let lock = NSLock()
        let group = DispatchGroup()

        for (index, itemProvider) in itemProviders.enumerated()
        {
            let types = itemProvider.registeredTypeIdentifiers
            if let name = itemProvider.suggestedName { lock.withLock { snapshots[index][UTI.suggestedName] = Data(name.utf8) } }

            for type in PasteboardFormats.wantedTypes(in: types, isNamed: itemProvider.suggestedName != nil || types.contains(UTType.fileURL.identifier))
            {
                group.enter()
                itemProvider.loadDataRepresentation(forTypeIdentifier: type) { (data, _) in
                    lock.withLock { snapshots[index][type] = data }
                    group.leave()
                }
            }
        }

        group.notify(queue: .global()) { completionHandler(lock.withLock { snapshots }) }
    }

    public static func representations(for itemProvider: NSItemProvider, in context: NSManagedObjectContext, completionHandler: @escaping ([PasteboardItemRepresentation]) -> Void)
    {
        let typeIdentifiers = itemProvider.registeredTypeIdentifiers

        if let uti = PasteboardFormats.wholeFileType(in: typeIdentifiers, isNamed: itemProvider.suggestedName != nil || typeIdentifiers.contains(UTType.fileURL.identifier))
        {
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti) { (data, _) in
                context.perform { completionHandler(data.map { self.files(uti, data: $0, name: itemProvider.suggestedName, in: context) } ?? []) }
            }
            return
        }

        /// The type the item really has, so that a HEIC photo is pasted as one.
        func registeredType(conformingTo candidates: [CFString], where isAccepted: (String) -> Bool = { _ in true }) -> String?
        {
            candidates.compactMap { (candidate) in typeIdentifiers.first { UTTypeConformsTo($0 as CFString, candidate) && isAccepted($0) } }.first
        }

        var representations = [PasteboardItemRepresentation]()
        
        let dispatchGroup = DispatchGroup()
        
        let supportedTextUTIs = [kUTTypeUTF8PlainText, kUTTypePlainText, kUTTypeText]
        if let uti = supportedTextUTIs.first(where: { itemProvider.hasItemConformingToTypeIdentifier($0 as String) }), itemProvider.canLoadObject(ofClass: NSString.self)
        {
            dispatchGroup.enter()
            
            itemProvider.loadObject(ofClass: NSString.self) { (text, error) in
                context.perform {
                    switch Result(text, error)
                    {
                    case .failure(let error): print(error)
                    case .success(let text):
                        let representation = PasteboardItemRepresentation(uti: uti as String, text: text as! String, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        let supportedAttributedTextUTIs = [kUTTypeRTF, kUTTypeHTML, kUTTypeFlatRTFD, kUTTypeRTFD]
        if let uti = registeredType(conformingTo: supportedAttributedTextUTIs)
        {
            dispatchGroup.enter()
            
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti) { (data, error) in
                context.perform {
                    switch Result(data, error)
                    {
                    case .failure(let error): print(error)
                    case .success(let data):
                        let representation = PasteboardItemRepresentation(uti: uti, data: data, type: .attributedText, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        let supportedImageUTIs = [kUTTypePNG, kUTTypeJPEG, kUTTypeImage]
        if let uti = registeredType(conformingTo: supportedImageUTIs, where: PasteboardFormats.isPicture)
        {
            dispatchGroup.enter()
            
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti) { (data, error) in
                context.perform {
                    switch Result(data, error)
                    {
                    case .failure(let error): print(error)
                    case .success(let data):
                        guard data.count <= UserDefaults.shared.maximumClippingSize else { break }
                        
                        let representation = PasteboardItemRepresentation(uti: uti, data: data, type: .image, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        // As with a snapshot, a file with text, an image or a web link beside it is only saved as a document when something names it.
        let documentType = self.documentType(in: typeIdentifiers)
        let isAlone = !(supportedTextUTIs + supportedAttributedTextUTIs + supportedImageUTIs).contains { itemProvider.hasItemConformingToTypeIdentifier($0 as String) } && !typeIdentifiers.contains(where: self.isWebLink)

        func loadDocument(_ uti: String, completionHandler: @escaping () -> Void)
        {
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti) { (data, error) in
                context.perform {
                    if let data, data.count <= UserDefaults.shared.maximumClippingSize
                    {
                        let document = PasteboardItemRepresentation(uti: uti, data: data, type: .document, context: context)
                        document.name = itemProvider.suggestedName
                        representations = self.addingDocument(document, to: representations, in: context)
                    }

                    completionHandler()
                }
            }
        }

        if isAlone, let documentType
        {
            dispatchGroup.enter()
            loadDocument(documentType) { dispatchGroup.leave() }
        }

        let supportedURLUTIs = isAlone && documentType != nil ? [] : [kUTTypeFileURL, kUTTypeURL]
        if let uti = supportedURLUTIs.first(where: { itemProvider.hasItemConformingToTypeIdentifier($0 as String) }), itemProvider.canLoadObject(ofClass: NSURL.self)
        {
            dispatchGroup.enter()
            
            itemProvider.loadObject(ofClass: NSURL.self) { (url, error) in
                context.perform {
                    switch Result(url, error)
                    {
                    case .failure(let error as NSError) where error.domain == NSItemProvider.errorDomain && error.code == NSItemProvider.ErrorCode.unavailableCoercionError.rawValue:
                        // Ignore, corrupted data.
                        break
                        
                    case .failure(let error): print("Failed to load URL.", error)
                        
                    case .success(let url):
                        let representation = PasteboardItemRepresentation(uti: uti as String, url: url as! URL, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        func finish()
        {
            context.perform {
                let sortedRepresentations = representations.sorted(by: { (a, b) -> Bool in
                    guard let indexA = typeIdentifiers.firstIndex(of: a.uti) else { return false }
                    guard let indexB = typeIdentifiers.firstIndex(of: b.uti) else { return false }
                    
                    return indexA < indexB
                })

                loadAdditionalTypes(besides: sortedRepresentations)
            }
        }

        /// Reads the formats that only matter for pasting. The copy doesn't wait long for them.
        func loadAdditionalTypes(besides representations: [PasteboardItemRepresentation])
        {
            let needsFile = representations.isEmpty || self.isOnlyFileLocation(representations)
            let additionalTypes = PasteboardFormats.additionalTypes(in: typeIdentifiers, loaded: needsFile ? [] : representations.map(\.uti))
            guard !additionalTypes.isEmpty else { return completionHandler(representations) }

            var additional = [String: Data]()
            var isFinished = false // Only used on the context's queue, as is the rest.

            func finish()
            {
                guard !isFinished else { return }
                isFinished = true

                guard !needsFile else
                {
                    let files = additional.first.map { self.files($0.key, data: $0.value, name: itemProvider.suggestedName, in: context) } ?? []
                    guard !files.isEmpty else { return completionHandler(representations) }
                    representations.forEach(context.delete)
                    return completionHandler(files)
                }

                completionHandler(representations + additionalTypes.compactMap { (uti) in
                    guard let data = additional[uti], data.count <= PasteboardFormats.maximumAdditionalSize else { return nil }
                    return PasteboardItemRepresentation(uti: uti, data: data, type: .other, context: context)
                })
            }

            let group = DispatchGroup()
            for uti in additionalTypes
            {
                group.enter()
                itemProvider.loadDataRepresentation(forTypeIdentifier: uti) { (data, _) in
                    context.perform {
                        if let data, !data.isEmpty { additional[uti] = data }
                        group.leave()
                    }
                }
            }
            group.notify(queue: .global()) { context.perform(finish) }

            guard !representations.isEmpty else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { context.perform(finish) }
        }

        dispatchGroup.notify(queue: .global()) {
            context.perform {
                let fileRepresentation = representations.first { $0.urlValue?.isFileURL == true }

                // The document can be large, so it's only read once the rest shows that it's what was copied.
                guard !isAlone, let documentType,
                      self.isCopiedFile(documentType, text: representations.first { $0.type == .text }?.string, name: itemProvider.suggestedName, fileURL: fileRepresentation?.urlValue)
                else { return finish() }

                loadDocument(documentType) {
                    // Only the app the file came from can open its location.
                    if let fileRepresentation, representations.contains(where: { $0.type == .document })
                    {
                        representations.removeAll { $0 === fileRepresentation }
                        context.delete(fileRepresentation)
                    }
                    finish()
                }
            }
        }
    }
}

extension PasteboardItemRepresentation
{
    @nonobjc class func fetchRequest() -> NSFetchRequest<PasteboardItemRepresentation>
    {
        return NSFetchRequest<PasteboardItemRepresentation>(entityName: "PasteboardItemRepresentation")
    }
}

public extension PasteboardItemRepresentation
{
    var value: Any? {
        switch self.type
        {
        case .text: return self.stringValue
        case .attributedText: return self.attributedStringValue
        case .url: return self.urlValue
        case .image: return self.imageValue
        case .document, .other: return self.data
        }
    }
    
    var pasteboardValue: Any? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.data
        case .url: return self.url
        case .image, .document, .other: return self.data
        }
    }
    
    var stringValue: String? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.htmlReader?.string ?? self.attributedStringValue?.string
        case .url: return self.urlValue?.absoluteString
        case .image, .document, .other: return nil
        }
    }
    
    var imageValue: UIImage? {
        guard let data = self.data, let image = UIImage(data: data) else { return nil }
        return image
    }
    
    /// How large an image is in pixels, the way it's shown. Reads only the start of the file, so it doesn't decode the image.
    var imagePixelSize: CGSize? {
        guard self.type == .image, let data = self.data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat, let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }

        // Orientations 5 to 8 are turned on their side.
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// What kind of file it is, such as "PDF document", or an app's own name for a format iOS doesn't know.
    var typeName: String? {
        if let description = UTType(self.uti)?.localizedDescription { return description.prefix(1).localizedUppercase + description.dropFirst() }
        return self.uti.hasPrefix("dyn.") ? nil : self.uti
    }

    /// An icon for the kind of file a document is.
    var documentSymbolName: String {
        guard let type = UTType(self.uti) else { return "doc" }

        let symbols: [(type: UTType, name: String)] = [
            (.vCard, "person.crop.rectangle"), (.calendarEvent, "calendar"), (.svg, "scribble.variable"), (.font, "textformat"), (.threeDContent, "cube"),
            (.spreadsheet, "tablecells"), (.commaSeparatedText, "tablecells"), (.presentation, "play.rectangle"), (.epub, "book"), (.audio, "waveform"), (.audiovisualContent, "film"),
            (.archive, "archivebox"), (.folder, "folder"), (.sourceCode, "chevron.left.forwardslash.chevron.right"), (.text, "doc.plaintext"), (.pdf, "doc.richtext")
        ]
        return symbols.first { type.conforms(to: $0.type) }?.name ?? "doc"
    }

    /// The document's file name with its extension, or what kind of file it is.
    var documentName: String? {
        guard self.type == .document else { return nil }
        let type = UTType(self.uti)

        guard let name = self.name, !name.isEmpty else { return type?.localizedDescription ?? RepresentationType.document.localizedName }
        guard let fileExtension = type?.preferredFilenameExtension, (name as NSString).pathExtension.isEmpty else { return name }
        return name + "." + fileExtension
    }

    var urlValue: URL? {
        return self.url
    }
    
    var dataValue: Data? {
        return self.data
    }
    
    private var htmlReader: HTMLReader? {
        guard UTTypeConformsTo(self.uti as CFString, kUTTypeHTML) else { return nil }
        return self.data.map(HTMLReader.init(data:)) ?? self.string.map(HTMLReader.init(_:))
    }

    var attributedStringValue: NSAttributedString? {
        if let htmlReader = self.htmlReader { return htmlReader.attributedString }

        let type: NSAttributedString.DocumentType
        
        switch self.uti
        {
        case let uti as CFString where UTTypeConformsTo(uti, kUTTypeRTF): type = .rtf
        case let uti as CFString where UTTypeConformsTo(uti, kUTTypeRTFD): type = .rtfd
        case let uti as CFString where UTTypeConformsTo(uti, kUTTypeFlatRTFD): type = .rtfd
            
        default: return nil
        }
        
        guard let data = self.data ?? self.string?.data(using: .utf8) else { return nil }
        
        let attributedString = try? NSAttributedString(data: data, options: [.documentType : type], documentAttributes: nil)
        return attributedString
    }
}
