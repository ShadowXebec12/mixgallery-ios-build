import XCTest

/// #100: Generate page Refs tab (ref tiles stay in their own cell, hold = send to PC);
/// #104: the x on a filter chip in an Unlabeled album clears it for good.
final class Issue100UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    private func launch(_ sets: [String] = []) {
        app = XCUIApplication()
        var args = ["-uiTestReset", "-uiTestNoSync"]
        for s in ["server=" + server, "sendToPC=false", "viewerAutoHideSecs=0"] + sets {
            args += ["-uiTestSet", s]
        }
        app.launchArguments = args
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "100 " + name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func need(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if e.waitForExistence(timeout: timeout) { return true }
        shot("MISSING " + what)
        XCTFail("missing: " + what, file: file, line: line)
        return false
    }

    private func mock(_ path: String) -> [String: Any] {
        guard let d = try? Data(contentsOf: URL(string: server + path)!),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return j
    }

    private func posts(_ path: String) -> [[String: Any]] {
        guard let d = try? Data(contentsOf: URL(string: server + "/_log")!),
              let j = try? JSONSerialization.jsonObject(with: d) else { return [] }
        let list = (j as? [[String: Any]]) ?? ((j as? [String: Any])?["log"] as? [[String: Any]]) ?? []
        return list.filter { ($0["path"] as? String) == path }
    }

    private var grid: XCUIElement { app.collectionViews["grid"] }

    /// Refs tab: tiles never overlap; holding one sends it to the PC (/copyimage, with keys c for Alt+C).
    func test100a_RefsTab() {
        launch()
        need(app.buttons["tab-Search"], "Search tab")
        app.buttons["tab-Search"].tap()
        let field = el("search-field")
        need(field, "search field")
        field.tap()
        field.typeText("yae")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "yae miko")).firstMatch
        need(row, "character suggestion")
        row.tap()
        need(grid.cells.firstMatch, "results")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-gen"), "gen in the selection bar")
        el("pill-gen").press(forDuration: 1.2)
        let opts = app.buttons["Generate with options..."]
        need(opts, "Generate with options")
        opts.tap()
        need(el("gen-tabs"), "Generate tabs")
        // the Basic form is long: its char ref row is near the end
        var n = 0
        while !el("gen-open-refs").exists && n < 8 { app.swipeUp(); n += 1 }
        need(el("gen-open-refs"), "Basic: char ref row with Pick", timeout: 3)
        el("gen-open-refs").tap()          // Pick... opens the Refs tab
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "genref-"))
        need(tiles.firstMatch, "Pick opened the Refs tab")
        el("gen-tabs").buttons["Basic"].tap()
        el("gen-tabs").buttons["Refs"].tap()
        need(tiles.firstMatch, "ref tiles on the Refs tab")
        sleep(2)        // thumbs in
        shot("a refs tab")
        // no two tiles overlap (a wide thumb used to spread over its neighbours)
        let frames = (0..<min(tiles.count, 8)).map { tiles.element(boundBy: $0).frame }
        for i in 0..<frames.count {
            for j in (i + 1)..<frames.count {
                let o = frames[i].intersection(frames[j])
                XCTAssertTrue(o.isNull || o.width < 1 || o.height < 1, "ref tiles \(i) and \(j) overlap: \(frames[i]) \(frames[j])")
            }
        }
        // hold = send to the PC
        tiles.element(boundBy: 0).press(forDuration: 1.2)
        let plus = app.buttons["Copy to PC + paste + Alt+C"]
        need(plus, "hold menu: copy + paste + Alt+C")
        plus.tap()
        need(el("genref-status"), "status line")
        sleep(1)
        let sent = posts("/copyimage")
        XCTAssertEqual(sent.count, 1, "one /copyimage: \(sent)")
        let body = sent.first?["json"] as? [String: Any] ?? [:]
        XCTAssertEqual(body["keys"] as? String, "c", "Alt+C asked: \(body)")
        XCTAssertTrue((body["path"] as? String ?? "").hasPrefix("/mock/ref/"), "the ref's path: \(body)")
        shot("a sent")
    }

    /// Unlabeled album: include a label in Filters, x its chip, then change the pose: the label stays gone.
    func test104_ChipXStaysCleared() {
        launch()
        need(app.buttons["tab-Unlabeled"], "Unlabeled tab")
        app.buttons["tab-Unlabeled"].tap()
        let album = app.staticTexts["Best riz"]
        need(album, "Best riz album card")
        album.tap()
        need(el("toolbar-filters"), "Filters button")
        el("toolbar-filters").tap()
        need(el("tag-oral"), "oral in the filter sheet")
        el("tag-oral").tap()
        el("filter-apply").tap()
        sleep(2)
        let q1 = mock("/_lastxalbum")
        XCTAssertTrue((q1["label"] as? [String] ?? []).contains("oral"), "oral included: \(q1)")
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "+ oral")).firstMatch
        need(chip, "+ oral chip")
        shot("b chip")
        chip.tap()
        sleep(2)
        XCTAssertFalse((mock("/_lastxalbum")["label"] as? [String] ?? []).contains("oral"), "x cleared it")
        // a pose pick rebuilds the view: the label must not come back
        need(el("xa-pose"), "Pose button")
        el("xa-pose").tap()
        let search = app.searchFields.firstMatch
        need(search, "search box in pose sheet")
        search.tap()
        search.typeText("prone")
        // the album's closed pose drawer also holds a "prone bone" row (off screen): tap the sheet's one
        let hits = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'prone bone'"))
        need(hits.firstMatch, "prone bone")
        sleep(1)
        let prone = (0..<hits.count).map { hits.element(boundBy: $0) }.first { $0.isHittable } ?? hits.firstMatch
        prone.tap()
        sleep(2)
        let q3 = mock("/_lastxalbum")
        XCTAssertEqual((q3["tag"] as? [String])?.first, "prone bone", "pose picked: \(q3)")
        XCTAssertFalse((q3["label"] as? [String] ?? []).contains("oral"), "oral came back after a rebuild: \(q3)")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "+ oral")).firstMatch.exists,
                       "+ oral chip came back")
        shot("b after pose pick")
    }
}
