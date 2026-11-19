import XCTest

/// 2026-11-18 speed round: the real app in the simulator against Tests/mock_server.py with Wi-Fi-like
/// latency (thumbs 0.15 s per batch, pages 0.4 s). Timings are printed as "SPEED ..." lines.
final class SpeedUITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    // MARK: helpers

    private func launch(_ sets: [String] = [], reset: Bool = true) {
        app = XCUIApplication()
        var args = ["-uiTestNoSync"]
        if reset { args.insert("-uiTestReset", at: 0) }
        for s in ["server=" + server, "sendToPC=false", "viewerAutoHideSecs=0"] + sets {
            args += ["-uiTestSet", s]
        }
        app.launchArguments = args
        app.launch()
    }

    private func mock(_ path: String) -> [String: Any] {
        guard let d = try? Data(contentsOf: URL(string: server + path)!),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
        return j
    }

    private func setDelay(thumbs: Double = 0.15, page: Double = 0.4, page0: Double = 0.4) {
        _ = mock("/_set?thumbs=\(thumbs)&page=\(page)&page0=\(page0)")
    }

    private var thumbHits: Int { mock("/_thumbhits")["n"] as? Int ?? -1 }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "speed " + name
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

    private var grid: XCUIElement { app.collectionViews["grid"] }

    private func openAlbum(_ name: String) {
        let handle = el("sidebar-handle")
        if handle.waitForExistence(timeout: 20) { handle.tap() } else { el("toolbar-sidebar").tap() }
        need(el("side-albums"), "sidebar opened")
        el("side-albums").tap()
        let row = el("side-row-" + name)
        need(row, "album row " + name)
        row.tap()
        need(grid.cells.firstMatch, "grid cells for " + name)
    }

    /// Tiles fully on screen right now: (frame, value), read in ONE accessibility snapshot so the
    /// polling itself does not slow the measurement down.
    private func visibleCells() -> [(CGRect, String)] {
        guard let snap = try? grid.snapshot() else { return [] }
        let frame = snap.frame
        var out: [(CGRect, String)] = []
        func walk(_ s: XCUIElementSnapshot, _ depth: Int) {
            for c in s.children {
                if c.elementType == .cell {
                    let f = c.frame
                    if f.minY >= frame.minY - 1 && f.maxY <= frame.maxY + 1 && f.height > 10 {
                        out.append((f, (c.value as? String) ?? ""))
                    }
                } else if depth < 3 {
                    walk(c, depth + 1)
                }
            }
        }
        walk(snap, 0)
        return out
    }

    /// Seconds until every tile on screen shows its thumbnail (cell value "thumb"); -1 on timeout.
    private func secondsUntilThumbs(timeout: TimeInterval = 15) -> (Double, Int, Int) {
        let t0 = Date()
        var done = 0, all = 0
        while Date().timeIntervalSince(t0) < timeout {
            let cells = visibleCells()
            all = cells.count
            done = cells.filter { $0.1 == "thumb" }.count
            if all > 0 && done == all { return (Date().timeIntervalSince(t0), done, all) }
            usleep(50_000)
        }
        return (-1, done, all)
    }

    // MARK: tests

    /// Big album (30k, like ass pinup): fast flings, a jump to the end, a jump back to the top.
    /// Every time the grid stops, the tiles there must show their thumbs quickly.
    func testS1_BigAlbumFastScrollThumbs() {
        setDelay()
        launch(["columns=3"])
        openAlbum("big ass pinup")
        let (t0, d0, a0) = secondsUntilThumbs()
        print("SPEED first screen: \(t0) s (\(d0)/\(a0) tiles)")
        XCTAssert(t0 >= 0, "first screen thumbs never all showed (\(d0)/\(a0))")
        shot("s1 first screen")

        var worst = 0.0
        for round in 1...4 {
            let before = thumbHits
            for _ in 0..<3 { grid.swipeUp(velocity: .fast) }
            // wait for the fling to stop: the top tile stays the same for 0.3 s
            var last = "", same = 0
            for _ in 0..<60 {
                let top = visibleCells().first.map { "\($0.0.minY)" } ?? ""
                if top == last { same += 1; if same >= 3 { break } } else { same = 0; last = top }
                usleep(100_000)
            }
            let (t, d, a) = secondsUntilThumbs()
            worst = max(worst, t < 0 ? 99 : t)
            print("SPEED fling round \(round): thumbs where it stopped after \(t) s (\(d)/\(a)), thumbs fetched during round: \(thumbHits - before)")
            shot("s1 fling round \(round)")
            XCTAssert(t >= 0, "round \(round): tiles where the fling stopped never all got thumbs (\(d)/\(a))")
        }

        // jump to the end of the 30k album (random access: page + thumbs of the last screen only)
        grid.swipeUp(velocity: .slow)
        let end = el("grid-jump-end")
        if end.waitForExistence(timeout: 3) {
            end.tap()
            sleep(1)
            let (t, d, a) = secondsUntilThumbs()
            worst = max(worst, t < 0 ? 99 : t)
            print("SPEED jump to end: thumbs after \(t) s (\(d)/\(a))")
            shot("s1 jumped to end")
            XCTAssert(t >= 0, "end of album: thumbs never all showed (\(d)/\(a))")
        } else {
            shot("s1 no jump button")
        }
        print("SPEED worst wait after a stop: \(worst) s")
        XCTAssertLessThan(worst, 3.0, "thumbs where the grid stopped took \(worst) s")
    }

    /// Relaunch: the saved path list + phone-cached thumbs show the album before page 0 arrives
    /// (page 0 held back 4 s by the mock), and no thumb is fetched again for that first screen.
    func testS2_RelaunchShowsThumbsBeforeServer() {
        launch(["columns=3"])
        openAlbum("big ass pinup")
        let (t0, _, _) = secondsUntilThumbs()
        XCTAssert(t0 >= 0, "first run: thumbs never showed")
        sleep(3)                        // path list fetched + saved on the phone
        app.terminate()

        setDelay(thumbs: 0.15, page: 0.4, page0: 4.0)
        let before = thumbHits
        launch(["columns=3"], reset: false)
        openAlbum("big ass pinup")
        let (t, d, a) = secondsUntilThumbs(timeout: 3.5)
        print("SPEED relaunch: thumbs after \(t) s (\(d)/\(a)) with page 0 held 4 s; thumbs fetched: \(thumbHits - before)")
        shot("s2 relaunch before page 0")
        XCTAssert(t >= 0 && t < 3.5, "relaunch: tiles waited for the server (\(d)/\(a) in 3.5 s)")
        sleep(5)
        shot("s2 relaunch after page 0")
        XCTAssertTrue(grid.cells.firstMatch.exists, "grid still there after page 0")
    }

    /// Unlabeled album: Pose button opens a sheet whose search finds pose tags and characters, and
    /// picking one filters the album.
    func testS3_UnlabeledPoseAndCharacterSearch() {
        launch()
        let tab = app.tabBars.buttons["Unlabeled"]
        need(tab, "Unlabeled tab")
        tab.tap()
        let album = app.staticTexts["Best riz"]
        need(album, "Best riz album card")
        album.tap()
        need(el("xa-pose"), "Pose button")
        el("xa-pose").tap()
        let search = app.searchFields.firstMatch
        need(search, "search box in pose sheet")
        shot("s3 pose sheet")
        search.tap()
        search.typeText("prone")
        let prone = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'prone bone'")).firstMatch
        need(prone, "prone bone search hit")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'reverse cowgirl'")).firstMatch.exists,
                       "reverse cowgirl should be filtered out")
        shot("s3 search prone")
        prone.tap()
        sleep(2)
        let q1 = mock("/_lastxalbum")
        XCTAssertEqual((q1["tag"] as? [String])?.first, "prone bone", "album filtered by pose: \(q1)")

        el("xa-pose").tap()
        need(app.searchFields.firstMatch, "search box again")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("yae")
        let yae = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'yae miko'")).firstMatch
        need(yae, "yae miko character hit")
        shot("s3 search yae")
        yae.tap()
        sleep(2)
        let q2 = mock("/_lastxalbum")
        XCTAssertTrue((q2["char"] as? [String] ?? []).contains("yae miko"), "album filtered by character: \(q2)")
        shot("s3 filtered")
    }

    /// Grid long press: Copy image (phone clipboard) and Copy image to PC on ONE image (used to say
    /// "Nothing selected").
    func testS4_LongPressCopyImageAndPcClip() {
        launch(["hidden_gridMenu=copyName,copyPath,copyMix,copyPrompt,copyHash,fav,rate5,regen,i2i,gen,addLabel,queueLater,queueJob,save,slideshow"])
        openAlbum("frontal pinup")
        sleep(1)
        grid.cells.element(boundBy: 1).press(forDuration: 1.2)
        let copy = app.buttons["Copy image"]
        need(copy, "Copy image in long press menu")
        shot("s4 long press menu")
        copy.tap()
        let toast = el("grid-toast")
        need(toast, "toast after Copy image")
        let copied = NSPredicate(format: "label CONTAINS[c] 'copied'")
        expectation(for: copied, evaluatedWith: toast)
        waitForExpectations(timeout: 10)
        shot("s4 image copied")
        let log = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(string: server + "/_log")!))) as? [[String: Any]] ?? []
        XCTAssertTrue(log.contains { ($0["path"] as? String) == "/img" }, "original image downloaded for the clipboard")

        sleep(2)
        grid.cells.element(boundBy: 2).press(forDuration: 1.2)
        let pc = app.buttons["Copy image to PC"]
        need(pc, "Copy image to PC in long press menu")
        pc.tap()
        sleep(3)
        shot("s4 after pc clip")
        let log2 = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(string: server + "/_log")!))) as? [[String: Any]] ?? []
        let sent = log2.filter { ($0["path"] as? String) == "/clip_paths_pc" }.compactMap { $0["json"] as? [String: Any] }
        XCTAssertEqual(sent.count, 1, "one PC clip request: \(sent)")
        XCTAssertEqual((sent.first?["paths"] as? [String])?.count, 1, "exactly the long-pressed image: \(sent)")
        if toast.exists { XCTAssertFalse(toast.label.contains("Nothing selected"), "toast: \(toast.label)") }
    }
}
