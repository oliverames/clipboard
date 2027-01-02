import XCTest

final class ProbeTests: XCTestCase {
    var app = XCUIApplication(bundleIdentifier: "com.oliverames.clipboard")
    override func setUp() { continueAfterFailure = true }

    var top = false
    func log(_ s: String) { print("PROBE| \(name) | \(s)") }
    func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    func launch(_ screen: String, _ extra: [String] = []) {
        app.terminate()
        app.launchArguments = ["-ClipboardDemoData", "YES", "-ClipboardSkipOnboarding", "YES", "-ClipboardDemoScreen", screen, "-ClipboardDropProbe", top ? "top" : "bottom"] + extra
        app.launch(); sleep(7); shot(screen)
    }
    var drop: XCUIElement { app.staticTexts["drop-probe"].firstMatch }
    func at(_ e: XCUIElement, _ x: Double, _ y: Double) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    func dragOut(_ what: String, _ from: XCUICoordinate, hold: Double = 1.0) {
        from.press(forDuration: hold, thenDragTo: at(drop, 0.5, 0.5), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(2); log("\(what) -> \(drop.exists ? drop.label : "no probe")"); shot("after " + what)
    }
    /// The one furthest right: on iPad the list shows the same words beside the detail screen.
    func last(_ q: XCUIElementQuery) -> XCUIElement { let all = q.allElementsBoundByIndex; return all.max { $0.frame.minX < $1.frame.minX } ?? q.firstMatch }
    func text(_ prefix: String) -> XCUIElement { last(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))) }
    func row(_ prefix: String) -> XCUIElement { app.collectionViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch }
    func menu(_ what: String) { sleep(1); log("\(what) menu: \(app.menuItems.allElementsBoundByIndex.map(\.label)) buttons: \(app.buttons.allElementsBoundByIndex.prefix(30).map(\.label))"); shot(what) }

    func testImage() { launch("detail-image"); let e = last(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'"))); log("image exists \(e.exists) \(e.frame)"); dragOut("image", at(e, 0.3, 0.3)) }
    func testScreenshotBlank() { launch("detail-screenshot"); sleep(3); let e = last(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'"))); log("\(e.exists) \(e.frame)"); dragOut("screenshot blank", at(e, 0.9, 0.92)) }
    func testScreenshotWords() { launch("detail-screenshot"); sleep(3); let e = last(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'"))); at(e, 0.15, 0.25).press(forDuration: 1.2); menu("hold words"); dragOut("screenshot words", at(e, 0.15, 0.36)) }
    func testHeader() { launch("detail-text"); let e = text("Text"); dragOut("header", at(e, 0.3, 0.5)) }
    func testLink() { launch("detail-link"); let u = text("https://"); log("url \(u.frame)"); dragOut("link url text", at(u, 0.2, 0.5)) }
    func testLinkCard() { launch("detail-link"); let u = text("https://"); dragOut("link card edge", at(u, 0, 0).withOffset(CGVector(dx: -8, dy: 4))) }
    func testLinkButton() { launch("detail-link"); let b = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open in Browser'")).firstMatch; log("button \(b.elementType.rawValue) \(b.frame)"); dragOut("link button", at(b, 0.5, 0.5)) }
    func testColor() {
        launch("detail-color"); let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hex'")); let r = rows.firstMatch; log("row \(r.label) \(r.frame)")
        dragOut("swatch", at(r, 0.5, 0).withOffset(CGVector(dx: 0, dy: -80)))
    }
    func testColorRow() { launch("detail-color"); let r = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hex'")).firstMatch; r.tap(); sleep(1); shot("color row tapped"); dragOut("color row", at(r, 0.5, 0.5)) }
    func testDocument() { launch("detail-document"); let r = last(app.buttons.matching(identifier: "Trip Itinerary.pdf")); log("doc \(r.exists) \(r.frame)"); dragOut("document", at(r, 0.5, 0.3)) ; r.tap(); sleep(3); shot("document tapped"); log("quick look: \(app.buttons["Done"].exists || app.navigationBars.count > 0) \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))") }
    func testImages() { launch("detail-images"); let r = last(app.buttons.matching(identifier: "Image")); log("images \(app.buttons.matching(identifier: "Image").count) \(r.frame)"); dragOut("images", at(r, 0.5, 0.5)) }
    func selectable(_ screen: String, _ prefix: String, _ tag: String) {
        launch(screen); var e = text(prefix); log("\(tag) text \(e.frame)")
        at(e, 0.15, 0.12).press(forDuration: 1.2); menu("\(tag) hold")
        launch(screen); e = text(prefix); dragOut("\(tag) hold-drag", at(e, 0.15, 0.12))
        launch(screen); e = text(prefix); dragOut("\(tag) card edge", at(e, 0, 0).withOffset(CGVector(dx: -8, dy: 6)))
    }
    func testCode() { selectable("detail-code", "func", "code") }
    func testText() { selectable("detail-text", "Here's", "text") }
    func testLinkText() { selectable("detail-link", "https://", "link") }
    func testCodeScrolls() { launch("detail-code"); let e = text("func"), x = e.frame.minX; at(e, 0.6, 0.5).press(forDuration: 0.05, thenDragTo: at(e, 0.1, 0.5)); sleep(1); log("code scrolled \(x) to \(text("func").frame.minX)") }

    /// The stack's rows, not those of the history behind it.
    var rows: [XCUIElement] { app.collectionViews.cells.containing(NSPredicate(format: "label BEGINSWITH 'Reorder'")).allElementsBoundByIndex }
    var order: [String] { rows.map { $0.staticTexts.firstMatch.label + "|" + String($0.descendants(matching: .any).allElementsBoundByIndex.map(\.label).joined(separator: " ").prefix(60)).replacingOccurrences(of: "\n", with: " ") } }
    func testStackOut() { launch("stack-items"); let n = rows.count; log("rows \(order)"); for i in 0 ..< n { dragOut("stack row \(i)", at(rows[i], 0.4, 0.5)) }; log("after \(order)") }
    func testStackReorderHandle() { launch("stack-items"); let r = rows; log("before \(order)")
        at(r[0], 0.93, 0.5).press(forDuration: 0.5, thenDragTo: at(r[2], 0.93, 0.8), withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2); log("handle \(order)"); shot("handle") }
    func testStackReorderRow() { launch("stack-items"); let r = rows; log("before \(order)")
        at(r[0], 0.4, 0.5).press(forDuration: 1, thenDragTo: at(r[2], 0.4, 0.8), withVelocity: .slow, thenHoldForDuration: 1); sleep(2); log("row down \(order)"); shot("row down")
        let u = rows; at(u[3], 0.4, 0.5).press(forDuration: 1, thenDragTo: at(u[0], 0.4, 0.2), withVelocity: .slow, thenHoldForDuration: 1); sleep(2); log("row up \(order)"); shot("row up") }
    func testStackDelete() { launch("stack-items"); log("before \(order)"); at(rows[0], 0.06, 0.5).tap(); sleep(1); shot("delete circle")
        log("delete button \(app.buttons["Delete"].exists)"); if app.buttons["Delete"].exists { app.buttons["Delete"].firstMatch.tap() }; sleep(1); log("deleted \(order)"); shot("deleted")
        rows[0].swipeLeft(); sleep(1); shot("swiped"); if app.buttons["Delete"].exists { app.buttons["Delete"].firstMatch.tap() }; sleep(1); log("swipe deleted \(order)") }

    func testHistory() { for hold in [0.6, 1.0] { launch("none"); dragOut("history row \(hold)", at(app.collectionViews.cells.containing(NSPredicate(format: "label BEGINSWITH 'Order'")).firstMatch, 0.4, 0.5), hold: hold) } }
    func testTrash() { launch("trash"); dragOut("trash row", at(row("Old draft"), 0.5, 0.5)) }
    func testExpired() { launch("expired"); dragOut("expired row", at(row("Hi Sam"), 0.4, 0.5)); app.terminate(); launch("expired"); row("802").tap(); sleep(2); shot("expired detail"); dragOut("expired detail", at(text("Phone").exists ? text("Phone") : text("Text"), 0.3, 0.5)) }
    func testKeyboardScreen() { launch("keyboard"); let b = app.buttons.matching(NSPredicate(format: "label CONTAINS 'quick brown'")).element(boundBy: 0); log("key \(b.frame)"); at(b, 0.4, 0.5).press(forDuration: 1.2); menu("key hold") }

    func testSidebarDrop() {
        XCUIDevice.shared.orientation = .landscapeLeft; launch("detail-code"); defer { XCUIDevice.shared.orientation = .portrait }
        let work = app.staticTexts["Work"].firstMatch; guard work.exists else { return log("no sidebar") }
        let e = text("func"); at(e, 0, 0).withOffset(CGVector(dx: -8, dy: 6)).press(forDuration: 1, thenDragTo: at(work, 0.5, 0.5), withVelocity: .slow, thenHoldForDuration: 1); sleep(2); shot("sidebar drop"); log("lists \(app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("Work") })")
    }
}

final class KeyboardTests: XCTestCase {
    func testKeyboardDrag() {
        let app = XCUIApplication(bundleIdentifier: "com.oliverames.dragprobe"); app.launch(); sleep(3)
        func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
        func log(_ s: String) { print("PROBE| \(name) | \(s)") }
        let target = app.descendants(matching: .any)["host-drop"].firstMatch, text = app.textViews["host-text"]
        app.descendants(matching: .any)["host-source"].firstMatch.press(forDuration: 1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2)
        log("control host->host: \(target.label)")
        text.tap(); sleep(2); shot("keyboard")
        let key = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'PROBEKEY'")).firstMatch
        for _ in 0 ..< 4 where !key.exists { let g = app.buttons["Next keyboard"].firstMatch; if g.exists { g.tap() }; sleep(2) }
        log("key exists \(key.exists) \(key.exists ? key.label : app.debugDescription)"); shot("probe keyboard")
        guard key.exists else { return }
        let from = key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        from.press(forDuration: 1.2, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2)
        log("keyboard->host view: \(target.label) | \(key.exists ? key.label : "gone")"); shot("after drag to view")
        from.press(forDuration: 1.2, thenDragTo: text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2)
        log("keyboard->text view: \(String(describing: text.value)) | \(key.exists ? key.label : "gone")"); shot("after drag to text")
    }
}
