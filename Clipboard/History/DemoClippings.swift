//
//  DemoClippings.swift
//  Clipboard
//
//  Debug builds only. Fills an empty history with sample clippings so every screen can be
//  reviewed and screenshotted in the simulator, which can't capture copies from other apps.
//
//      simctl launch <device> com.oliverames.clipboard -ClipboardDemoData YES
//
//  Add -ClipboardSkipOnboarding YES to go straight to the history, or NO to show onboarding again.
//  Add -ClipboardDemoScreen <name> to open one screen; HistoryViewController lists the names.
//

#if DEBUG

import UIKit
import CoreData
import UniformTypeIdentifiers

import ClipboardKit

enum DemoClippings
{
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ClipboardDemoData") }

    static func skipOnboardingIfRequested()
    {
        guard let skip = UserDefaults.standard.object(forKey: "ClipboardSkipOnboarding") as? String else { return }
        UserDefaults.shared.hasCompletedOnboarding = (skip == "YES")
    }

    static func seedIfRequested()
    {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { DropProbe.showIfRequested() }
        guard self.isRequested else { return }

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        context.perform {
            let request = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            guard (try? context.count(for: request)) == 0 else { return }

            self.seed(in: context)
        }
    }
}

private extension DemoClippings
{
    struct Sample
    {
        var objects: [NSItemProviderWriting]
        var file: (typeIdentifier: String, contents: String)?
        var minutesAgo: Double
        var isFavorite = false
        var isPinned = false
        var isTrashed = false
        var listName: String?

        init(object: NSItemProviderWriting, minutesAgo: Double, isFavorite: Bool = false, isPinned: Bool = false, isTrashed: Bool = false, listName: String? = nil)
        {
            self.init(objects: [object], minutesAgo: minutesAgo, isFavorite: isFavorite, isPinned: isPinned, isTrashed: isTrashed, listName: listName)
        }

        init(objects: [NSItemProviderWriting], minutesAgo: Double, isFavorite: Bool = false, isPinned: Bool = false, isTrashed: Bool = false, listName: String? = nil)
        {
            self.objects = objects
            self.minutesAgo = minutesAgo
            self.isFavorite = isFavorite
            self.isPinned = isPinned
            self.isTrashed = isTrashed
            self.listName = listName
        }
    }

    /// A copy that's only a file, as a contact is.
    private static func file(_ typeIdentifier: String, _ contents: String, minutesAgo: Double) -> Sample
    {
        var sample = Sample(objects: [], minutesAgo: minutesAgo)
        sample.file = (typeIdentifier, contents)
        return sample
    }

    /// A one-page PDF with a name.
    final class Document: NSObject, NSItemProviderWriting
    {
        static let writableTypeIdentifiersForItemProvider = [UTType.pdf.identifier]

