import Foundation
import UIKit
import ImageIO
import CryptoKit

// MARK: - Models

struct Pose: Decodable, Identifiable, Hashable {
    let pose: String
    let count: Int
    let sample: String?
    var id: String { pose }
}

struct Row: Decodable, Identifiable, Hashable {
    let p: String
    let n: String
    var s: String?
    var h: String?
    var pid: String?
    var mid: String?
    var stars: Int?
    var d: Double?
    var labels: [String]
    /// fuzzy prompt id (F...) and, in grouped results (prompt id view, global search), the album name
    var fz: String?
    var album: String?
    /// image of a mix that is not in any pose dir (mix view extras)
    var nopose = false
    /// #84: `labels` are WD tagger / filename pose guesses (Unlabeled albums), not DOpus labels
    var wd = false
    /// "Tags (pose label)" sort: server's DOpus Pose Group text, used as the section header
    var pg: String?
    /// #87: grouped pose sort: how many images the server put in this row's group (header count)
    var pgn: Int?
    /// #87: Unlabeled albums: every real label (style labels too) for the grid badges; `labels` there
    /// holds only pose labels or the WD guess
    var rl: [String]?
    /// #106: pinned to the top of the view this row was fetched for
    var pin = false
    /// Labels the grid badges look at.
    var badgeLabels: [String] { rl ?? labels }
    var id: String { p }
    /// A grid slot whose row has not been fetched yet (GridModel random access): empty path.
    var isBlank: Bool { p.isEmpty }

    enum K: String, CodingKey { case p, n, s, h, pid, mid, stars, d, labels, fz, album, pid3, nopose, wd, pg, pgn, rl, pin }

    /// A bare image path (mix samples, wiki tag samples): the name is the last path component.
    init(path: String) {
        p = path
        let cut = path.lastIndex(where: { $0 == "\\" || $0 == "/" })
        n = cut.map { String(path[path.index(after: $0)...]) } ?? path
        labels = []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        p = try c.decode(String.self, forKey: .p)
        n = (try? c.decode(String.self, forKey: .n)) ?? p
        s = try? c.decode(String.self, forKey: .s)
        h = try? c.decode(String.self, forKey: .h)
        pid = try? c.decode(String.self, forKey: .pid)
        mid = try? c.decode(String.self, forKey: .mid)
        stars = try? c.decode(Int.self, forKey: .stars)
        d = try? c.decode(Double.self, forKey: .d)
        labels = (try? c.decode([String].self, forKey: .labels)) ?? []
        fz = (try? c.decode(String.self, forKey: .fz)) ?? (try? c.decode(String.self, forKey: .pid3))
        album = try? c.decode(String.self, forKey: .album)
        nopose = ((try? c.decode(Int.self, forKey: .nopose)) ?? 0) == 1
        wd = ((try? c.decode(Int.self, forKey: .wd)) ?? 0) == 1
        pg = try? c.decode(String.self, forKey: .pg)
        pgn = try? c.decode(Int.self, forKey: .pgn)
        rl = try? c.decode([String].self, forKey: .rl)
        pin = ((try? c.decode(Int.self, forKey: .pin)) ?? 0) == 1
    }
}

/// #87 grouped tags sort: one group header and its size, sent as ["name", 123] on page 0.
/// #89: /search sends ["name", count, start]; older servers sent {"album", "count", "start"}.
/// Both decode here, so a group list in either shape never breaks the page it rides on.
struct PGGroup: Decodable, Equatable {
    let name: String
    let count: Int
    init(name: String, count: Int) { self.name = name; self.count = count }
    private enum K: String, CodingKey { case name, album, count }
    init(from decoder: Decoder) throws {
        if var c = try? decoder.unkeyedContainer() {
            name = try c.decode(String.self)
            count = try c.decode(Int.self)
            return
        }
        let k = try decoder.container(keyedBy: K.self)
        name = (try? k.decode(String.self, forKey: .name)) ?? (try? k.decode(String.self, forKey: .album)) ?? ""
        count = (try? k.decode(Int.self, forKey: .count)) ?? 0
    }
}

