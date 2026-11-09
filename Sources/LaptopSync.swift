import Foundation

/// Keeps the app's own data on the laptop (gallery server route /appdata), so it survives deleting or
/// downgrading the app. The phone copy is a cache: on launch the newer side wins, and every local change
/// is pushed a couple of seconds later.
@MainActor
final class LaptopSync: ObservableObject {
    static let shared = LaptopSync()

    @Published var status = ""

    /// Keys never backed up: the server address (needed before any sync can happen) and the sync stamp itself.
    private static let skip: Set<String> = ["server", "sync_updatedAt"]

    /// EVERY key the app itself saved (its own defaults domain), so settings added later are backed up
    /// without anyone having to list them (2026-11-09). The old hand list stays only as documentation.
    private static var keys: [String] {
        let dom = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
        let own = dom.keys.filter { !skip.contains($0) && !$0.hasPrefix("Apple") && !$0.hasPrefix("NS") }
        return Array(Set(own).union(listedKeys.filter { !skip.contains($0) })).sorted()
    }

    private static let listedKeys: [String] = [
        "thumbShape", "columns", "tileButtons", "showCount", "showFilmstrip", "showViewerStars", "slideshowSecs",
        "i2iStrength", "crefMode", "crefStrength", "crefFidelity", "chargenAccount", "pinFilters", "sendToPC",
        "queueJobCmd", "queueJobMode", "queueJobChar", "mixCardsVersion",
        "viewerEdgeTap", "viewerAutoHideSecs", "viewerChipPose", "viewerChipMix", "viewerChipChar", "viewerChipStyle",
        "viewerQuickTags", "viewerQuickTagKeys", "viewerLabelButtons", "clearSelAfterLabel",
        "viewerAdvanceRate", "viewerAdvanceFav", "viewerAdvanceLabel",
        "gesture_doubleTap", "gesture_swipeUp", "gesture_longPress", "gesture_twoFingerTap", "gesture_tripleTap",
        "order_promptSections", "order_viewerMenu", "order_batchActions", "order_tagGroups",
        "view_bookmarks", "pinned_filters", "recent_searches", "saved_jobs", "job_queue_paths",
    ]
    private static let stampKey = "sync_updatedAt"

    private var lastHash = ""
    private var started = false
    /// True once the laptop copy has been read (restored or found older); nothing is pushed before that.
    private var pulledOK = false
    private var pending: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    private var stamp: Double {
        get { UserDefaults.standard.double(forKey: Self.stampKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.stampKey) }
    }

    // MARK: snapshot

    /// Saved values as plain JSON. Binary values (the Codable lists) travel as base64.
    private func snapshot() -> [String: Any] {
        let d = UserDefaults.standard
        var out: [String: Any] = [:]
        for k in Self.keys {
            guard let v = d.object(forKey: k) else { continue }
            if let data = v as? Data {
                if data.count <= 2_000_000 { out[k] = ["__data": data.base64EncodedString()] }
            } else if v is String || v is NSNumber || v is [String] {
                out[k] = v
            } else if (v is [Any] || v is [String: Any]) && JSONSerialization.isValidJSONObject(v) {
                out[k] = ["__json": v]
            }
        }
        return out
    }

    /// Keys present in a backup from the laptop (a restore must also bring back keys this phone never set).
    private static func restoreKeys(_ data: [String: Any]) -> [String] {
        Array(Set(keys).union(data.keys)).filter { !skip.contains($0) }
    }

    private func hash(_ snap: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: snap, options: [.sortedKeys]) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    private func apply(_ data: [String: Any]) {
        let d = UserDefaults.standard
        for k in Self.restoreKeys(data) {
            guard let v = data[k] else { continue }
            if let wrapped = v as? [String: Any], let b64 = wrapped["__data"] as? String, let raw = Data(base64Encoded: b64) {
                d.set(raw, forKey: k)
            } else if let wrapped = v as? [String: Any], let j = wrapped["__json"] {
                d.set(j, forKey: k)
            } else if v is String || v is NSNumber || v is [String] {
                d.set(v, forKey: k)
            }
        }
        BookmarkStore.shared.reload()
        RecentSearches.shared.reload()
        JobStore.shared.reload()
        JobQueue.shared.reload()
        // these keep their own in-memory copy and would write the old data back on their next save
        AlbumHistory.shared.reload()
        SavedSearchStore.shared.reload()
        LabelUndo.shared.reload()
        LabelRetry.shared.reload()
    }

    private func now() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm:ss"
        return f.string(from: Date())
    }

    // MARK: public

    /// Call once at launch: restore if the laptop copy is newer, then watch for local changes.
    func start() async {
        guard !started else { return }
        started = true
        await pull(force: false)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.changed() }
        }
    }

    /// Runs on every UserDefaults write, so it only (re)starts the 2 s wait; the snapshot is built once,
    /// after the writes have stopped (it used to be built and serialised on the main thread per write).
    private func changed() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            // the laptop copy has not been read yet (server was unreachable at launch): read it first,
            // or a fresh install would overwrite the backup with its empty settings
            if !self.pulledOK { await self.pull(force: false); return }
            guard self.hash(self.snapshot()) != self.lastHash else { return }
            await self.push()
        }
    }

    func push() async {
        let snap = snapshot()
        let h = hash(snap)
        let t = Date().timeIntervalSince1970
        do {
            try await API.postJSON("/appdata", ["app": "mixgallery", "kind": "state", "updatedAt": t, "data": snap])
            lastHash = h
            stamp = t
            status = "Saved to the laptop, " + now()
        } catch {
            status = "Backup failed: " + error.localizedDescription
        }
    }

    func pull(force: Bool) async {
        guard let any = try? await API.getAny("/appdata", ["app": "mixgallery", "kind": "state"]),
              let d = any as? [String: Any], (d["ok"] as? Bool) == true else {
            status = "Laptop backup not reachable"
            lastHash = hash(snapshot())
            return
        }
        pulledOK = true
        let exists = (d["exists"] as? Bool) ?? false
        let remote = (d["updatedAt"] as? Double) ?? (d["updatedAt"] as? NSNumber)?.doubleValue ?? 0
        if exists, let data = d["data"] as? [String: Any], force || remote > stamp {
            apply(data)
            stamp = remote
            lastHash = hash(snapshot())
            status = "Restored from the laptop, " + now()
        } else {
            // nothing newer on the laptop: make sure it has what the phone has
            let local = snapshot()
            lastHash = ""
            if !local.isEmpty { await push() } else { lastHash = hash(local); status = "Nothing to back up yet" }
        }
    }
}
