import SwiftUI
import Photos

// MARK: - Char-gen control commands (forwarded by the gallery server's /chargen route)

enum Chargen {
    /// Returns the raw response dictionary. Throws when the server or the char gen reports failure.
    @discardableResult
    static func send(_ cmd: String, _ args: [String: Any] = [:], account: String? = nil) async throws -> [String: Any] {
        var body: [String: Any] = ["cmd": cmd, "args": args]
        // an explicit account always goes along (also "default" = v4.5); otherwise Settings decides
        if let a = account { body["account"] = a } else if Prefs.account != "default" { body["account"] = Prefs.account }
        return try await API.postJSON("/chargen", body, timeout: 120)
    }

    static func registerCref(path: String) async throws -> String {
        let d = try await send("charref", ["path": path, "mode": GenDefaults.crefMode])
        let who = (d["char"] as? String) ?? ""
        return who.isEmpty ? "Char ref registered" : "Char ref registered for " + who
    }

    static func registerVibe(path: String) async throws -> String {
        try await send("vibe_register", ["path": path])
        return "Vibe registered"
    }
}

// MARK: - Saving the original file to Photos

enum PhotoSaver {
    static func save(path: String) async throws {
        guard let u = API.urlItems("/img", [("p", path), ("dl", "1")]) else { throw APIError.noServer }
        let (data, _) = try await URLSession.shared.data(from: u)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw APIError.http(0, "Photos access was not allowed")
        }
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            // keep the real filename in Photos, not a generic IMG_xxxx (#74 item 7)
            let opts = PHAssetResourceCreationOptions()
            let name = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
            if !name.isEmpty { opts.originalFilename = name }
            req.addResource(with: .photo, data: data, options: opts)
        }
    }
}

// MARK: - Randomizer text (same rules as the web gallery's normalizeSnippetForRandomizer)

enum Randomizer {
    private static func re(_ text: String, _ pattern: String, _ template: String) -> String {
        guard let r = try? NSRegularExpression(pattern: pattern) else { return text }
        return r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func normalize(_ raw: String) -> String {
        var t = raw
        t = re(t, "::\\s+", "::")
        t = re(t, "\\s+::", "::")
        t = re(t, "\\r?\\n+", " ")
        t = re(t, " {2,}", " ")
        t = re(t, "::(\\d)", "::, $1")
        t = re(t, "\\s*,\\s*", ",")
        t = re(t, ",{2,}", ",")
        t = re(t, "\\|+", "|")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        t = re(t, "^\\|+|\\|+$", "")
        if let last = t.last, last.isNumber { t += "," }
        return t
    }

    static func build(_ texts: [String]) -> String {
        "||" + texts.map { normalize($0) }.filter { !$0.isEmpty }.joined(separator: "|") + "||"
    }
}

// MARK: - Labels and quick tags for one image

struct LabelsSheet: View {
    let row: Row
    let v3: Bool

    @State private var labels: [String] = []
    @State private var quick: Set<String> = []
    @State private var query = ""
    @State private var status = ""
    @StateObject private var catalog = LabelCatalog.shared
    @ObservedObject private var groups = LabelGroups.shared
    @Environment(\.dismiss) private var dismiss

