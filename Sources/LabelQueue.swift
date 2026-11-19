import Foundation

/// One label change that can be undone or retried.
struct LabelOp: Codable, Equatable {
    var paths: [String]
    var labels: [String]
    var op: String          // "add" | "remove"
    /// ops of one apply action (a label sheet Save, a combo) share this id and are undone together
    var batch: String? = nil
}

// MARK: - Undo (last 30 label changes, 10 s "Undo" pill after each)

@MainActor
final class LabelUndo: ObservableObject {
    static let shared = LabelUndo()
    private static let key = "labelUndo"
    @Published private(set) var stack: [LabelOp] = []
    /// Set for 10 s after a change, drives the grid's "Labeled N · Undo" pill.
    @Published private(set) var pill: LabelOp?
    private var pillTask: Task<Void, Never>?

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let s = try? JSONDecoder().decode([LabelOp].self, from: d) { stack = s }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(stack) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    func record(paths: [String], labels: [String], op: String, batch: String? = nil) {
        guard !paths.isEmpty, !labels.isEmpty else { return }
        let o = LabelOp(paths: paths, labels: labels, op: op, batch: batch)
        stack.append(o)
        if stack.count > 30 { stack.removeFirst(stack.count - 30) }
        save()
        pill = o
        pillTask?.cancel()
        pillTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.pill = nil }
        }
    }

    /// The newest apply action (every op sharing its batch id), newest op first.
    var lastAction: [LabelOp] {
        guard let last = stack.last else { return [] }
        guard let b = last.batch else { return [last] }
        return Array(stack.reversed().prefix { $0.batch == b })
    }

    /// Undo the newest change: the inverse op through /label_batch. Returns a toast text.
    func undoLast() async -> String { await undoAction().msg }

    /// Undo the newest apply action (all its labels at once). `ops` = what was undone (the grid
    /// puts those images back and selects them).
    func undoAction() async -> (msg: String, ops: [LabelOp]) {
        let ops = lastAction
        guard !ops.isEmpty else { return ("Nothing to undo", []) }
        stack.removeLast(ops.count)
        save()
        pill = nil
        var failed = false
        for o in ops {
            let inverse = o.op == "add" ? "remove" : "add"
            do {
                try await API.postJSON("/label_batch", ["paths": o.paths, "labels": o.labels, "op": inverse])
                if inverse == "remove" {
                    NotificationCenter.default.post(name: .labelsUndone, object: nil, userInfo: ["paths": o.paths])
                }
            } catch {
                LabelRetry.shared.enqueue(paths: o.paths, labels: o.labels, op: inverse, error: error)
                failed = true
            }
        }
        if failed { return ("Undo failed, will retry", ops) }
        let adds = ops.filter { $0.op == "add" }.flatMap { $0.labels }
        let rems = ops.filter { $0.op != "add" }.flatMap { $0.labels }
        var parts: [String] = []
        if !adds.isEmpty { parts.append("adding " + adds.joined(separator: ", ")) }
        if !rems.isEmpty { parts.append("removing " + rems.joined(separator: ", ")) }
        return ("Undid " + parts.joined(separator: " and "), ops)
    }
}

extension Notification.Name {
    static let labelsUndone = Notification.Name("labelsUndone")
    /// userInfo["paths"]: images that just got a star rating (Unlabeled "Unrated" view drops them).
    static let imagesRated = Notification.Name("imagesRated")
}

// MARK: - Retry queue (failed label changes are kept and retried in the background)

@MainActor
final class LabelRetry: ObservableObject {
    static let shared = LabelRetry()
    private static let key = "labelRetry"

    struct Item: Codable {
        var op: LabelOp
        var tries: Int
        var next: Date
        var stuck: Bool
    }

    @Published private(set) var items: [Item] = []
    private var timer: Timer?
    private var busy = false
    private static let backoffMin: [Double] = [1, 2, 5, 10, 30]

    var waiting: Int { items.filter { !$0.stuck }.count }
    var stuck: Int { items.filter { $0.stuck }.count }

