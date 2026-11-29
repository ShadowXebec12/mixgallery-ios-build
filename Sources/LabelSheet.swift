import UIKit
import SwiftUI

/// Label search used by every label sheet: each word of the query must appear somewhere in the
/// label ("imp tat" finds "impaint needed tattoos"); a word with * is a wildcard ("pov*crotch", "*side").
enum LabelMatch {
    static func matches(_ label: String, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return true }
        let l = label.lowercased()
        for w in q.split(separator: " ") {
            let word = String(w)
            if word.contains("*") {
                // * = any run of characters; the word may sit anywhere in the label
                let pat = word.split(separator: "*", omittingEmptySubsequences: false)
                    .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".*")
                if l.range(of: pat, options: .regularExpression) == nil { return false }
            } else if !l.contains(word) {
                return false
            }
        }
        return true
    }
}

/// The last 5 labels added from the app, newest first (the viewer's "+ Label" dropdown).
enum RecentLabels {
    private static let key = "recentLabels"
    static var list: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func push(_ l: String) { push([l]) }
    /// One apply action: these labels become one history entry (a combo when more than one).
    static func push(_ ls: [String]) {
        guard !ls.isEmpty else { return }
        var cur = list
        for l in ls { cur = [l] + cur.filter { $0 != l } }
        UserDefaults.standard.set(Array(cur.prefix(10)), forKey: key)
        LabelHistory.record(ls)
    }
}

/// Label sheet Recent tab: every label added from the app with its time. A combo is only the
/// labels applied together in one action. Pins are combos (or single labels) kept at the top.
/// The lists are also written on the PC (Temp\dopus_live_label_recent / _combos / _pins .txt) so
/// the DOpus label button can show the same recents.
enum LabelHistory {
    struct Entry: Codable, Hashable {
        var labels: [String]
        var t: Date
    }
    private static let key = "labelHistory", pinKey = "labelPins"
    static var entries: [Entry] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let e = try? JSONDecoder().decode([Entry].self, from: d) else { return [] }
        return e
    }
    static var pins: [[String]] {
        (UserDefaults.standard.array(forKey: pinKey) as? [[String]]) ?? []
    }

    static func record(_ ls: [String]) {
        var e = entries, uniq: [String] = []
        for l in ls where !uniq.contains(l) { uniq.append(l) }
        e.append(Entry(labels: uniq, t: Date()))
        if e.count > 300 { e.removeFirst(e.count - 300) }
        if let d = try? JSONEncoder().encode(e) { UserDefaults.standard.set(d, forKey: key) }
        sync()
    }

    static func isPinned(_ labels: [String]) -> Bool { pins.contains(labels) }

    static func togglePin(_ labels: [String]) {
        var p = pins
        if let i = p.firstIndex(of: labels) { p.remove(at: i) } else { p.insert(labels, at: 0) }
        UserDefaults.standard.set(p, forKey: pinKey)
        sync()
    }

    /// newest first, one row per distinct label set
    static func rows(combos: Bool) -> [Entry] {
        var seen = Set<[String]>(), out: [Entry] = []
        for e in entries.reversed() where (e.labels.count > 1) == combos {
            if seen.insert(e.labels).inserted { out.append(e) }
        }
        return out
    }

    /// The n most recently used single labels, newest first (a combo counts as its labels).
    static func lastUsed(_ n: Int) -> [String] {
        var out: [String] = []
        for e in entries.reversed() {
            for l in e.labels where out.count < n && !out.contains(l) { out.append(l) }
            if out.count >= n { break }
        }
        return out
    }

    /// Send the three lists to the PC for the DOpus button (fire and forget).
    static func sync() {
        let body: [String: Any] = [
            "recent": rows(combos: false).prefix(60).map { $0.labels[0] },
            "combos": rows(combos: true).prefix(40).map { $0.labels.joined(separator: " + ") },
            "pins": pins.map { $0.joined(separator: " + ") },
        ]
        Task { _ = try? await API.postJSON("/label_recent", body) }
    }
}

