//
//  PasteboardItemRepresentation.swift
//  Clipboard
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import CoreData
import MobileCoreServices

extension PasteboardItemRepresentation
{
    @objc public enum RepresentationType: Int16, CaseIterable
    {
        case text
        case attributedText
        case url
        case image
        
        public var localizedName: String {
            switch self
            {
            case .text: return NSLocalizedString("Text", comment: "")
            case .attributedText: return NSLocalizedString("Text", comment: "")
            case .url: return NSLocalizedString("URL", comment: "")
            case .image: return NSLocalizedString("Image", comment: "")
            }
        }

        public var symbolName: String {
            switch self
            {
            case .text: return "text.alignleft"
            case .attributedText: return "textformat"
            case .url: return "link"
            case .image: return "photo"
            }
        }
    }
}

@objc(PasteboardItemRepresentation)
public class PasteboardItemRepresentation: NSManagedObject
{
    /* Properties */
    @NSManaged public private(set) var uti: String
    @NSManaged public private(set) var type: RepresentationType
    
    @NSManaged private var data: Data?
    @NSManaged private var string: String?
    @NSManaged private var url: URL?
    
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
    
    /// Builds representations from a snapshot read directly from the pasteboard daemon.
    ///
    /// The daemon can return more types than we display, so this mirrors the limited set of
    /// representations loaded from `NSItemProvider` and picks at most one type per category.
    public static func representations(for snapshot: [String: Data], in context: NSManagedObjectContext, completionHandler: @escaping ([PasteboardItemRepresentation]) -> Void)
    {
        context.perform {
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

            let supportedURLUTIs = [kUTTypeFileURL, kUTTypeURL]
            if let (uti, data) = firstEntry(conformingTo: supportedURLUTIs), let url = Self.url(from: data)
            {
                usedTypeIdentifiers.insert(uti)
                representations.append(PasteboardItemRepresentation(uti: uti, url: url, context: context))
            }

            completionHandler(representations)
        }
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
        
        let supportedURLUTIs = [kUTTypeFileURL, kUTTypeURL]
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
        
        dispatchGroup.notify(queue: .global()) {
            context.perform {
                let sortedRepresentations = representations.sorted(by: { (a, b) -> Bool in
                    guard let indexA = itemProvider.registeredTypeIdentifiers.firstIndex(of: a.uti) else { return false }
                    guard let indexB = itemProvider.registeredTypeIdentifiers.firstIndex(of: b.uti) else { return false }
                    
                    return indexA < indexB
                })
                
                completionHandler(sortedRepresentations)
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
        }
    }
    
    var pasteboardValue: Any? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.data
        case .url: return self.url
        case .image: return self.data
        }
    }
    
    var stringValue: String? {
        switch self.type
        {
        case .text: return self.string
        case .attributedText: return self.htmlReader?.string ?? self.attributedStringValue?.string
        case .url: return self.urlValue?.absoluteString
        case .image: return nil
        }
    }
    
    var imageValue: UIImage? {
        guard let data = self.data, let image = UIImage(data: data) else { return nil }
        return image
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