/// Group lists of the grouped tags sort per view (set when page 0 lands, read by the grid).
final class PoseGroupStore: @unchecked Sendable {
    static let shared = PoseGroupStore()
    private let lock = NSLock()
    private var map: [String: [PGGroup]] = [:]
    func set(_ key: String, _ g: [PGGroup]) { lock.lock(); if map.count > 30 { map = [:] }; map[key] = g; lock.unlock() }
    func get(_ key: String) -> [PGGroup]? { lock.lock(); defer { lock.unlock() }; return map[key] }
}

struct RowsResponse: Decodable {
    let total: Int?
    let rows: [Row]
    /// #87: grouped tags sort, page 0 only: every group header and its size, in order
    let groups: [PGGroup]?
    /// /search page 0: images left out by the ON "hide everywhere" presets
    let hidden: Int?

    private enum K: String, CodingKey { case total, rows, groups, hidden }

    /// #89: only `rows` is required. A side field in an unexpected shape (29c3700 broke every search
    /// page on `groups`) is dropped instead of failing the whole page.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        rows = try c.decode([Row].self, forKey: .rows)
        total = try? c.decode(Int.self, forKey: .total)
        groups = try? c.decode([PGGroup].self, forKey: .groups)
        hidden = try? c.decode(Int.self, forKey: .hidden)
    }
}

struct LabelsResponse: Decodable {
    let all: [String]
    let counts: [String: Int]?
    let meta: [String]?
}

// MARK: - API

enum APIError: LocalizedError {
    case noServer
    case http(Int, String)
    var errorDescription: String? {
        switch self {
        case .noServer: return "Set the server address in Settings (gear in the sidebar)."
        case .http(let c, let m): return m.isEmpty ? "Server returned HTTP \(c)." : "HTTP \(c): \(m)"
        }
    }
}

enum API {
    static let defaultServer = "http://192.168.1.4:8899"

    static var base: String {
        var s = (UserDefaults.standard.string(forKey: "server") ?? defaultServer).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = defaultServer }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Ordered, repeatable query items (the server reads repeated keys such as label/exclude/char).
    /// V5 poses mode (web "Poses V5" tab): the /v3* routes asked with ver=5, /v3prompt -> /prompt.
    static var v5 = false
    /// Set around one grid fetch (fetchPage), so that fetch uses its own source's version and neither
    /// reads nor overwrites the shared flag above (a Search fetch used to flip it under an open V5 view).
    @TaskLocal static var v5Scope: Bool?
    /// v4 / v4.5 curated albums: set around one view's fetches, adds col= to its v4.5 routes ("" = v4.5)
    @TaskLocal static var colScope: String?

    static func urlItems(_ path: String, _ items: [(String, String)]) -> URL? {
        let b = base
        guard !b.isEmpty, var c = URLComponents(string: b) else { return nil }
        var path = path, items = items
        if (v5Scope ?? v5) && path.hasPrefix("/v3") {
            if path == "/v3prompt" { path = "/prompt" }
            else if !items.contains(where: { $0.0 == "ver" }) { items.append(("ver", "5")) }
        }
        if let col = colScope, !col.isEmpty, !path.hasPrefix("/v3"), !items.contains(where: { $0.0 == "col" }) {
            items.append(("col", col))
        }
        c.path = path
        if !items.isEmpty {
            c.percentEncodedQuery = items.map { enc($0.0) + "=" + enc($0.1) }.joined(separator: "&")
        }
        return c.url
    }

    static func url(_ path: String, _ q: [String: String] = [:]) -> URL? {
        urlItems(path, q.map { ($0.key, $0.value) })
    }

    private static func fetch(_ u: URL) async throws -> Data {
        var req = URLRequest(url: u)
        req.timeoutInterval = 90
        let (d, r) = try await URLSession.shared.data(for: req)
        if let h = r as? HTTPURLResponse, h.statusCode >= 400 {
            var msg = ""
            if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let e = o["error"] as? String { msg = e }
            throw APIError.http(h.statusCode, msg)
        }
        return d
    }

