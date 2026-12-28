//
//  ImageTextReader.swift
//  Clipboard
//
//  Reads the words in copied images, so search finds a screenshot by what it says. It happens on the device, and only
//  while the app is on screen.
//

import UIKit
import CoreData
import ImageIO
import Vision

import ClipboardKit

enum ImageTextReader
{
    /// Enough for the small text of a tall screenshot, without holding a whole photo in memory.
    private static let maximumPixelSize = 3_000

    /// Reads every image that hasn't been read, newest first, saving after each one.
    static func readAll() async
    {
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()

        while await UIApplication.shared.applicationState == .active
        {
            do
            {
                guard let (objectID, images) = try await context.perform({ try self.nextImages(in: context) }) else { return }

                var texts = [String]()
                for image in images { texts.append(await self.text(in: image)) }

                let text = texts.filter { !$0.isEmpty }.joined(separator: "\n\n")
                try await context.perform { try DatabaseManager.shared.setRecognizedText([objectID: text], in: context) }
            }
            catch
            {
                Diagnostics.shared.log("Reading images stopped: \(error)")
                return
            }
        }
    }

    /// The words in an image, line by line. Empty if there are none, or if it can't be read.
    static func text(in image: CGImage) async -> String
    {
        var request = RecognizeTextRequest()
        request.automaticallyDetectsLanguage = true

        let observations = (try? await request.perform(on: image)) ?? []
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func nextImages(in context: NSManagedObjectContext) throws -> (NSManagedObjectID, [CGImage])?
    {
        // Lets go of the last images.
        context.reset()

        let request = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        request.predicate = NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND expiredDate == nil AND recognizedText == nil AND ANY representations.type == %d", PasteboardItemRepresentation.RepresentationType.image.rawValue)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        request.fetchLimit = 1

        guard let item = try context.fetch(request).first else { return nil }

        let images = item.files.filter { $0.type == .image }.compactMap { (file) in
            autoreleasepool { file.dataValue.flatMap(self.image) }
        }
        return (item.objectID, images)
    }

    private static func image(from data: Data) -> CGImage?
    {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: self.maximumPixelSize
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
