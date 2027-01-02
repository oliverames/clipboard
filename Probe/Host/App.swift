import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role); c.delegateClass = SceneDelegate.self; return c
    }
}
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        let w = UIWindow(windowScene: scene as! UIWindowScene); w.rootViewController = Host(); w.makeKeyAndVisible(); window = w
    }
}
final class Host: UIViewController, UIDropInteractionDelegate, UIDragInteractionDelegate {
    let target = UILabel(), source = UILabel(), text = UITextView()
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .white
        for (i, l) in [target, source].enumerated() {
            l.frame = CGRect(x: 20, y: 80 + CGFloat(i) * 90, width: 320, height: 80); l.numberOfLines = 0; l.isUserInteractionEnabled = true; l.backgroundColor = i == 0 ? .systemYellow : .systemGreen; view.addSubview(l)
        }
        target.text = "waiting"; target.accessibilityIdentifier = "host-drop"; target.addInteraction(UIDropInteraction(delegate: self))
        source.text = "host source"; source.accessibilityIdentifier = "host-source"
        let d = UIDragInteraction(delegate: self); d.isEnabled = true; source.addInteraction(d)
        text.frame = CGRect(x: 20, y: 260, width: 320, height: 60); text.backgroundColor = .systemGray5; text.accessibilityIdentifier = "host-text"; view.addSubview(text)
        let b = UIButton(type: .system, primaryAction: UIAction(title: "Open Settings") { _ in UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) })
        b.accessibilityIdentifier = "open-settings"; b.frame = CGRect(x: 20, y: 330, width: 200, height: 44); view.addSubview(b)
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); text.becomeFirstResponder() }
    func dragInteraction(_ i: UIDragInteraction, itemsForBeginning s: UIDragSession) -> [UIDragItem] { [UIDragItem(itemProvider: NSItemProvider(object: "from host" as NSString))] }
    func dropInteraction(_ i: UIDropInteraction, canHandle s: UIDropSession) -> Bool { true }
    func dropInteraction(_ i: UIDropInteraction, sessionDidEnter s: UIDropSession) { target.text = "entered" }
    func dropInteraction(_ i: UIDropInteraction, sessionDidUpdate s: UIDropSession) -> UIDropProposal { UIDropProposal(operation: .copy) }
    func dropInteraction(_ i: UIDropInteraction, performDrop s: UIDropSession) { _ = s.loadObjects(ofClass: NSString.self) { self.target.text = "dropped: \($0)" } }
}