    static func get<T: Decodable>(_ type: T.Type, _ path: String, _ q: [String: String] = [:]) async throws -> T {
        guard let u = url(path, q) else { throw APIError.noServer }
        return try JSONDecoder().decode(type, from: try await fetch(u))
    }

    static func get<T: Decodable>(_ type: T.Type, _ path: String, items: [(String, String)]) async throws -> T {
        guard let u = urlItems(path, items) else { throw APIError.noServer }
        return try JSONDecoder().decode(type, from: try await fetch(u))
    }

    static func getAny(_ path: String, _ q: [String: String] = [:]) async throws -> Any {
        guard let u = url(path, q) else { throw APIError.noServer }
        return try JSONSerialization.jsonObject(with: try await fetch(u), options: [.fragmentsAllowed])
    }

    static func promptJSON(_ p: String, v3: Bool = false) async throws -> [String: Any] {
        let any = try await getAny(v3 ? "/v3prompt" : "/prompt", ["p": p])
        return (any as? [String: Any]) ?? [:]
    }

    /// Like postJSON, but an `ok: false` reply comes back instead of throwing (for /label_batch,
    /// where some images can be refused while the rest went through).
    static func postJSONLoose(_ path: String, _ body: [String: Any], timeout: TimeInterval = 60) async throws -> [String: Any] {
        guard let u = url(path) else { throw APIError.noServer }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = timeout
        let (d, r) = try await URLSession.shared.data(for: req)
        let obj = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        if let h = r as? HTTPURLResponse, h.statusCode >= 400 {
            throw APIError.http(h.statusCode, (obj["error"] as? String) ?? (obj["err"] as? String) ?? "")
        }
        return obj
    }

    @discardableResult
    static func postJSON(_ path: String, _ body: [String: Any], timeout: TimeInterval = 60) async throws -> [String: Any] {
        guard let u = url(path) else { throw APIError.noServer }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = timeout
        let (d, r) = try await URLSession.shared.data(for: req)
        let obj = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        if let h = r as? HTTPURLResponse, h.statusCode >= 400 {
            throw APIError.http(h.statusCode, (obj["error"] as? String) ?? "")
        }
        if let ok = obj["ok"] as? Bool, !ok {
            throw APIError.http(200, (obj["error"] as? String) ?? (obj["err"] as? String) ?? "failed")
        }
        return obj
    }
}

// MARK: - Clipboard (also sends to the PC clipboard, like the web gallery)

enum Clip {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
        let on = (UserDefaults.standard.object(forKey: "sendToPC") as? Bool) ?? true
        guard on, let u = API.url("/clip_text_pc") else { return }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
        r.timeoutInterval = 10
        URLSession.shared.dataTask(with: r).resume()
    }
}

// MARK: - Image loading (memory + disk cache, off-main decode)

/// Held by a grid cell while its thumb is wanted; cancelling it drops the request if it has not
/// been sent yet (a fast fling no longer queues hundreds of thumbs nobody will see).
final class ThumbToken {
    let path: String
    init(_ path: String) { self.path = path }
}

final class ImageLoader {
    static let shared = ImageLoader()

    private let mem = NSCache<NSString, UIImage>()
    private let session: URLSession
    /// Decoding runs here, several at once. URLSession's own callback queue is serial, which made
    /// every thumb wait for the one before it.
    private let decodeQ: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    /// Full images (viewer) live in their own small cache, so a few big ones cannot push every grid thumb out.
    private let big = NSCache<NSString, UIImage>()
    /// Longest side a full image is decoded at. Bigger files are downsampled while decoding, so a huge
    /// upscale never sits in memory at full size (3 pager pages of 6000 px images were ~300 MB).
    private static let maxFullPixel: CGFloat = 3072

