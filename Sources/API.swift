import Foundation
import UIKit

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
    var id: String { p }

    enum K: String, CodingKey { case p, n, s, h, pid, mid, stars, d, labels, fz, album, pid3 }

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
    }
}

struct RowsResponse: Decodable {
    let total: Int?
    let rows: [Row]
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

    static func urlItems(_ path: String, _ items: [(String, String)]) -> URL? {
        let b = base
        guard !b.isEmpty, var c = URLComponents(string: b) else { return nil }
        var path = path, items = items
        if v5 && path.hasPrefix("/v3") {
            if path == "/v3prompt" { path = "/prompt" }
            else if !items.contains(where: { $0.0 == "ver" }) { items.append(("ver", "5")) }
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

final class ImageLoader {
    static let shared = ImageLoader()

    private let mem = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        mem.totalCostLimit = 180 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 1024 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)
    }

    func cached(_ url: URL) -> UIImage? {
        mem.object(forKey: url.absoluteString as NSString)
    }

    /// Completion is always called on the main thread. Returns the task so callers can cancel it.
    @discardableResult
    func load(_ url: URL, completion: ((UIImage?) -> Void)?) -> URLSessionDataTask? {
        let key = url.absoluteString as NSString
        if let hit = mem.object(forKey: key) {
            completion?(hit)
            return nil
        }
        let task = session.dataTask(with: url) { [weak self] data, _, _ in
            var img: UIImage? = nil
            if let data = data, let raw = UIImage(data: data) {
                img = raw.preparingForDisplay() ?? raw
                if let i = img {
                    let cost = Int(i.size.width * i.size.height * i.scale * i.scale * 4)
                    self?.mem.setObject(i, forKey: key, cost: cost)
                }
            }
            DispatchQueue.main.async { completion?(img) }
        }
        task.resume()
        return task
    }

    func clearCache() {
        mem.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func prefetch(_ url: URL) {
        if mem.object(forKey: url.absoluteString as NSString) != nil { return }
        load(url, completion: nil)
    }
}
