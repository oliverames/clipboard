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
        
        public var localizedName: String {
            switch self
            {
            case .text: return NSLocalizedString("Text", comment: "")
            case .attributedText: return NSLocalizedString("Text", comment: "")
            case .url: return NSLocalizedString("URL", comment: "")
            case .image: return NSLocalizedString("Image", comment: "")
            case .document: return NSLocalizedString("Document", comment: "")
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
            }
        }
    }
}

extension PasteboardItemRepresentation.RepresentationType
{
    var isFile: Bool { self == .image || self == .document }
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
            completionHandler(self.combined(snapshots.map { self.representations(for: $0, in: context) }, in: context))
        }
    }

    /// Every format of the first item, and the images and documents of the rest, up to a total size.
    private static func combined(_ items: [[PasteboardItemRepresentation]], in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
        var combined = [PasteboardItemRepresentation]()
        var size = 0

        for (index, representations) in items.filter({ !$0.isEmpty }).enumerated()
        {
            for representation in representations
            {
                size += representation.data?.count ?? 0

                guard index == 0 || (representation.type.isFile && size <= self.maximumTotalSize) else {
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
        let documentTypes: [UTType] = [.pdf, .epub, .compositeContent, .spreadsheet, .presentation, .archive, .audiovisualContent]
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

    private static func representations(for snapshot: [String: Data], in context: NSManagedObjectContext) -> [PasteboardItemRepresentation]
    {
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
        if let (uti, data) = firstEntry(conformingTo: supportedImageUTIs), data.count <= UserDefaults.shared.maximumClippingSize
        {
            usedTypeIdentifiers.insert(uti)
            representations.append(PasteboardItemRepresentation(uti: uti, data: data, type: .image, context: context))
        }

        var supportedURLUTIs = [kUTTypeFileURL, kUTTypeURL]

        if let uti = self.documentType(in: snapshot.keys.sorted()), let data = snapshot[uti]
        {
            let isAlone = representations.isEmpty && !snapshot.keys.contains(where: self.isWebLink)
            let name = snapshot[UTI.suggestedName].flatMap { String(data: $0, encoding: .utf8) }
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

        return representations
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

    public static func representations(for itemProvider: NSItemProvider, in context: NSManagedObjectContext, completionHandler: @escaping ([PasteboardItemRepresentation]) -> Void)
    {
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
        if let uti = supportedAttributedTextUTIs.first(where: { itemProvider.hasItemConformingToTypeIdentifier($0 as String) }), itemProvider.canLoadObject(ofClass: NSAttributedString.self)
        {
            dispatchGroup.enter()
            
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti as String) { (data, error) in
                context.perform {
                    switch Result(data, error)
                    {
                    case .failure(let error): print(error)
                    case .success(let data):
                        let representation = PasteboardItemRepresentation(uti: uti as String, data: data, type: .attributedText, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        let supportedImageUTIs = [kUTTypePNG, kUTTypeJPEG, kUTTypeImage]
        if let uti = supportedImageUTIs.first(where: { itemProvider.hasItemConformingToTypeIdentifier($0 as String) }), itemProvider.canLoadObject(ofClass: UIImage.self)
        {
            dispatchGroup.enter()
            
            itemProvider.loadDataRepresentation(forTypeIdentifier: uti as String) { (data, error) in
                context.perform {
                    switch Result(data, error)
                    {
                    case .failure(let error): print(error)
                    case .success(let data):
                        guard data.count <= UserDefaults.shared.maximumClippingSize else { break }
                        
                        let representation = PasteboardItemRepresentation(uti: uti as String, data: data, type: .image, context: context)
                        representations.append(representation)
                    }
                    
                    dispatchGroup.leave()
                }
            }
        }
        
        // As with a snapshot, a file with text, an image or a web link beside it is only saved as a document when something names it.
        let typeIdentifiers = itemProvider.registeredTypeIdentifiers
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
                    guard let indexA = itemProvider.registeredTypeIdentifiers.firstIndex(of: a.uti) else { return false }
                    guard let indexB = itemProvider.registeredTypeIdentifiers.firstIndex(of: b.uti) else { return false }
                    
                    return indexA < indexB
                })
                
                completionHandler(sortedRepresentations)
            }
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
        case .document: return self.data
        }
    }
    
    var pasteboardValue: Any? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.data
        case .url: return self.url
        case .image, .document: return self.data
        }
    }
    
    var stringValue: String? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.htmlReader?.string ?? self.attributedStringValue?.string
        case .url: return self.urlValue?.absoluteString
        case .image, .document: return nil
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

    /// What kind of file it is, such as "PDF document".
    var typeName: String? { UTType(self.uti)?.localizedDescription }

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