    init() {
        reload()
        startTimer()
    }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let s = try? JSONDecoder().decode([Item].self, from: d) { items = s }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    private func startTimer() {
        guard timer == nil else { return }
        // one tick every 20 s; does nothing when the queue is empty
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick(force: false) }
        }
    }

    func enqueue(paths: [String], labels: [String], op: String, error: Error) {
        // the server said the request itself is bad (gone file, bad label): retrying cannot help
        if Self.isPermanent(error) {
            ClientLog.log("label", "dropped \(op) \(labels) on \(paths.count) image(s): \(error.localizedDescription)")
            return
        }
        // a newer change of the same image + label replaces the older one
        let o = LabelOp(paths: paths, labels: labels, op: op)
        items.removeAll { $0.op.paths == paths && $0.op.labels == labels }
        if items.count >= 200 { items.removeFirst() }
        items.append(Item(op: o, tries: 0, next: Date().addingTimeInterval(60), stuck: false))
        save()
        ClientLog.log("label", "queued \(op) \(labels) on \(paths.count) image(s): \(error.localizedDescription)")
    }

    /// "Discard" on the stuck banner: drop the changes that gave up after 6 tries. Waiting ones stay.
    func discardStuck() {
        let gone = items.filter { $0.stuck }
        guard !gone.isEmpty else { return }
        for it in gone {
            ClientLog.log("label", "discarded stuck \(it.op.op) \(it.op.labels) on \(it.op.paths.count) image(s)")
        }
        items.removeAll { $0.stuck }
        save()
    }

    /// The server answered and said no (ok:false, bad label, gone file): retrying cannot help.
    static func isPermanent(_ error: Error) -> Bool {
        if case APIError.http(let code, _) = error, code == 200 || code == 400 || code == 404 { return true }
        return false
    }

    /// #87: changes the server already has (a timed-out request that DOpus applied anyway) leave the
    /// queue: one /imglabels_batch call for every queued image. Runs before each retry, so stuck ones
    /// that were really applied clear themselves. Returns false when the server could not be asked.
    @discardableResult
    func dropApplied() async -> Bool {
        let paths = Array(Set(items.flatMap { $0.op.paths }))
        guard !paths.isEmpty,
              let d = try? await API.postJSON("/imglabels_batch", ["paths": paths], timeout: 30),
              let have = d["labels"] as? [String: [String]] else { return false }
        let before = items.count
        items.removeAll { it in
            it.op.paths.allSatisfy { p in
                guard let now = have[p] else { return false }     // queued while we asked: keep
                let on = Set(now.map { $0.lowercased() })
                return it.op.labels.allSatisfy { on.contains($0.lowercased()) == (it.op.op == "add") }
            }
        }
        if items.count != before {
            ClientLog.log("label", "retry queue: \(before - items.count) change(s) were already on the server, cleared")
            save()
        }
        return true
    }

    /// Send one due item (or every stuck one when forced from the pill).
    func tick(force: Bool) async {
        guard !busy, !items.isEmpty else { return }
        busy = true
        defer { busy = false }
        if force { for i in items.indices { items[i].stuck = false; items[i].next = .distantPast } }
        let due = items.contains { !$0.stuck && $0.next <= Date() }
        // stuck ones are re-checked too (each tick), so a pill for changes that did land goes away
        guard due || items.contains(where: { $0.stuck }) else { return }
        await dropApplied()
        guard let i = items.firstIndex(where: { !$0.stuck && $0.next <= Date() }) else { return }
        let it = items[i]
        do {
            // the server answered: images it refused (too-long path, gone file) cannot be helped by a retry.
            // 200 s: the server waits up to 150 s for DOpus; the old 60 s gave up while DOpus was still
            // applying, so a retry that worked was counted as failed and ended up "stuck" (#87)
            let d = try await API.postJSONLoose("/label_batch", ["paths": it.op.paths, "labels": it.op.labels, "op": it.op.op],
                                                timeout: 200)
            if let n = d["failed"] as? Int, n > 0 {
                ClientLog.log("label", "retry \(it.op.op) \(it.op.labels): \(n) of \(it.op.paths.count) refused by the server")
            }
            items.removeAll { $0.op == it.op }
        } catch {
            guard let j = items.firstIndex(where: { $0.op == it.op }) else { return }
            if Self.isPermanent(error) {
                ClientLog.log("label", "dropped \(it.op.op) \(it.op.labels): \(error.localizedDescription)")
                items.remove(at: j)
                save()
                return
            }
            items[j].tries += 1
            if items[j].tries >= 6 {
                items[j].stuck = true
            } else {
                let m = Self.backoffMin[min(items[j].tries - 1, Self.backoffMin.count - 1)]
                items[j].next = Date().addingTimeInterval(m * 60)
            }
        }
        save()
    }
}

// MARK: - Client error log (errors reach gallery_errors.log on the PC, issue #62)

enum ClientLog {
    private static var buffer: [[String: String]] = []
    private static var sentThisMinute = 0
    private static var minuteStart = Date()
    private static var flushScheduled = false
    private static let lock = NSLock()

    /// Batched (3 s), capped at 30 lines a minute so a loop of errors can't flood the PC.
    static func log(_ kind: String, _ msg: String, where w: String = "ios") {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(minuteStart) > 60 { minuteStart = Date(); sentThisMinute = 0 }
        guard sentThisMinute < 30 else { return }
        sentThisMinute += 1
        buffer.append(["kind": kind, "msg": String(msg.prefix(600)), "where": w])
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { flush() }
    }

    /// Toasts that read like a failure are logged too.
    static func logIfError(_ toast: String, where w: String) {
        let t = toast.lowercased()
        if ["fail", "error", "unreachable", "could not", "couldn't", "http "].contains(where: { t.contains($0) }) {
            log("toast", toast, where: w)
        }
    }

    private static func flush() {
        lock.lock()
        let items = buffer
        buffer = []
        flushScheduled = false
        lock.unlock()
        guard !items.isEmpty, let u = API.url("/client_log") else { return }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["items": items])
        r.timeoutInterval = 10
        URLSession.shared.dataTask(with: r).resume()
    }
}
