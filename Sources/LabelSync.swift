import Foundation

extension Notification.Name {
    /// userInfo "changes": [lower-case filename: ["l": all labels, "p": pose labels]]
    static let labelsSynced = Notification.Name("labelsSynced")
}

/// #85: labels set outside the app (DOpus) reach the open grid and viewer without a refresh. The
/// server keeps a numbered list of label changes (/labelchanges); this asks every 3 s for the ones
/// after the last number it saw. One tiny request per tick, nothing while the app is suspended.
@MainActor
final class LabelSync {
    static let shared = LabelSync()
    private var task: Task<Void, Never>?
    private var boot = ""
    private var seq = -1

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func tick() async {
        let q: [String: String] = seq >= 0 ? ["since": String(seq), "boot": boot] : [:]
        guard let d = (try? await API.getAny("/labelchanges", q)) as? [String: Any],
              let s = d["seq"] as? Int, let b = d["boot"] as? String else { return }
        // a restarted server numbers from 0 again: take its number, changes follow from the next tick
        let changes = (b == boot ? d["changes"] as? [String: [String: [String]]] : nil) ?? [:]
        boot = b
        seq = s
        if !changes.isEmpty {
            NotificationCenter.default.post(name: .labelsSynced, object: nil, userInfo: ["changes": changes])
        }
    }

    /// A row's entry in a change list keyed by lower-case NAI gens filename. Album hardlinks are named
    /// "<nn>_<pose>_<NAI gens name>": the name after each of the first underscores is tried too
    /// (same rule as the server's _labels_of).
    nonisolated static func match<T>(_ n: String, _ changes: [String: T]) -> T? {
        var key = Substring(n.trimmingCharacters(in: .whitespaces).lowercased())
        if let v = changes[String(key)] { return v }
        for _ in 0..<6 {
            guard let i = key.firstIndex(of: "_") else { return nil }
            key = key[key.index(after: i)...]
            if let v = changes[String(key)] { return v }
        }
        return nil
    }
}