    /// "Add a label" in the label sheet's grouping (label_groups.txt tabs, then their subgroups, in the
    /// sheet's own chip order). V3 images keep the flat V3 list (the groups are the v4.5 labels).
    private var addSections: [(String, [String])] {
        let want: (String) -> Bool = { l in !labels.contains(l) && LabelMatch.matches(l, query) }
        if v3 || groups.tabs.isEmpty {
            return [("Add a label", catalog.names.filter(want))]
        }
        var out: [(String, [String])] = []
        for (tab, _) in groups.tabs {
            let own = LabelOrder.apply(groups.ownLabels(tab), tab).filter(want)
            if !own.isEmpty { out.append((tab, own)) }
            for (sub, list) in groups.subs[tab] ?? [] {
                let l = LabelOrder.apply(list, tab + "/" + sub).filter(want)
                if !l.isEmpty { out.append((tab + " / " + sub, l)) }
            }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
            LabelSearchBar(text: $query, prompt: "Filter labels")
            List {
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundColor(.secondary)
                }
                Section("Quick tags") {
                    ForEach(QuickTags.all, id: \.key) { q in
                        Button { toggleQuick(q.key) } label: {
                            HStack {
                                Image(systemName: quick.contains(q.key) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(quick.contains(q.key) ? .green : .secondary)
                                Text(q.title)
                                Spacer()
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("quick-" + q.key)
                    }
                }
                Section("Labels on this image (tap X to remove)") {
                    if labels.isEmpty { Text("None").foregroundColor(.secondary) }
                    ForEach(labels.sorted { (groups.chipRank($0) ?? Int.max, $0) < (groups.chipRank($1) ?? Int.max, $1) }, id: \.self) { l in
                        HStack {
                            Image(systemName: catalog.isMeta(l) ? "tag.fill" : "tag")
                            Text(l)
                            Spacer()
                            Button { change(l, "remove") } label: {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("label-remove-" + l)
                        }
                    }
                }
                ForEach(addSections, id: \.0) { sec in
                    Section(sec.0) {
                        ForEach(sec.1, id: \.self) { n in
                            Button { change(n, "add") } label: {
                                HStack {
                                    Image(systemName: "plus.circle")
                                    Text(n)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("label-add-" + n)
                        }
                    }
                }
            }
            }
            .navigationTitle("Labels · this image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await load() }
        .task { await groups.load() }
    }

    private func load() async {
        await catalog.load(v3: v3)
        if let any = try? await API.getAny("/imglabels", ["p": row.p]), let d = any as? [String: Any] {
            labels = (d["labels"] as? [String]) ?? []
        } else {
            labels = row.labels
        }
        if let any = try? await API.getAny("/quicktag_membership", ["p": row.p, "v3": v3 ? "1" : ""]),
           let d = any as? [String: Any] {
            quick = Set((d["lists"] as? [String]) ?? [])
        }
    }

    private func change(_ label: String, _ op: String) {
        Task { @MainActor in
            do {
                let d = try await API.postJSON("/label", ["path": row.p, "label": label, "op": op])
                if let now = d["labels"] as? [String] { labels = now }
                else if op == "add" { if !labels.contains(label) { labels.append(label) } }
                else { labels.removeAll { $0 == label } }
                status = (op == "add" ? "Added " : "Removed ") + label
                NotificationCenter.default.post(name: .imagesLabeled, object: nil,
                                                userInfo: ["paths": [row.p], "real": op == "add" && !catalog.isMeta(label),
                                                           "adds": op == "add" ? [label] : [String](),
                                                           "removes": op == "add" ? [String]() : [label]])
            } catch {
                status = "Failed: " + error.localizedDescription
            }
        }
    }

    private func toggleQuick(_ key: String) {
        let on = !quick.contains(key)
        Task { @MainActor in
            do {
                try await API.postJSON(on ? "/quicktag_append" : "/quicktag_remove", ["path": row.p, "list": key, "v3": v3])
                if on { quick.insert(key) } else { quick.remove(key) }
                status = (on ? "Tagged " : "Untagged ") + key
            } catch {
                status = "Failed: " + error.localizedDescription
            }
        }
    }
}

// MARK: - Pose lists for one image

struct PoseListItem: Decodable, Identifiable, Hashable {
    let pose: String
    let count: Int?
    var id: String { pose }
}

struct PoseListSheet: View {
    let row: Row

    @State private var names: [PoseListItem] = []
    @State private var member: Set<String> = []
    @State private var query = ""
    @State private var newName = ""
    @State private var status = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
                Section("New pose list") {
                    HStack {
                        TextField("pose list name", text: $newName)
                            .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                        Button("Add") {
                            let t = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { toggle(t, forceAdd: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Section("Pose lists") {
                    ForEach(names.filter { query.isEmpty || $0.pose.localizedCaseInsensitiveContains(query) }) { n in
                        Button { toggle(n.pose, forceAdd: false) } label: {
                            HStack {
                                Image(systemName: member.contains(n.pose) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(member.contains(n.pose) ? .green : .secondary)
                                Text(n.pose)
                                Spacer()
                                if let c = n.count { Text(c.formatted()).font(.footnote).foregroundColor(.secondary) }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $query, prompt: "Filter pose lists")
            .navigationTitle("Add to pose list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            names = (try? await API.get([PoseListItem].self, "/poselist_names")) ?? []
            if let any = try? await API.getAny("/poselist_membership", ["p": row.p]), let d = any as? [String: Any] {
                member = Set((d["poses"] as? [String]) ?? [])
            }
        }
    }

    private func toggle(_ pose: String, forceAdd: Bool) {
        let add = forceAdd || !member.contains(pose)
        Task { @MainActor in
            do {
                try await API.postJSON(add ? "/poselist_add" : "/poselist_remove", ["path": row.p, "pose": pose])
                if add { member.insert(pose) } else { member.remove(pose) }
                status = (add ? "Added to " : "Removed from ") + pose
            } catch {
                status = "Failed: " + error.localizedDescription
            }
        }
    }
}
