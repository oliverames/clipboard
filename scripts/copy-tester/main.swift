// A small simulator app that makes one kind of copy, to see what the shortcut does with it. See copy-tester.sh.
import UIKit
import UniformTypeIdentifiers

// Puts one kind of copy on the clipboard at launch: -kind <name>, and -url <address> for a link
func data(_ s: String) -> Data { Data(s.utf8) }
let stamp = String(Int(Date().timeIntervalSince1970))
let vcard = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Test;Copy;;;\r\nFN:Copy Test \(stamp)\r\nTEL:5550100\r\nEND:VCARD\r\n"
let ics = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//t//t//EN\r\nBEGIN:VEVENT\r\nUID:\(stamp)\r\nDTSTAMP:20261228T150000Z\r\nDTSTART:20261228T150000Z\r\nSUMMARY:Test \(stamp)\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"

func lazy(_ type: UTType, after delay: Double?, _ d: Data) {
    let p = NSItemProvider()
    p.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
        NSLog("COPYTESTER asked for \(type.identifier)")
        if let delay { DispatchQueue.global().asyncAfter(deadline: .now() + delay) { done(d, nil) } }
        return Progress(totalUnitCount: 1)
    }
    UIPasteboard.general.setItemProviders([p], localOnly: false, expirationDate: nil)
}
/// Something to look at, different each time.
func page(_ context: CGContext) {
    context.setFillColor(UIColor.systemYellow.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
    (stamp as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 32)])
}
func makeCopy(_ kind: String) {
    let pb = UIPasteboard.general
    let html = data("<p>Web <b>bold</b> \(stamp)</p>")
    let rtf = try! NSAttributedString(string: "Rich \(stamp)", attributes: [.font: UIFont.boldSystemFont(ofSize: 20)]).data(from: NSRange(location: 0, length: 5), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    switch kind {
    case "text": pb.string = "Plain \(stamp)"
    case "link": pb.url = URL(string: (UserDefaults.standard.string(forKey: "url") ?? "https://example.com/") + "?\(stamp)")
    case "image": pb.setItems([[UTType.png.identifier: UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).pngData { page($0.cgContext) }]])
    case "pdf": pb.setItems([[UTType.pdf.identifier: UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 200)).pdfData { $0.beginPage(); page($0.cgContext) }]])
    case "rtf": pb.setItems([[UTType.rtf.identifier: rtf, UTType.utf8PlainText.identifier: "Rich \(stamp)"]])
    case "htmlonly": pb.setItems([[UTType.html.identifier: html]])
    case "htmltext": pb.setItems([[UTType.html.identifier: html, UTType.utf8PlainText.identifier: "Web bold \(stamp)"]])
    case "vcard": pb.setItems([[UTType.vCard.identifier: data(vcard)]])
    case "ics": pb.setItems([[UTType.calendarEvent.identifier: data(ics)]])
    case "custom": pb.setItems([["com.example.unknown-format": data("custom \(stamp)")]])
    case "empty": pb.items = []
    case "emptytext": pb.string = ""
    case "lazytext5": lazy(.utf8PlainText, after: 5, data("Late \(stamp)"))
    case "lazytext20": lazy(.utf8PlainText, after: 20, data("Later \(stamp)"))
    case "lazynever": lazy(.utf8PlainText, after: nil, Data())
    case "lazyimagenever": lazy(.png, after: nil, Data())
    default: NSLog("COPYTESTER unknown kind \(kind)")
    }
    NSLog("COPYTESTER copied \(kind) \(stamp)")
}
class App: UIResponder, UIApplicationDelegate {}
/// Apps built with the iOS 27 SDK stop at launch without a scene.
@objc(Scene) class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        window = UIWindow(windowScene: scene as! UIWindowScene)
        let c = UIViewController(); let l = UILabel(frame: CGRect(x: 40, y: 200, width: 320, height: 60))
        let kind = UserDefaults.standard.string(forKey: "kind") ?? "text"
        l.text = "Copied: \(kind)"; l.font = .systemFont(ofSize: 28); c.view.backgroundColor = .white; c.view.addSubview(l)
        window?.rootViewController = c; window?.makeKeyAndVisible()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { makeCopy(kind) }
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(App.self))