    private init() {
        big.totalCostLimit = 160 * 1024 * 1024
        big.countLimit = 8
        mem.totalCostLimit = 200 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20) { [weak self] in self?.trimDisk() }
    }

    /// maxPixel: decode no larger than this on the longest side (never enlarges a smaller image).
    static func decode(_ data: Data, maxPixel: CGFloat? = nil) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return UIImage(data: data) }
        if let m = maxPixel {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: m,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return UIImage(cgImage: cg) }
        }
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }

    private func store(_ img: UIImage, _ key: NSString, full: Bool = false) {
        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
        (full ? big : mem).setObject(img, forKey: key, cost: cost)
    }

    func cached(_ url: URL) -> UIImage? {
        let key = url.absoluteString as NSString
        return mem.object(forKey: key) ?? big.object(forKey: key)
    }

    /// Completion is always called on the main thread. Returns the task so callers can cancel it.
    /// /thumb URLs go through the batched thumb loader below (no task to cancel).
    @discardableResult
    func load(_ url: URL, completion: ((UIImage?) -> Void)?) -> URLSessionDataTask? {
        if let hit = cached(url) {
            completion?(hit)
            return nil
        }
        if url.path == "/thumb",
           let p = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "p" })?.value {
            thumb(p) { img in completion?(img) }
            return nil
        }
        return loadDirect(url, completion: completion)
    }

    @discardableResult
    private func loadDirect(_ url: URL, completion: ((UIImage?) -> Void)?) -> URLSessionDataTask? {
        let key = url.absoluteString as NSString
        let full = url.path == "/img"
        let task = session.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self else { return }
            self.decodeQ.addOperation {
                var img: UIImage? = nil
                if let data = data, let i = Self.decode(data, maxPixel: full ? Self.maxFullPixel : nil) {
                    img = i
                    self.store(i, key, full: full)
                }
                DispatchQueue.main.async { completion?(img) }
            }
        }
        task.resume()
        return task
    }

    func clearCache() {
        mem.removeAllObjects()
        big.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
        let dir = diskDir
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    func prefetch(_ url: URL) {
        if cached(url) != nil { return }
        load(url, completion: nil)
    }

    // MARK: thumbs: batched (POST /thumbs, 30 per round trip), look-ahead, disk cached
    //
    // One request per tile could not keep up over Wi-Fi/Tailscale (about 100-200 ms each, 8 at a
    // time). Now the visible tiles and the next few screens are asked for in batches, decoded in
    // parallel and kept on disk, so scrolling lands on thumbs that are already there.

    private let q = DispatchQueue(label: "mixgallery.thumbs")
    private var waiters: [String: [(id: ObjectIdentifier, cb: (UIImage?) -> Void)]] = [:]
    private var high: [String] = []          // wanted by a visible cell, newest last (served first)
    private var low: [String] = []           // look-ahead, nearest first
    private var inFlight = Set<String>()
    /// What a batch is for. Each kind has its own slots, so one never waits behind another.
    private enum Slot { case high, landing, look }
    private var landing: [String] = []       // tiles of the screen a fling is going to stop on
    private var busy: [Slot: Int] = [:]      // batches under way
    private let slots: [Slot: Int] = [.high: 4, .landing: 2, .look: 2]
    private var flinging = false
    private var flingUntil: CFTimeInterval = 0
    /// Phone-disk reads of visible tiles (stale ones are skipped when their turn comes).
    private let diskQ: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInitiated
        return q
    }()
    private let batchSize = 30
    private var batchOff = false             // server without /thumbs: one GET per thumb, as before

    private let diskDir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("thumbs", isDirectory: true)

    private func diskURL(_ path: String) -> URL {
        let h = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent(String(h.prefix(40)) + ".webp")
    }

    /// Same key the old /thumb URL used, so the viewer's placeholder lookup still hits.
    func thumbKey(_ path: String) -> NSString {
        (API.url("/thumb", ["p": path])?.absoluteString ?? path) as NSString
    }

    func cachedThumb(_ path: String) -> UIImage? { mem.object(forKey: thumbKey(path)) }

    /// Completion on the main thread. Keep the token while the cell shows this path.
    @discardableResult
    func thumb(_ path: String, _ cb: @escaping (UIImage?) -> Void) -> ThumbToken? {
        if let hit = cachedThumb(path) { cb(hit); return nil }
        let t = ThumbToken(path)
        let id = ObjectIdentifier(t)
        q.async {
            self.waiters[path, default: []].append((id: id, cb: cb))
            guard !self.inFlight.contains(path) else { return }
            // a thumb already on the phone is read and decoded right away on its own queue; it used to
            // wait for a free network batch slot (after a relaunch, behind 4 batches of 30 from the server)
            self.inFlight.insert(path)
            self.diskQ.addOperation { self.fromDisk(path) }
        }
        return t
    }

    /// on diskQ: the phone's copy of a visible tile's thumb, else it goes to the server queue.
    private func fromDisk(_ path: String) {
        // the tile scrolled away before its turn (fast fling): skip it, nobody is waiting
        // Checked and taken off `inFlight` in one step: as two steps, a tile asking for the same thumb in
        // between saw "already loading", nothing loaded it, and the tile stayed blank. Every page of rows
        // that landed re-asked for the tiles still loading, so this hit while scrolling big albums.
        let wanted: Bool = q.sync {
            let w = !(self.waiters[path]?.isEmpty ?? true)
            if !w { self.inFlight.remove(path) }
            return w
        }
        if !wanted { return }
        if let d = try? Data(contentsOf: diskURL(path)), let img = Self.decode(d) {
            finish(path, img)
            return
        }
        q.async {
            self.inFlight.remove(path)
            guard !(self.waiters[path]?.isEmpty ?? true) else { return }
            if let i = self.high.firstIndex(of: path) { self.high.remove(at: i) }
            self.high.append(path)
            self.pump()
        }
    }

    /// The grid is being flung fast: tiles fly past faster than any server answer, so no new server
    /// batches start until it slows down (Immich shows placeholders while flinging). Thumbs already on
    /// the phone still show. When it slows, only the tiles then on screen are asked for.
    func setFlinging(_ on: Bool) {
        q.async {
            if on {
                // lapses 0.3 s after the last call, so a grid that goes away mid-fling never stalls thumbs
                self.flingUntil = CACurrentMediaTime() + 0.3
                if !self.flinging {
                    self.flinging = true
                    self.lapseCheck()
                }
            } else if self.flinging {
                self.flinging = false
                self.pump()
            }
        }
    }

    /// on q
    private func lapseCheck() {
        q.asyncAfter(deadline: .now() + 0.32) {
            guard self.flinging else { return }
            if CACurrentMediaTime() >= self.flingUntil {
                self.flinging = false
                self.pump()
            } else {
                self.lapseCheck()
            }
        }
    }

    func cancel(_ t: ThumbToken?) {
        guard let t = t else { return }
        let id = ObjectIdentifier(t), path = t.path
        q.async {
            self.waiters[path]?.removeAll { $0.id == id }
            if self.waiters[path]?.isEmpty ?? true {
                self.waiters[path] = nil
                if let i = self.high.firstIndex(of: path) { self.high.remove(at: i) }
            }
        }
    }

    /// The grid's next screens in the scroll direction, nearest first. Replaces the previous list.
    func setLookahead(_ paths: [String]) {
        q.async {
            self.low = paths.filter { !self.inFlight.contains($0) && self.mem.object(forKey: self.thumbKey($0)) == nil }
            self.pump()
        }
    }

    /// The finger just let go: these tiles are where the grid will stop. They load during the fling (the
    /// only server thumbs that do), so they are there when it lands. Replaces the previous landing.
    func setLanding(_ paths: [String]) {
        q.async {
            self.landing = paths
            self.pump()
        }
    }

    /// on q
    private func hasSlot(_ slot: Slot) -> Bool { (busy[slot] ?? 0) < (slots[slot] ?? 0) }

    /// on q
    private func pump() {
        while hasSlot(.landing), !landing.isEmpty {
            let take = Array(landing.prefix(batchSize))
            landing.removeFirst(take.count)
            let need = take.filter { !inFlight.contains($0) && mem.object(forKey: thumbKey($0)) == nil }
            if need.isEmpty { continue }
            startBatch(need, .landing)
        }
        // tiles on screen: up to 4 batches of their own. Look-ahead: at most 2 more, and never while
        // flinging. Look-ahead used to share the 4 slots, so where you stopped could wait behind it.
        while !flinging, hasSlot(.high), !high.isEmpty {
            var take: [String] = []
            while take.count < batchSize, let p = high.popLast() {
                if !inFlight.contains(p) && !take.contains(p) { take.append(p) }
            }
            if take.isEmpty { break }
            // Fill the batch up with the next rows: while scrolling there is always a tile waiting, so
            // look-ahead never got a turn and every new row waited a full round trip to the server.
            while take.count < batchSize, !low.isEmpty {
                let p = low.removeFirst()
                if !inFlight.contains(p) && !take.contains(p) && mem.object(forKey: thumbKey(p)) == nil { take.append(p) }
            }
            startBatch(take, .high)
        }
        while !flinging, hasSlot(.look), high.isEmpty, !low.isEmpty {
            var take: [String] = []
            while take.count < batchSize, !low.isEmpty {
                let p = low.removeFirst()
                if !inFlight.contains(p) && !take.contains(p) && mem.object(forKey: thumbKey(p)) == nil { take.append(p) }
            }
            if take.isEmpty { break }
            startBatch(take, .look)
        }
    }

    /// any thread
    private func finish(_ path: String, _ img: UIImage?) {
        if let img = img { store(img, thumbKey(path)) }
        q.async {
            self.inFlight.remove(path)
            let cbs = self.waiters.removeValue(forKey: path) ?? []
            if !cbs.isEmpty { DispatchQueue.main.async { cbs.forEach { $0.cb(img) } } }
        }
    }

    private func batchDone(_ slot: Slot) {
        q.async {
            self.busy[slot, default: 1] -= 1
            self.pump()
        }
    }

    /// Tiles on screen (and where a fling lands) are decoded before look-ahead ones.
    private func decodeSoon(_ slot: Slot, _ work: @escaping () -> Void) {
        let op = BlockOperation(block: work)
        op.queuePriority = slot == .look ? .low : .high
        decodeQ.addOperation(op)
    }

    /// Paths of one batch that were not on disk (filled from several decode threads).
    private final class Missing {
        private let lock = NSLock()
        private var set = Set<String>()
        func add(_ p: String) { lock.lock(); set.insert(p); lock.unlock() }
        func has(_ p: String) -> Bool { lock.lock(); defer { lock.unlock() }; return set.contains(p) }
    }

    /// Thumbs already on the phone are read and decoded side by side (they used to go one after the
    /// other inside one operation: the 30th tile of a cached screen waited for the 29 before it).
    /// on q
    private func startBatch(_ paths: [String], _ slot: Slot) {
        paths.forEach { inFlight.insert($0) }
        busy[slot, default: 0] += 1
        let off = batchOff
        let missing = Missing()
        let group = DispatchGroup()
        for p in paths {
            group.enter()
            decodeSoon(slot) {
                if let d = try? Data(contentsOf: self.diskURL(p)), let img = Self.decode(d) { self.finish(p, img) }
                else { missing.add(p) }
                group.leave()
            }
        }
        group.notify(queue: q) {
            let need = paths.filter { missing.has($0) }
            if need.isEmpty { self.batchDone(slot); return }
            if off { self.fetchSingles(need, slot) } else { self.fetchBatch(need, slot) }
        }
    }

    /// Holds its batch slot until every single request is back. It used to free the slot at once, so a
    /// slow or failing server got 30 more requests per freed slot piled on top.
    private func fetchSingles(_ paths: [String], _ slot: Slot) {
        let group = DispatchGroup()
        for p in paths {
            guard let u = API.url("/thumb", ["p": p]) else { finish(p, nil); continue }
            group.enter()
            loadDirect(u) { img in
                self.finish(p, img)
                group.leave()
            }
        }
        group.notify(queue: q) { self.batchDone(slot) }
    }

    /// After a failed batch: one request per thumb, only for tiles still on screen. The rest are let go
    /// (they are asked for again when you scroll there), so dead requests never hold up the screen.
    private func fetchWanted(_ paths: [String], _ slot: Slot) {
        q.async {
            let want = paths.filter { !(self.waiters[$0]?.isEmpty ?? true) }
            let keep = Set(want)
            paths.forEach { if !keep.contains($0) { self.inFlight.remove($0) } }
            self.fetchSingles(want, slot)
        }
    }

    private func fetchBatch(_ paths: [String], _ slot: Slot) {
        guard let u = API.url("/thumbs"), let body = try? JSONSerialization.data(withJSONObject: ["p": paths]) else {
            paths.forEach { finish($0, nil) }
            batchDone(slot)
            return
        }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        req.timeoutInterval = 20      // was 90: a stalled batch held its slot and kept its tiles blank that long
        session.dataTask(with: req) { data, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 || code == 405 || code == 501 {
                self.q.async { self.batchOff = true }
                self.fetchWanted(paths, slot)
                return
            }
            guard code == 200, let data = data else {
                // a timed-out / failed batch used to leave all 30 thumbs blank for good
                // (filmstrip "stops showing thumbs", #74 item 16): load them one by one instead
                self.fetchWanted(paths, slot)
                return
            }
            self.batchDone(slot)     // free the slot now; decoding runs in parallel below
            var off = data.startIndex
            for p in paths {
                guard off + 4 <= data.endIndex else { self.finish(p, nil); continue }
                let n = data[off..<off + 4].reduce(0) { ($0 << 8) | Int($1) }
                off += 4
                guard n > 0, off + n <= data.endIndex else { self.finish(p, nil); continue }
                let chunk = data.subdata(in: off..<off + n)
                off += n
                let file = self.diskURL(p)
                self.decodeSoon(slot) {
                    try? chunk.write(to: file)
                    self.finish(p, Self.decode(chunk))
                }
            }
        }.resume()
    }

    /// Keep the on-disk thumbs under about 1 GB (oldest go first).
    private func trimDisk() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: keys) else { return }
        var items: [(URL, Int, Date)] = []
        var total = 0
        for f in files {
            let v = try? f.resourceValues(forKeys: Set(keys))
            let size = v?.fileSize ?? 0
            total += size
            items.append((f, size, v?.contentModificationDate ?? .distantPast))
        }
        guard total > 1_000_000_000 else { return }
        items.sort { $0.2 < $1.2 }
        for (f, size, _) in items {
            if total < 700_000_000 { break }
            try? FileManager.default.removeItem(at: f)
            total -= size
        }
    }
}

