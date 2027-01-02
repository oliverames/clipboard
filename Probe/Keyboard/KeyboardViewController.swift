import UIKit

final class KeyboardViewController: UIInputViewController, UIDragInteractionDelegate {
    let key = UILabel(); var log = [String]()
    override func viewDidLoad() {
        super.viewDidLoad()
        key.numberOfLines = 0; key.textAlignment = .center; key.backgroundColor = .systemOrange; key.isUserInteractionEnabled = true
        key.accessibilityIdentifier = "probe-key"; key.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(key)
        NSLayoutConstraint.activate([key.leadingAnchor.constraint(equalTo: view.leadingAnchor), key.trailingAnchor.constraint(equalTo: view.trailingAnchor), key.topAnchor.constraint(equalTo: view.topAnchor), key.bottomAnchor.constraint(equalTo: view.bottomAnchor), key.heightAnchor.constraint(equalToConstant: 200)])
        let d = UIDragInteraction(delegate: self); d.isEnabled = true; key.addInteraction(d)
        say("ready")
    }
    func say(_ s: String) { log.append(s); key.text = "PROBEKEY access=\(hasFullAccess) default=\(UIDragInteraction.isEnabledByDefault) " + log.joined(separator: ","); NSLog("PROBEKEY %@", key.text!) }
    func dragInteraction(_ i: UIDragInteraction, itemsForBeginning s: UIDragSession) -> [UIDragItem] { say("items"); return [UIDragItem(itemProvider: NSItemProvider(object: "from keyboard" as NSString))] }
    func dragInteraction(_ i: UIDragInteraction, sessionWillBegin s: UIDragSession) { say("willBegin") }
    func dragInteraction(_ i: UIDragInteraction, session s: UIDragSession, didEndWith op: UIDropOperation) { say("ended\(op.rawValue)") }
    func dragInteraction(_ i: UIDragInteraction, sessionDidTransferItems s: UIDragSession) { say("transferred") }
}
