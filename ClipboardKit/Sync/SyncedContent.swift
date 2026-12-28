//
//  SyncedContent.swift
//  ClipboardKit
//
//  What iCloud keeps of a clipping and a list. New properties have to be optional, because older versions of the app
//  read and write these too.
//

import CoreData

public struct SyncedClipping: Codable, Equatable
{
    public struct Representation: Codable, Equatable
    {
        var uti: String
        var type: Int16
        var itemIndex: Int16
        var orderIndex: Int16
        var name: String?
        var data: Data?
        var string: String?
        var url: URL?
    }

    /// Everything but the content.
    public struct Details: Codable, Equatable
    {
        /// When it last changed, by the clock of the device that changed it.
        var modified: Date
        var device: String
        var date: Date
        var isPinned: Bool
        var isFavorite: Bool
        var trashedDate: Date?
        var title: String?
        var note: String?
        var category: String?
        var lists: [String]
    }

    public var id: String
    public var details: Details
    public var representations: [Representation]

    public init(id: String, details: Details, representations: [Representation])
    {
        self.id = id
        self.details = details
        self.representations = representations
    }
}

public struct SyncedList: Codable, Equatable
{
    public struct Details: Codable, Equatable
    {
        var modified: Date
        var name: String
        var date: Date
        var color: String?
        var icon: String?
        var rule: Data?
        var isShelf: Bool
    }

    public var id: String
    public var details: Details

    public init(id: String, details: Details)
    {
        self.id = id
        self.details = details
    }
}

/// A clipping or list that's gone here and still has to go from iCloud.
@objc(SyncDeletion)
public class SyncDeletion: NSManagedObject
{
    @NSManaged public private(set) var recordName: String
    @NSManaged public private(set) var isList: Bool

    @nonobjc class func fetchRequest() -> NSFetchRequest<SyncDeletion>
    {
        return NSFetchRequest<SyncDeletion>(entityName: "SyncDeletion")
    }

    static func add(_ recordName: String, isList: Bool, to context: NSManagedObjectContext)
    {
        let deletion = NSEntityDescription.insertNewObject(forEntityName: "SyncDeletion", into: context) as! SyncDeletion
        deletion.recordName = recordName
        deletion.isList = isList
    }
}
