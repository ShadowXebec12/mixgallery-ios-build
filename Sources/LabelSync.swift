import Foundation

extension Notification.Name {
    /// userInfo "changes": [lower-case filename: ["l": all labels, "p": pose labels]]
    static let labelsSynced = Notification.Name("labelsSynced")
}

/// #85: labels set outside the app (DOpus) reach the open grid and viewer without a refresh. The
/// server keeps a numbered list of label changes (/labelchanges); one request stays open (wait=25)
/// and the server answers it the moment a label changes, so there is no polling delay.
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
                // pause only after a failure or an instant empty answer (a server without wait=)
                let pause = await self?.tick() ?? true
                if pause { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            }
        }
    }

    private func tick() async -> Bool {
        let q: [String: String] = seq >= 0 ? ["since": String(seq), "boot": boot, "wait": "25"] : [:]
        let t0 = Date()
        guard let d = (try? await API.getAny("/labelchanges", q)) as? [String: Any],
              let s = d["seq"] as? Int, let b = d["boot"] as? String else { return true }
        // a restarted server numbers from 0 again: take its number, changes follow from the next tick
        let changes = (b == boot ? d["changes"] as? [String: [String: [String]]] : nil) ?? [:]
        boot = b
        seq = s
        if !changes.isEmpty {
            NotificationCenter.default.post(name: .labelsSynced, object: nil, userInfo: ["changes": changes])
            return false
        }
        return Date().timeIntervalSince(t0) < 1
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