/// Labels from /labels?counts=1 grouped by label_groups.txt (the canonical grouping): one tab per
/// top group, "Parent / Sub" groups as collapsible subgroups inside their parent's tab. A tab's list
/// holds its own labels plus every subgroup's, so the Filters sheets keep working by tab name.
@MainActor
final class LabelGroups: ObservableObject {
    static let shared = LabelGroups()
    @Published private(set) var tabs: [(String, [String])] = []
    /// tab -> its subgroups (short name, labels) in file order
    @Published private(set) var subs: [String: [(String, [String])]] = [:]
    @Published private(set) var counts: [String: Int] = [:]
    private var loaded = false

    func load() async {
        if loaded { return }
        guard let any = try? await API.getAny("/labels", ["counts": "1"]), let d = any as? [String: Any] else { return }
        let all = (d["all"] as? [String]) ?? []
        var c: [String: Int] = [:]
        for (k, v) in (d["counts"] as? [String: Any]) ?? [:] { c[k] = (v as? NSNumber)?.intValue ?? 0 }
        // only real DOpus labels, spelled as DOpus has them
        var real: [String: String] = [:]
        for l in all { real[l.lowercased()] = l }
        await loadFile()
        var t: [(String, [String])] = [], sb: [String: [(String, [String])]] = [:]
        var used = Set<String>()
        for g in fileOrder {
            let labs = (fileGroups[g] ?? []).compactMap { real[$0.lowercased()] }
            labs.forEach { used.insert($0.lowercased()) }
            let parts = g.components(separatedBy: " / ")
            if parts.count > 1 {
                let parent = parts[0]
                sb[parent, default: []].append((parts.dropFirst().joined(separator: " / "), labs))
                if let i = t.firstIndex(where: { $0.0 == parent }) { t[i].1 += labs } else { t.append((parent, labs)) }
            } else if let i = t.firstIndex(where: { $0.0 == g }) {
                t[i].1 = labs + t[i].1
            } else {
                t.append((g, labs))
            }
        }
        var other = all.filter { !used.contains($0.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // #87: new labels not in label_groups.txt yet go to their column by name
        // ("impaint needed ..." -> Inpaint, "body ..." -> Body) instead of Other
        for l in other {
            guard let g = Self.autoGroup(l), let i = t.firstIndex(where: { $0.0 == g }) else { continue }
            t[i].1.append(l)
            other.removeAll { $0 == l }
        }
        if !other.isEmpty { t.append(("Other", other)) }
        tabs = t
        subs = sb
        counts = c
        loaded = !fileGroups.isEmpty     // grouping file not in yet: try again next open
    }

    /// Refresh button: read /labels and label_groups.txt again.
    func reload() async {
        loaded = false
        fileGroups = [:]
        fileOrder = []
        await load()
    }

    /// labels of a tab that are not in one of its subgroups
    func ownLabels(_ tab: String) -> [String] {
        let inSub = Set((subs[tab] ?? []).flatMap { $0.1 })
        return (tabs.first { $0.0 == tab }?.1 ?? []).filter { !inSub.contains($0) }
    }

    // MARK: canonical grouping file (label_groups.txt)

    /// group names in file order, and each group's labels in file order
    @Published private(set) var fileOrder: [String] = []
    @Published private(set) var fileGroups: [String: [String]] = [:]
    private var groupOf: [String: String] = [:]      // lowercased label -> group name
    private var loading = false

    /// Viewer chip groups in display order (each with its own color)
    private static let chipGroups: [(prefix: String, color: UIColor)] = [
        ("Pose", UIColor(red: 0.05, green: 0.27, blue: 0.49, alpha: 0.95)),             // blue
        ("Secondary pose", UIColor(red: 0.24, green: 0.20, blue: 0.54, alpha: 0.95)),   // purple (+ subgroups)
        ("Framing", UIColor(red: 0.03, green: 0.31, blue: 0.25, alpha: 0.95)),          // teal
        ("Model / Request type", UIColor(red: 0.39, green: 0.22, blue: 0.02, alpha: 0.95)),   // amber
        ("Model / Cross model gen", UIColor(red: 0.44, green: 0.17, blue: 0.07, alpha: 0.95)), // coral
        ("Model", UIColor(red: 0.27, green: 0.27, blue: 0.25, alpha: 0.95)),            // gray
    ]

    /// label_groups.txt from the PC (GET /label_groups), once
    func loadFile() async {
        if !fileGroups.isEmpty || loading { return }
        loading = true
        defer { loading = false }
        struct G: Decodable { let name: String; let labels: [String] }
        guard let list = try? await API.get([G].self, "/label_groups") else { return }
        fileOrder = list.map { $0.name }
        fileGroups = Dictionary(list.map { ($0.name, $0.labels) }, uniquingKeysWith: { a, _ in a })
        var m: [String: String] = [:]
        for g in list { for l in g.labels where m[l.lowercased()] == nil { m[l.lowercased()] = g.name } }
        groupOf = m
    }

    func group(of label: String) -> String? {
        if let g = groupOf[label.lowercased()] { return g }
        if let g = Self.autoGroup(label), fileGroups[g] != nil { return g }   // #87: new labels by name
        return nil
    }

    /// #87: column of a label that label_groups.txt does not list yet, from its name.
    static func autoGroup(_ label: String) -> String? {
        let l = label.lowercased().trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("impaint needed") || l.hasPrefix("inpaint needed") { return "Inpaint" }
        if l.hasPrefix("body") { return "Body" }
        return nil
    }

    /// Pose / Framing / Secondary pose (subgroups included), from label_groups.txt
    func isPose(_ label: String) -> Bool {
        let g = (group(of: label) ?? "").components(separatedBy: " / ")[0]
        return g == "Pose" || g == "Framing" || g == "Secondary pose"
    }

    /// the chip group a label belongs to (most specific match: "Model / Request type" before "Model")
    private func chipIndex(_ label: String) -> Int? {
        guard let g = group(of: label) else { return nil }
        if let i = Self.chipGroups.firstIndex(where: { $0.prefix == g }) { return i }
        return Self.chipGroups.firstIndex(where: { g.hasPrefix($0.prefix + " / ") })
    }

    /// sort key for viewer chips: group order, then the label's order inside its group
    func chipRank(_ label: String) -> Int? {
        guard let i = chipIndex(label), let g = group(of: label) else { return nil }
        let pos = fileGroups[g]?.firstIndex(where: { $0.lowercased() == label.lowercased() }) ?? 0
        return i * 1000 + min(pos, 999)
    }

    func chipColor(_ label: String) -> UIColor? {
        chipIndex(label).map { Self.chipGroups[$0].color }
    }

    /// Every "impaint needed ..." style label (Filters: exclude all inpaint needed, border rules).
    var inpaintNeeded: [String] {
        (tabs.first { $0.0 == "Inpaint" }?.1 ?? []).filter { $0.lowercased().contains("impaint needed") }
    }
}

/// "+ Label > More...": Recent tab first, then every label in its label_groups tab (subgroups
/// collapsible, open when a label in them is on), search across all, tap to stage, Save applies.
struct TabbedLabelSheet: View {
    let current: Set<String>
    /// label -> how many of the target images have it (any image, not only all of them); feeds Swap pose
    let have: [String: Int]
    let onSave: (_ adds: [String], _ removes: [String]) -> Void
    /// Grid label sheet: Undo the last label action (the grid puts the images back, selected)
    var onUndo: (() -> Void)? = nil
    @ObservedObject private var groups = LabelGroups.shared
    @ObservedObject private var undo = LabelUndo.shared
    @State private var saveComboThenApply = false
    @State private var tab = "Recent"
    @State private var query = ""
    @State private var staged: Set<String> = []
    @State private var openSubs: Set<String> = []
    @State private var pinTick = 0
    @State private var allRecentCombos = false
    @State private var newGroupLabels: [String]?
    @State private var newGroupName = ""
    @State private var badgeFor: String?
    @State private var badgeText = ""
    @State private var showCombos = false
    @State private var saveComboName = ""
    @State private var askComboName = false
    /// Swap pose: pick a new pose and choose which of the images' current pose labels go.
    /// Current ones start kept; tap = mark for removal.
    @State private var swapMode = false
    @State private var swapRemove: Set<String> = []
    @State private var orderTick = 0
    @ObservedObject private var combos = ComboStore.shared
    @Environment(\.dismiss) private var dismiss

    init(current: Set<String>, have: [String: Int] = [:], onUndo: (() -> Void)? = nil,
         onSave: @escaping (_ adds: [String], _ removes: [String]) -> Void) {
        self.current = current
        self.have = have.isEmpty ? Dictionary(current.map { ($0, 0) }, uniquingKeysWith: { a, _ in a }) : have
        self.onUndo = onUndo
        self.onSave = onSave
        _staged = State(initialValue: current)
    }

    private var changes: Int { staged.symmetricDifference(current).count + (swapMode ? swapRemove.subtracting(current.subtracting(staged)).count : 0) }

    private func isPoseLabel(_ l: String) -> Bool {
        let g = (groups.group(of: l) ?? "").components(separatedBy: " / ")[0]
        return g == "Pose" || g == "Framing" || g == "Secondary pose"
    }

    /// the target images' pose / framing / secondary pose labels, Pose group first
    private var currentPoses: [String] {
        have.keys.filter(isPoseLabel).sorted {
            (groups.chipRank($0) ?? Int.max, $0) < (groups.chipRank($1) ?? Int.max, $1)
        }
    }

    /// #93: every label on the target images for Swap (pose ones first), not only pose labels
    private var currentLabels: [String] {
        have.keys.sorted {
            (isPoseLabel($0) ? 0 : 1, groups.chipRank($0) ?? Int.max, $0) < (isPoseLabel($1) ? 0 : 1, groups.chipRank($1) ?? Int.max, $1)
        }
    }

    private var swapSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(currentLabels.isEmpty ? "No labels on these images" : "Tap to choose which to remove")
                .font(.caption).foregroundColor(.secondary)
                .padding(.horizontal, 12)
            WrapLayout(spacing: 6) {
                ForEach(currentLabels, id: \.self) { l in
                    let gone = swapRemove.contains(l)
                    let n = have[l] ?? 0
                    Button {
                        if gone { swapRemove.remove(l) } else { swapRemove.insert(l) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(n > 0 ? "\(l) · \(n)" : l).strikethrough(gone)
                            Image(systemName: gone ? "xmark" : "checkmark").font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(gone ? Color.red.opacity(0.28) : Color.white.opacity(0.12), in: Capsule())
                        .foregroundColor(gone ? Color(red: 1, green: 0.55, blue: 0.55) : .white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("labelsheet-swap-" + l)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Mode", selection: $swapMode) {
                    Text("Add").tag(false)
                    Text("Swap").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .accessibilityIdentifier("labelsheet-mode")
                .onChange(of: swapMode) { on in
                    // #84: Swap opens on Recent so pinned / recent combos are right there
                    if on { tab = "Recent" } else { swapRemove = [] }
                }
                if swapMode { swapSection }
                undoRow
                LabelSearchBar(text: $query, prompt: "Search all labels")
                // #87: the columns stay on screen while searching (a tapped column narrows the search to it)
                Group {
                    // all tabs on screen, wrapping onto a second row
                    WrapLayout(spacing: 6) {
                        ForEach(["Recent"] + groups.tabs.map { $0.0 }, id: \.self) { t in
                            Button(t) { tab = t }
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .background(tab == t ? Color.blue : Color.white.opacity(0.12), in: Capsule())
                                .foregroundColor(.white)
                                .accessibilityIdentifier("labelsheet-tab-" + t)
                        }
                    }
                    .padding(.horizontal, 12)
                    if query.isEmpty { comboRow }
                }
                ScrollView {
                    onThisFile
                    if query.hasPrefix("#") {
                        // #106: "#ass pinup" = every Pose / Framing / Secondary combo used in that album
                        albumCombosSection
                    } else if !query.isEmpty {
                        if tab == "Recent" { searchCombos }
                        // hits grouped under their column, each label once (first column wins)
                        let cols = groups.tabs.filter { tab == "Recent" || $0.0 == tab }
                        let byCol: [(String, [String])] = cols.reduce(into: [(String, [String])]()) { acc, c in
                            let seen = Set(acc.flatMap { $0.1 })
                            let h = c.1.filter { !seen.contains($0) && LabelMatch.matches($0, query) }
                            if !h.isEmpty { acc.append((c.0, h)) }
                        }
                        ForEach(byCol, id: \.0) { c in
                            header(c.0)
                            chips(c.1)
                        }
                    } else if tab == "Recent" {
                        recent
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            chips(groups.ownLabels(tab), orderKey: tab)
                            ForEach(groups.subs[tab] ?? [], id: \.0) { sg in
                                subgroup(tab + "/" + sg.0, sg.0, sg.1)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Clear: drop the picks made in this sheet (the image's own labels are not touched)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { staged = current; swapRemove = [] }
                        .disabled(changes == 0)
                        .accessibilityIdentifier("labelsheet-clear")
                }
                ToolbarItem(placement: .confirmationAction) {
                    // tap = apply; hold = save the labels as a combo first, then apply
                    Menu {
                        Button {
                            saveComboName = ""
                            saveComboThenApply = true
                        } label: { Label("Save as combo, then apply", systemImage: "square.stack.3d.up.badge.plus") }
                        .accessibilityIdentifier("labelsheet-save-combo-apply")
                    } label: {
                        Text((swapMode ? "Swap" : "Save") + (changes == 0 ? "" : " (\(changes))"))
                            .fontWeight(.semibold)
                    } primaryAction: {
                        applyAndClose()
                    }
                    .disabled(changes == 0)
                    .accessibilityIdentifier("labelsheet-save")
                }
            }
        }
        .task {
            await groups.load()
            await combos.load()
        }
        .sheet(isPresented: $showCombos) {
            ComboSheet { labels in applyCombo(labels, toggle: false) }
        }
        .alert("Grid badge", isPresented: Binding(get: { badgeFor != nil }, set: { if !$0 { badgeFor = nil } })) {
            TextField("1 to 3 letters, empty = none", text: $badgeText)
            Button("Save") { if let l = badgeFor { Prefs.setLabelBadge(l, badgeText) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(badgeFor ?? "") }
        .alert("New combo group", isPresented: Binding(get: { newGroupLabels != nil }, set: { if !$0 { newGroupLabels = nil } })) {
            TextField("Group name", text: $newGroupName)
            Button("Save") {
                let g = newGroupName.trimmingCharacters(in: .whitespaces)
                if let ls = newGroupLabels, !g.isEmpty {
                    combos.addGroup(g)
                    combos.add(name: "", labels: ls, group: g)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text((newGroupLabels ?? []).joined(separator: " + ")) }
        .alert("Save as combo", isPresented: $askComboName) {
            TextField("Name (optional)", text: $saveComboName)
            Button("Save") {
                let n = saveComboName, ls = comboPicks
                Task { await combos.addSmart(name: n, labels: ls) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(comboPicks.joined(separator: " + ")) }
        .alert("Save as combo, then apply", isPresented: $saveComboThenApply) {
            TextField("Name (optional)", text: $saveComboName)
            Button("Save and apply") {
                let n = saveComboName, ls = comboPicks
                Task { await combos.addSmart(name: n, labels: ls) }
                applyAndClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(comboPicks.joined(separator: " + ") + "\nPose combos go to their pose folder.") }
    }

    private func applyAndClose() {
        let adds = staged.subtracting(current).sorted()
        let removes = current.subtracting(staged).union(swapMode ? swapRemove : []).sorted()
        onSave(adds, removes)
        dismiss()
    }

    /// Grid only: undo the last label action; the grid puts those images back and selects them.
    @ViewBuilder
    private var undoRow: some View {
        if let onUndo = onUndo, !undo.lastAction.isEmpty {
            let ops = undo.lastAction
            let n = Set(ops.flatMap { $0.paths }).count
            let ls = ops.flatMap { $0.labels }
            Button {
                dismiss()
                onUndo()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward")
                    Text("Undo " + (ops.allSatisfy { $0.op == "add" } ? "" : "change ") + ls.joined(separator: " + ") + " (\(n))")
                        .lineLimit(1)
                    Spacer()
                }
                .font(.footnote.weight(.semibold))
                .foregroundColor(.orange)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("labelsheet-undo")
        }
    }

    // MARK: #106 "#album" search: pose combos used in one album

    @State private var comboVer = "45"
    @State private var comboAlbums: [String] = []
    @State private var albumCombos: [[String]] = []
    @State private var albumComboCounts: [[String]: Int] = [:]
    @State private var albumSingles: [String] = []
    @State private var albumComboNote = ""

    private var albumQuery: String { String(query.dropFirst()).trimmingCharacters(in: .whitespaces) }

    private var albumMatch: String? {
        let q = albumQuery.lowercased()
        guard !q.isEmpty else { return nil }
        return comboAlbums.first { $0.lowercased() == q }
    }

    @ViewBuilder
    private var albumCombosSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Version", selection: $comboVer) {
                Text("v4.5").tag("45"); Text("V5").tag("v5"); Text("V3").tag("v3")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            if let a = albumMatch {
                header("Pose combos in \(a) (\(albumCombos.count))")
                if !albumComboNote.isEmpty {
                    Text(albumComboNote).font(.caption).foregroundColor(.secondary).padding(.horizontal, 12)
                }
                ForEach(albumCombos, id: \.self) { ls in
                    HStack(spacing: 0) {
                        recentRow(ls, nil)
                        Text((albumComboCounts[ls] ?? 0).formatted()).font(.caption).foregroundColor(.secondary)
                            .padding(.trailing, 12)
                    }
                }
                if !albumSingles.isEmpty {
                    header("Pose labels in \(a)")
                    chips(albumSingles)
                }
            } else {
                // album suggestions while typing "#..."
                let q = albumQuery.lowercased()
                let hits = comboAlbums.filter { q.isEmpty || $0.lowercased().contains(q) }
                header(hits.isEmpty ? "No album matches" : "Albums")
                WrapLayout(spacing: 6) {
                    ForEach(hits, id: \.self) { a in
                        Button("#" + a) { query = "#" + a }
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .foregroundColor(.white)
                            .accessibilityIdentifier("labelsheet-album-" + a)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .task(id: comboVer) {
            guard let d = try? await API.getAny("/pose_combo_albums", ["ver": comboVer]) as? [String: Any] else { return }
            comboAlbums = d["albums"] as? [String] ?? []
        }
        .task(id: (albumMatch ?? "") + "|" + comboVer) { await loadAlbumCombos() }
    }

    private func loadAlbumCombos() async {
        guard let a = albumMatch else { albumCombos = []; albumSingles = []; return }
        do {
            let any = try await API.getAny("/pose_combos", ["ver": comboVer, "album": a])
            let d = any as? [String: Any] ?? [:]
            var list: [[String]] = [], counts: [[String]: Int] = [:]
            for c in d["combos"] as? [[String: Any]] ?? [] {
                let ls = c["labels"] as? [String] ?? []
                if ls.isEmpty { continue }
                list.append(ls)
                counts[ls] = c["count"] as? Int ?? 0
            }
            albumCombos = list
            albumComboCounts = counts
            albumSingles = (d["labels"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
            albumComboNote = list.isEmpty ? "No image in this album has two or more pose labels." : ""
        } catch { albumComboNote = error.localizedDescription }
    }

    /// Search: saved combos, pins and recent combos whose name or labels match, under a Combos header.
    private var searchComboList: [[String]] {
        let q = query
        var seen = Set<[String]>(), out: [[String]] = []
        let pool = combos.combos.map { $0.labels } + LabelHistory.pins.filter { $0.count > 1 }
            + LabelHistory.rows(combos: true).map { $0.labels }
        let names = Dictionary(combos.combos.map { ($0.labels, $0.name) }, uniquingKeysWith: { a, _ in a })
        for ls in pool where !seen.contains(ls) {
            let hit = ls.contains { LabelMatch.matches($0, q) } || LabelMatch.matches(ls.joined(separator: " "), q)
                || (names[ls].map { LabelMatch.matches($0, q) } ?? false)
            if hit { seen.insert(ls); out.append(ls) }
            if out.count >= 12 { break }
        }
        return out
    }

    @ViewBuilder
    private var searchCombos: some View {
        let list = searchComboList
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                header("Combos")
                ForEach(list, id: \.self) { ls in recentRow(ls, nil) }
            }
            .padding(.bottom, 4)
        }
    }

    /// Stage a combo (toggle = it is fully on, so take it off). In Swap pose mode a combo
    /// swaps: the images' pose labels that are not in the combo get marked for removal (#84).
    private func applyCombo(_ labels: [String], toggle: Bool) {
        if toggle {
            labels.forEach { staged.remove($0) }
            if swapMode { swapRemove = [] }
            return
        }
        labels.forEach { staged.insert($0) }
        if swapMode && labels.contains(where: isPoseLabel) {
            let keep = Set(labels)
            swapRemove = Set(currentPoses.filter { !keep.contains($0) })
        }
    }

    /// #84: the labels already on this file, at the top of the sheet; tap = take it off
    @ViewBuilder
    private var onThisFile: some View {
        if !current.isEmpty && !swapMode && query.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                header("Already on")
                chips(current.sorted {
                    (groups.chipRank($0) ?? Int.max, $0) < (groups.chipRank($1) ?? Int.max, $1)
                })
            }
            .padding(.bottom, 4)
        }
    }

    /// labels a new combo is made of: the ones picked in this sheet, else everything on
    private var comboPicks: [String] {
        let adds = staged.subtracting(current)
        return (adds.isEmpty ? staged : adds).sorted()
    }

    /// Combos: the first three saved ones, More (opens every combo, grouped), Save picks as combo.
    private var comboRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Combos").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                ForEach(combos.combos.prefix(3)) { c in
                    let allOn = c.labels.allSatisfy { staged.contains($0) }
                    Button {
                        applyCombo(c.labels, toggle: allOn)
                    } label: {
                        Text(c.name).font(.footnote.weight(.medium)).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(allOn ? Color.blue : Color.blue.opacity(0.25), in: Capsule())
                            .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("labelsheet-combo-" + c.name)
                }
                Button("More (\(combos.combos.count))") { showCombos = true }
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("labelsheet-combos-more")
                if !staged.isEmpty {
                    Button { saveComboName = ""; askComboName = true } label: {
                        Label("Save as combo", systemImage: "plus.circle")
                    }
                    .font(.footnote)
                    .accessibilityIdentifier("labelsheet-combo-save")
                }
            }
            .padding(.horizontal, 12)
        }
    }

    /// `orderKey` (a tab or "tab/subgroup"): the chips show in the order saved for it and can be
    /// reordered by dragging one onto another (#85). nil (search results, Already on): fixed order.
    private func chips(_ list: [String], orderKey: String? = nil) -> some View {
        let _ = orderTick
        let shown = orderKey.map { LabelOrder.apply(list, $0) } ?? list
        return WrapLayout(spacing: 6) {
            ForEach(shown, id: \.self) { l in
                if let k = orderKey {
                    chipButton(l)
                        .draggable(l)
                        .dropDestination(for: String.self) { items, _ in
                            guard let from = items.first, from != l, shown.contains(from) else { return false }
                            LabelOrder.move(from, onto: l, in: shown, key: k)
                            orderTick += 1
                            return true
                        }
                } else {
                    chipButton(l)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func chipButton(_ l: String) -> some View {
        let on = staged.contains(l)
        return Button {
            if on { staged.remove(l) } else { staged.insert(l) }
        } label: {
            Text(on ? l + " ✓" : l)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(on ? Color.blue : Color.white.opacity(0.12), in: Capsule())
                .foregroundColor(.white)
        }
        .buttonStyle(.plain)
        .contextMenu {
            // style labels: a little badge over grid tiles instead of a name (#81, like HashPhotos' "P")
            // #84: any label can have a badge (colors: Settings > Label badges)
            Button {
                badgeText = Prefs.labelBadges[l.lowercased()] ?? ""
                badgeFor = l
            } label: { Label("Set grid badge...", systemImage: "character.square") }
        }
        .accessibilityIdentifier("labelsheet-" + l)
    }

    /// collapsible subgroup; opens by itself when one of its labels is on
    private func subgroup(_ key: String, _ title: String, _ list: [String]) -> some View {
        let anyOn = list.contains { staged.contains($0) }
        let isOpen = openSubs.contains(key) || anyOn
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if openSubs.contains(key) { openSubs.remove(key) } else { openSubs.insert(key) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption.weight(.bold))
                    Text(title).font(.subheadline.weight(.semibold))
                    Text("\(list.count)").font(.caption).foregroundColor(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .accessibilityIdentifier("labelsheet-sub-" + title)
            if isOpen { chips(list, orderKey: key) }
        }
    }

    // MARK: Recent tab: pins, recent combos, then single labels; newest first

    private var recent: some View {
        let _ = pinTick
        let pins = LabelHistory.pins
        let combos = LabelHistory.rows(combos: true).filter { !pins.contains($0.labels) }
        let lastUsed = LabelHistory.lastUsed(2)
        let singles = LabelHistory.rows(combos: false).filter { !pins.contains($0.labels) && !lastUsed.contains($0.labels[0]) }
        return VStack(alignment: .leading, spacing: 4) {
            if pins.isEmpty && combos.isEmpty && singles.isEmpty && lastUsed.isEmpty {
                Text("Labels you add show up here.").font(.footnote).foregroundColor(.secondary).padding(12)
            }
            if !lastUsed.isEmpty { header("Last used") }
            ForEach(lastUsed, id: \.self) { l in recentRow([l], nil) }
            if !pins.isEmpty { header("Pinned") }
            ForEach(pins, id: \.self) { p in recentRow(p, nil) }
            if !combos.isEmpty { header("Recent combos") }
            ForEach(combos.prefix(allRecentCombos ? 30 : 5), id: \.self) { e in recentRow(e.labels, e.t) }
            if combos.count > 5 && !allRecentCombos {
                Button("More (\(min(combos.count, 30) - 5))") { allRecentCombos = true }
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .accessibilityIdentifier("labelsheet-recent-combos-more")
            }
            if !singles.isEmpty { header("Recent labels") }
            ForEach(singles.prefix(60), id: \.self) { e in recentRow(e.labels, e.t) }
            Button { LabelHistory.sync() } label: {
                Label("Send to DOpus button", systemImage: "arrow.up.forward.app")
            }
            .font(.footnote)
            .padding(12)
            .accessibilityIdentifier("labelsheet-send-dopus")
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            .padding(.horizontal, 12).padding(.top, 8)
    }

    private static let ago: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    /// tap = stage all its labels; hold = pin / unpin
    private func recentRow(_ labels: [String], _ t: Date?) -> some View {
        let allOn = labels.allSatisfy { staged.contains($0) }
        return Button {
            applyCombo(labels, toggle: allOn)
        } label: {
            HStack(spacing: 8) {
                if LabelHistory.isPinned(labels) { Image(systemName: "pin.fill").font(.caption).foregroundColor(.orange) }
                Text(labels.joined(separator: " + ")).lineLimit(2)
                Spacer()
                if let t = t { Text(Self.ago.localizedString(for: t, relativeTo: Date())).font(.caption).foregroundColor(.secondary) }
                if allOn { Image(systemName: "checkmark").foregroundColor(.blue) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(allOn ? Color.blue.opacity(0.18) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { LabelHistory.togglePin(labels); pinTick += 1 } label: {
                Label(LabelHistory.isPinned(labels) ? "Unpin" : "Pin", systemImage: "pin")
            }
            // keep this combo for good in one of the saved combo groups
            Menu {
                Button("Ungrouped") { combos.add(name: "", labels: labels) }
                ForEach(combos.groups, id: \.self) { g in
                    Button(g) { combos.add(name: "", labels: labels, group: g) }
                }
                Button {
                    newGroupLabels = labels
                    newGroupName = ""
                } label: { Label("New group...", systemImage: "folder.badge.plus") }
            } label: { Label("Save to combo group", systemImage: "square.stack.3d.up") }
        }
        .accessibilityIdentifier("labelsheet-recent-" + labels.joined(separator: "+"))
    }
}

/// #85: the user's own order of the labels in a label sheet tab or subgroup (drag one chip onto
/// another). Kept on the phone only; label_groups.txt is not changed. Labels added to a group later
/// show after the saved ones.
enum LabelOrder {
    private static let key = "labelSheetOrder"

    private static var all: [String: [String]] {
        get { (UserDefaults.standard.dictionary(forKey: key) as? [String: [String]]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func apply(_ list: [String], _ k: String) -> [String] {
        guard let saved = all[k], !saved.isEmpty else { return list }
        let have = Set(list)
        let first = saved.filter { have.contains($0) }
        let known = Set(first)
        return first + list.filter { !known.contains($0) }
    }

    /// dragged forward: lands after the chip it was dropped on; dragged back: before it
    static func move(_ from: String, onto to: String, in list: [String], key k: String) {
        var l = list
        guard let i = l.firstIndex(of: from), let j = l.firstIndex(of: to), i != j else { return }
        l.remove(at: i)
        l.insert(from, at: j)
        var a = all
        a[k] = l
        all = a
    }
}

/// Simple wrapping layout for chips (iOS 16 Layout).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

/// Search field for the label sheets: magnifier, text, clear X. Unlike .searchable it has no Cancel
/// button next to it (#74 item 16, #79).
struct LabelSearchBar: View {
    @Binding var text: String
    var prompt: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
    }
}
