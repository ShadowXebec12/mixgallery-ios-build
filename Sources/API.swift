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
    var labels: [String]
    var id: String { p }

    enum K: String, CodingKey { case p, n, s, h, pid, mid, stars, labels }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        p = try c.decode(String.self, forKey: .p)
        n = (try? c.decode(String.self, forKey: .n)) ?? p
        s = try? c.decode(String.self, forKey: .s)
        h = try? c.decode(String.self, forKey: .h)
        pid = try? c.decode(String.self, forKey: .pid)
        mid = try? c.decode(String.self, forKey: .mid)
        stars = try? c.decode(Int.self, forKey: .stars)
        labels = (try? c.decode([String].self, forKey: .labels)) ?? []
    }
}

struct RowsResponse: Decodable {
    let total: Int?
    let rows: [Row]
}

struct LabelsResponse: Decodable {
    let all: [String]
    let counts: [String: Int]?
}

// MARK: - API

enum APIError: LocalizedError {
    case noServer
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .noServer: return "Set the server address in Settings (gear in the sidebar)."
        case .http(let c): return "Server returned HTTP \(c)."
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

    static func url(_ path: String, _ q: [String: String] = [:]) -> URL? {
        let b = base
        guard !b.isEmpty, var c = URLComponents(string: b) else { return nil }
        c.path = path
        if !q.isEmpty {
            c.percentEncodedQuery = q.map { enc($0.key) + "=" + enc($0.value) }.joined(separator: "&")
        }
        return c.url
    }

    private static func fetch(_ path: String, _ q: [String: String]) async throws -> Data {
        guard let u = url(path, q) else { throw APIError.noServer }
        var req = URLRequest(url: u)
        req.timeoutInterval = 60
        let (d, r) = try await URLSession.shared.data(for: req)
        if let h = r as? HTTPURLResponse, h.statusCode >= 400 { throw APIError.http(h.statusCode) }
        return d
    }

    static func get<T: Decodable>(_ type: T.Type, _ path: String, _ q: [String: String] = [:]) async throws -> T {
        let d = try await fetch(path, q)
        return try JSONDecoder().decode(type, from: d)
    }

    static func getAny(_ path: String, _ q: [String: String] = [:]) async throws -> Any {
        let d = try await fetch(path, q)
        return try JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    static func promptJSON(_ p: String) async throws -> [String: Any] {
        let any = try await getAny("/prompt", ["p": p])
        return (any as? [String: Any]) ?? [:]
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

    func prefetch(_ url: URL) {
        if mem.object(forKey: url.absoluteString as NSString) != nil { return }
        load(url, completion: nil)
    }
}
