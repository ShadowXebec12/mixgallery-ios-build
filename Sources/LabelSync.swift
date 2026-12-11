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
        // 2026-12-11: "paths" = every hardlink path of each changed FILE (server matched them by NTFS file id),
        // lower-case backslash form. The old filename-keyed "changes" is ignored: a same-named different image
        // must never take another image's labels.
        let changes = (b == boot ? d["paths"] as? [String: [String: [String]]] : nil) ?? [:]
        boot = b
        seq = s
        if !changes.isEmpty {
            NotificationCenter.default.post(name: .labelsSynced, object: nil, userInfo: ["changes": changes])
            return false
        }
        return Date().timeIntervalSince(t0) < 1
    }

    /// A row's entry in a change list keyed by full PC path (lower-case, backslashes: the server's
    /// os.path.normcase form). The server lists every hardlink of the changed file (NTFS file id), so an
    /// album hardlink matches by its own path. Never by file name.
    nonisolated static func match<T>(_ path: String, _ changes: [String: T]) -> T? {
        guard !path.isEmpty else { return nil }
        return changes[pathKey(path)]
    }

    nonisolated static func pathKey(_ path: String) -> String {
        path.lowercased().replacingOccurrences(of: "/", with: "\\")
    }
}
