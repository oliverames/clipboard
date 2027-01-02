import XCTest

final class ProbeTests: XCTestCase {
    var app = XCUIApplication(bundleIdentifier: "com.oliverames.clipboard")
    override func setUp() { continueAfterFailure = true }

    func log(_ s: String) { print("PROBE| \(name) | \(s)") }
    func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    func launch(_ screen: String, _ extra: [String] = []) {
        app.terminate()
        app.launchArguments = ["-ClipboardDemoData", "YES", "-ClipboardSkipOnboarding", "YES", "-ClipboardDemoScreen", screen, "-ClipboardDropProbe", "YES"] + extra
        app.launch(); sleep(5); shot(screen)
    }
    var drop: XCUIElement { app.staticTexts["drop-probe"].firstMatch }
    func at(_ e: XCUIElement, _ x: Double, _ y: Double) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    func dragOut(_ what: String, _ from: XCUICoordinate, hold: Double = 1.0) {
        from.press(forDuration: hold, thenDragTo: at(drop, 0.5, 0.5), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(2); log("\(what) -> \(drop.exists ? drop.label : "no probe")"); shot("after " + what)
    }
    func text(_ prefix: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch }
    func menu(_ what: String) { sleep(1); log("\(what) menu: \(app.menuItems.allElementsBoundByIndex.map(\.label)) buttons: \(app.buttons.allElementsBoundByIndex.prefix(30).map(\.label))"); shot(what) }

    func testImage() { launch("detail-image"); let e = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'")).firstMatch; log("image exists \(e.exists) \(e.frame)"); dragOut("image", at(e, 0.3, 0.3)) }
    func testScreenshotBlank() { launch("detail-screenshot"); sleep(3); let e = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'")).firstMatch; log("\(e.exists) \(e.frame)"); dragOut("screenshot blank", at(e, 0.9, 0.92)) }
    func testScreenshotWords() { launch("detail-screenshot"); sleep(3); let e = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Image'")).firstMatch; at(e, 0.15, 0.25).press(forDuration: 1.2); menu("hold words"); dragOut("screenshot words", at(e, 0.15, 0.36)) }
    func testHeader() { launch("detail-text"); let e = text("Text"); dragOut("header", at(e, 0.3, 0.5)) }
    func testLink() { launch("detail-link"); let u = text("https://"); log("url \(u.frame)"); dragOut("link url text", at(u, 0.2, 0.5)) }
    func testLinkCard() { launch("detail-link"); let u = text("https://"); dragOut("link card edge", at(u, 0, 0).withOffset(CGVector(dx: -8, dy: 4))) }
    func testLinkButton() { launch("detail-link"); let b = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open in Browser'")).firstMatch; log("button \(b.elementType.rawValue) \(b.frame)"); dragOut("link button", at(b, 0.5, 0.5)) }
    func testColor() {
        launch("detail-color"); let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hex'")); let r = rows.firstMatch; log("row \(r.label) \(r.frame)")
        dragOut("swatch", at(r, 0.5, 0).withOffset(CGVector(dx: 0, dy: -80)))
    }
    func testColorRow() { launch("detail-color"); let r = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hex'")).firstMatch; r.tap(); sleep(1); shot("color row tapped"); dragOut("color row", at(r, 0.5, 0.5)) }
    func testDocument() { launch("detail-document"); let r = app.buttons["Trip Itinerary"].firstMatch; log("doc \(r.exists) \(r.frame)"); dragOut("document", at(r, 0.5, 0.3)) ; r.tap(); sleep(3); shot("document tapped"); log("quick look: \(app.buttons["Done"].exists || app.navigationBars.count > 0) \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))") }
    func testImages() { launch("detail-images"); let r = app.buttons["Image"].firstMatch; log("images \(app.buttons.matching(identifier: "Image").count) \(r.frame)"); dragOut("images", at(r, 0.5, 0.5)) }
    func selectable(_ screen: String, _ prefix: String, _ extra: [String], _ tag: String) {
        launch(screen, extra); var e = text(prefix); log("\(tag) text \(e.frame)")
        at(e, 0.15, 0.12).press(forDuration: 1.2); menu("\(tag) hold")
        launch(screen, extra); e = text(prefix); at(e, 0.15, 0.12).doubleTap(); menu("\(tag) double tap")
        dragOut("\(tag) hold-drag after double tap", at(e, 0.15, 0.12))
        launch(screen, extra); e = text(prefix); dragOut("\(tag) hold-drag", at(e, 0.15, 0.12))
        launch(screen, extra); e = text(prefix); dragOut("\(tag) short hold-drag", at(e, 0.15, 0.12), hold: 0.6)
        launch(screen, extra); e = text(prefix); dragOut("\(tag) card edge", at(e, 0, 0).withOffset(CGVector(dx: -8, dy: 6)))
    }
    func testCode() { selectable("detail-code", "func", [], "code") }
    func testCodeTextDrags() { selectable("detail-code", "func", ["-ClipboardProbeTextDrags", "YES"], "code+drag") }
    func testText() { selectable("detail-text", "Here's", [], "text") }

    var cells: [String] { app.collectionViews.cells.allElementsBoundByIndex.map { $0.label + "/" + $0.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ") } }
    func testStackOut() { launch("stack-items"); log("cells \(cells)"); let c = app.collectionViews.cells.element(boundBy: 0); dragOut("stack row", at(c, 0.5, 0.5)); log("after \(cells)") }
    func testStackOutMany() {
        launch("stack-items"); for i in 0 ..< 5 { let c = app.collectionViews.cells.element(boundBy: i); guard c.exists else { break }; dragOut("stack row \(i) \(c.label)", at(c, 0.5, 0.5)) }
    }
    func testStackReorderHandle() { launch("stack-items"); log("before \(cells)"); log("buttons \(app.collectionViews.buttons.allElementsBoundByIndex.map(\.label)) images \(app.collectionViews.images.allElementsBoundByIndex.map(\.label))")
        let c = app.collectionViews.cells
        at(c.element(boundBy: 0), 0.94, 0.5).press(forDuration: 0.5, thenDragTo: at(c.element(boundBy: 2), 0.94, 0.8), withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2); log("handle \(cells)"); shot("handle") }
    func testStackReorderRow() { launch("stack-items"); let c = app.collectionViews.cells; log("before \(cells)")
        at(c.element(boundBy: 0), 0.5, 0.5).press(forDuration: 1, thenDragTo: at(c.element(boundBy: 2), 0.5, 0.8), withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2); log("row \(cells)"); shot("row") }
    func testStackDelete() { launch("stack-items"); let c = app.collectionViews.cells.element(boundBy: 0); at(c, 0.06, 0.5).tap(); sleep(1); shot("delete circle"); app.buttons["Delete"].firstMatch.tap(); sleep(1); log("deleted \(cells)"); shot("deleted")
        app.collectionViews.cells.element(boundBy: 0).swipeLeft(); sleep(1); shot("swiped") }

    func testHistory() { launch("none"); let c = app.collectionViews.cells.element(boundBy: 2); log("cells \(cells.prefix(6))"); at(c, 0.4, 0.5).press(forDuration: 1.2); menu("history hold"); launch("none"); dragOut("history row", at(app.collectionViews.cells.element(boundBy: 2), 0.4, 0.5)) }
    func testTrash() { launch("trash"); dragOut("trash row", at(text("Old draft"), 0.5, 0.5)) }
    func testExpired() { launch("expired"); log("\(cells.prefix(4))"); dragOut("expired row", at(app.collectionViews.cells.element(boundBy: 1), 0.4, 0.5)); text("802").tap(); sleep(2); shot("expired detail"); dragOut("expired detail", at(text("Phone").exists ? text("Phone") : text("Text"), 0.3, 0.5)) }
    func testKeyboardScreen() { launch("keyboard"); let b = app.buttons.matching(NSPredicate(format: "label CONTAINS 'quick brown'")).element(boundBy: 0); log("key \(b.frame)"); at(b, 0.4, 0.5).press(forDuration: 1.2); menu("key hold") }

    func testSidebarDrop() {
        XCUIDevice.shared.orientation = .landscapeLeft; launch("detail-code"); log("all cells \(cells.prefix(20))")
        let work = app.staticTexts["Work"].firstMatch; guard work.exists else { return log("no sidebar") }
        let e = text("func"); at(e, 0, 0).withOffset(CGVector(dx: -8, dy: 6)).press(forDuration: 1, thenDragTo: at(work, 0.5, 0.5), withVelocity: .slow, thenHoldForDuration: 1); sleep(2); log("after \(cells.prefix(20))"); shot("sidebar drop"); log("lists \(app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("Work") })")
    }
}

final class KeyboardTests: XCTestCase {
    func testKeyboardDrag() {
        let app = XCUIApplication(bundleIdentifier: "com.oliverames.dragprobe"); app.launch(); sleep(3)
        func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
        func log(_ s: String) { print("PROBE| \(name) | \(s)") }
        let target = app.staticTexts["host-drop"], text = app.textViews["host-text"]
        app.staticTexts["host-source"].press(forDuration: 1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5); sleep(2)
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