        func loadData(withTypeIdentifier typeIdentifier: String, forItemProviderCompletionHandler completionHandler: @escaping @Sendable (Data?, Error?) -> Void) -> Progress?
        {
            let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
            completionHandler(UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                context.beginPage()
                ("Trip Itinerary" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 32)])
            }, nil)
            return nil
        }
    }

    static func seed(in context: NSManagedObjectContext)
    {

        let code = """
        func greet(_ name: String) -> String {
            let greeting = "Hello, \\(name)!"
            return greeting
        }
        """

        let json = #"{"name":"Clipboard","version":2,"tags":["history","ios"]}"#

        let richText = NSAttributedString(string: "Meeting moved to Thursday at 3 PM. Bring the Q4 numbers.", attributes: [.font: UIFont.boldSystemFont(ofSize: 17)])

        let samples: [Sample] = [
            Sample(object: "The quick brown fox jumps over the lazy dog." as NSString, minutesAgo: 1),
            Sample(object: NSURL(string: "https://developer.apple.com/design/human-interface-guidelines/")!, minutesAgo: 4, isFavorite: true),
            Sample(object: "#F5A542" as NSString, minutesAgo: 6),
            Sample(object: self.makeImage(), minutesAgo: 9),
            Sample(object: self.makeScreenshot(), minutesAgo: 10),
            Sample(object: Document(), minutesAgo: 11),
            self.file("public.vcard", "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Appleseed;Johnny;;;\r\nFN:Johnny Appleseed\r\nTEL:802-555-0142\r\nEND:VCARD", minutesAgo: 11.5),
            self.file("com.example.diagram", "A drawing only its own app can read", minutesAgo: 12),
            Sample(objects: [NSURL(string: "https://www.apple.com/iphone/")!, NSURL(string: "https://www.apple.com/ipad/")!], minutesAgo: 12.5),
            Sample(objects: [self.makeImage(), self.makeImage([.systemTeal, .systemIndigo]), self.makeImage([.systemGreen, .systemYellow])], minutesAgo: 13),
            Sample(object: code as NSString, minutesAgo: 16, isPinned: true, listName: "Snippets"),
            Sample(object: "Order #48213 ships Tuesday" as NSString, minutesAgo: 34, isPinned: true),
            Sample(object: richText, minutesAgo: 52, isFavorite: true, listName: "Work"),
            Sample(object: json as NSString, minutesAgo: 75, listName: "Snippets"),
            Sample(object: "oliver@example.com" as NSString, minutesAgo: 140),
            Sample(object: NSURL(string: "https://github.com/rileytestut/Clip")!, minutesAgo: 300),
            Sample(object: "128 Church Street\nBurlington, VT 05401" as NSString, minutesAgo: 600, isFavorite: true),
            Sample(object: "Here's to the crazy ones. The misfits. The rebels. The troublemakers. The round pegs in the square holes. The ones who see things differently." as NSString, minutesAgo: 1_500),
            Sample(object: "UA 1482 BTV to ORD, departs 6:15 AM Friday, seat 14C, confirmation K7QX2P" as NSString, minutesAgo: 1_600),
            Sample(object: "2 cups flour, 1 tsp baking soda, 1 cup maple syrup, 2 eggs. Bake at 350 for 25 minutes." as NSString, minutesAgo: 1_800),
            Sample(object: "Invoice 1043: $1,250.00 due January 15" as NSString, minutesAgo: 2_000),
            Sample(object: "Hi Sam, thanks for sending this over. I'll read it tonight and get back to you tomorrow." as NSString, minutesAgo: 2_200),
            Sample(object: "Idea: let the widget show the last three clippings" as NSString, minutesAgo: 2_400),
            Sample(object: "802-555-0142" as NSString, minutesAgo: 2_600),
            Sample(object: "Old draft text" as NSString, minutesAgo: 3_000, isTrashed: true)
        ]

        var lists = [String: ClippingList]()
        let group = DispatchGroup()

        for sample in samples
        {
            group.enter()

            let fileProviders = sample.file.map { [NSItemProvider(item: Data($0.contents.utf8) as NSData, typeIdentifier: $0.typeIdentifier)] } ?? []
            let providers = fileProviders + sample.objects.map { (object) in
                let provider = NSItemProvider(object: object)
                if object is Document { provider.suggestedName = "Trip Itinerary" }
                return provider
            }
            PasteboardItemRepresentation.representations(for: providers, in: context) { representations in
                defer { group.leave() }
                guard let item = PasteboardItem(representations: representations, context: context) else { return }

                item.setValue(Date().addingTimeInterval(-sample.minutesAgo * 60), forKey: #keyPath(PasteboardItem.date))
                item.isFavorite = sample.isFavorite
                item.isPinned = sample.isPinned
                item.trashedDate = sample.isTrashed ? Date() : nil

                if let listName = sample.listName
                {
                    let list = lists[listName] ?? ClippingList(name: listName, context: context)
                    lists[listName] = list
                    item.mutableSetValue(forKey: "lists").add(list)
                }
            }
        }

        group.notify(queue: .global()) {
            context.perform {
                do
                {
                    try context.save()
                    DatabaseManager.shared.classifyClippings()
                }
                catch
                {
                    print("Failed to save demo clippings.", error)
                }
            }
        }
    }

    /// An image with words to read.
    static func makeScreenshot() -> UIImage
    {
        let size = CGSize(width: 400, height: 260)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ("Gate Change\nFlight 1482 now boards at gate B7\nQuestions? 802-555-0142" as NSString)
                .draw(in: CGRect(x: 24, y: 48, width: 352, height: 200), withAttributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black])
        }
    }

    static func makeImage(_ gradientColors: [UIColor] = [.systemOrange, .systemPink]) -> UIImage
    {
        let size = CGSize(width: 600, height: 400)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = gradientColors.map(\.cgColor) as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])

            UIColor.white.withAlphaComponent(0.85).setFill()
            UIBezierPath(ovalIn: CGRect(x: 380, y: 60, width: 120, height: 120)).fill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 260, width: 480, height: 80), cornerRadius: 40).fill()
        }
    }
}


/// TEMPORARY PROBE
final class DropProbe: NSObject, UIDropInteractionDelegate
{
    static let shared = DropProbe()
    var window: UIWindow?
    let label = UILabel()

    static func showIfRequested()
    {
        guard UserDefaults.standard.string(forKey: "ClipboardDropProbe") != nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        let bounds = scene.coordinateSpace.bounds
        let isAtTop = UserDefaults.standard.string(forKey: "ClipboardDropProbe") == "top"
        window.frame = isAtTop ? CGRect(x: bounds.midX - 90, y: 64, width: 180, height: 50) : CGRect(x: 16, y: bounds.maxY - 130, width: 150, height: 50)
        window.windowLevel = .statusBar + 1
        window.rootViewController = UIViewController()
        let label = shared.label
        label.frame = window.bounds; label.numberOfLines = 0; label.font = .systemFont(ofSize: 8); label.backgroundColor = .systemYellow
        label.text = "waiting"; label.accessibilityIdentifier = "drop-probe"; label.isUserInteractionEnabled = true
        label.addInteraction(UIDropInteraction(delegate: shared))
        window.rootViewController!.view.addSubview(label)
        window.isHidden = false
        shared.window = window
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool { true }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal { UIDropProposal(operation: .copy) }
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession)
    {
        self.label.text = "\(session.items.count): " + session.items.map { $0.itemProvider.registeredTypeIdentifiers.map { String($0.split(separator: ".").last!) }.joined(separator: "+") }.joined(separator: " | ")
    }
}

#endif