// MARK: - Saved path lists (instant grid after a relaunch)

/// Each view's whole path list, kept on the phone like Immich keeps its asset list in a local
/// database: on the next open the tiles show their thumbnails before the server has answered.
/// The grid still asks the server and drops the saved list when it no longer matches.
enum PathSnapshots {
    private static let dir: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("pathlists", isDirectory: true)
    private static let ioQ = DispatchQueue(label: "mixgallery.pathlists", qos: .userInitiated)
    private static let keep = 40

    /// Server address + the whole view (album, filters, sort...), so a different order never reuses a list.
    static func key(_ s: Source) -> String? {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        guard let d = try? enc.encode(s) else { return nil }
        return API.base + "|" + String(decoding: d, as: UTF8.self)
    }

    private static func file(_ key: String) -> URL {
        let h = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(String(h.prefix(40)) + ".json")
    }

    static func load(_ key: String) async -> [String]? {
        let f = file(key)
        return await withCheckedContinuation { (c: CheckedContinuation<[String]?, Never>) in
            ioQ.async {
                let got = (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
                c.resume(returning: got)
            }
        }
    }

    static func save(_ key: String, _ paths: [String]) {
        guard !paths.isEmpty else { return }
        let f = file(key)
        ioQ.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let d = try? JSONEncoder().encode(paths) else { return }
            try? d.write(to: f, options: .atomic)
            // keep the newest few dozen views (a 30k album is ~4 MB)
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            guard let all = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys),
                  all.count > keep else { return }
            func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast }
            all.sorted { date($0) > date($1) }.dropFirst(keep).forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
