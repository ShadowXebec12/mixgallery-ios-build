import SwiftUI

// #106 Wiki rework: album -> its pose labels (Framing / Secondary sublabels nested, expand / collapse)
// -> one page per label (or label + sublabel) with that label's own tags, for v4.5, V3 or V5.

struct WikiPoseAlbumRef: Hashable { let name: String; let ver: String }
struct WikiLabelRef: Hashable { let ver: String; let label: String; let sub: String }
/// Grids opened from these pages (own type, so it never clashes with another Source destination)
struct WikiOpen: Hashable { let source: Source }

struct WikiTreeSub: Decodable, Hashable { let label: String; let count: Int }
struct WikiTreeNode: Decodable, Hashable, Identifiable {
    let label: String
    let count: Int
    let subs: [WikiTreeSub]
    var id: String { label }
}
struct WikiTreeResponse: Decodable { let ver: String; let labels: [WikiTreeNode] }

struct WikiLabelTag: Decodable, Hashable, Identifiable { let tag: String; let count: Int; var id: String { tag } }
struct WikiLabelTagsResponse: Decodable {
    let total: Int
    let read: Int
    let sections: [String: [WikiLabelTag]]
}

enum WikiVer {
    static let all: [(id: String, title: String)] = [("45", "v4.5"), ("v5", "V5"), ("v3", "V3")]
    /// the grid source for a label in one version (sub = also has this Framing / Secondary label)
    static func source(_ ver: String, _ label: String, _ sub: String) -> Source {
        var s = Source(kind: .label, name: label, v3: ver != "45", v5: ver == "v5" ? true : nil)
        if !sub.isEmpty { s.filter.include = [sub] }
        return s
    }
}

/// Version chips shared by the Wiki screens (remembered)
struct WikiVerPicker: View {
    @Binding var ver: String
    var body: some View {
        Picker("Version", selection: $ver) {
            ForEach(WikiVer.all, id: \.id) { v in Text(v.title).tag(v.id) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("wiki-ver")
    }
}

struct WikiPoseAlbumView: View {
    let album: String
    @State var ver: String
    @State private var nodes: [WikiTreeNode] = []
    @State private var open: Set<String> = []
    @State private var query = ""
    @State private var loading = false
    @State private var err = ""

    private var shown: [WikiTreeNode] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let withImages = nodes.filter { $0.count > 0 }
        guard !q.isEmpty else { return withImages }
        return withImages.filter { n in
            n.label.localizedCaseInsensitiveContains(q) || n.subs.contains { $0.label.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        List {
            Section {
                WikiVerPicker(ver: $ver)
                HStack {
                    Button("Expand all") { open = Set(nodes.map { $0.label }) }
                    Spacer()
                    Button("Collapse all") { open = [] }
                }
                .buttonStyle(.borderless).font(.footnote)
                NavigationLink(value: WikiAlbumRef(name: album)) {
                    Label("Whole album page (snippets, randomizers, families)", systemImage: "book")
                }
                .accessibilityIdentifier("wiki-whole-album")
            }
            if loading { Section { ProgressView() } }
            if !err.isEmpty { Section { Text(err).font(.footnote).foregroundColor(.secondary) } }
            Section("Pose labels in \(album) (\(shown.count))") {
                if shown.isEmpty && !loading { Text("No pose labels with images in this version").foregroundColor(.secondary) }
                ForEach(shown) { n in
                    HStack(spacing: 8) {
                        Button {
                            if open.contains(n.label) { open.remove(n.label) } else { open.insert(n.label) }
                        } label: {
                            Image(systemName: n.subs.isEmpty ? "circle.fill" : (open.contains(n.label) ? "chevron.down" : "chevron.right"))
                                .font(.system(size: n.subs.isEmpty ? 5 : 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .frame(width: 22, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(n.subs.isEmpty)
                        .accessibilityIdentifier("wiki-expand-" + n.label)
                        NavigationLink(value: WikiLabelRef(ver: ver, label: n.label, sub: "")) {
                            HStack {
                                Text(n.label)
                                Spacer()
                                Text(n.count.formatted()).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .accessibilityIdentifier("wiki-label-" + n.label)
                    }
                    if open.contains(n.label) {
                        ForEach(n.subs, id: \.label) { s in
                            NavigationLink(value: WikiLabelRef(ver: ver, label: n.label, sub: s.label)) {
                                HStack {
                                    Text(s.label).font(.subheadline)
                                    Spacer()
                                    Text(s.count.formatted()).font(.footnote).foregroundColor(.secondary)
                                }
                                .padding(.leading, 30)
                            }
                            .accessibilityIdentifier("wiki-sub-" + n.label + "-" + s.label)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Filter labels")
        .navigationTitle(album)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ver) { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let g = try await API.get(PoseGroupLabelsResponse.self, "/pose_group_labels", ["group": album])
            let items = [("ver", ver)] + g.labels.map { ("label", $0.label) }
            let t = try await API.get(WikiTreeResponse.self, "/wiki_tree", items: items)
            nodes = t.labels
            err = nodes.isEmpty ? "This album is no pose group." : ""
        } catch { err = error.localizedDescription }
    }
}

struct WikiLabelPage: View {
    let ref: WikiLabelRef
    @State private var res: WikiLabelTagsResponse?
    @State private var samples: [String] = []
    @State private var mode = "face"
    @State private var query = ""
    @State private var note = ""
    @State private var err = ""
    private let modes = ["face", "clothes", "scene", "body", "pose", "sex_acts", "male"]

    private var title: String { ref.sub.isEmpty ? ref.label : ref.label + " + " + ref.sub }

    private var tags: [WikiLabelTag] {
        let all = res?.sections[mode] ?? []
        return query.isEmpty ? all : all.filter { $0.tag.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                if !samples.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(samples.prefix(12), id: \.self) { p in
                                PathThumb(path: p)
                                    .frame(width: 60, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                        }
                    }
                }
                NavigationLink(value: WikiOpen(source: WikiVer.source(ref.ver, ref.label, ref.sub))) {
                    Label("Open all \((res?.total ?? 0).formatted()) images", systemImage: "square.grid.3x3")
                }
                .accessibilityIdentifier("wiki-label-open")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(modes, id: \.self) { m in
                            Button { mode = m } label: {
                                Text(m == "scene" ? "Background" : (m == "sex_acts" ? "Sex acts" : m.capitalized))
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(mode == m ? Color(red: 0, green: 0.4, blue: 0.8) : Color.white.opacity(0.1), in: Capsule())
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wiki-labelmode-" + m)
                        }
                    }
                }
                if let r = res, r.read < r.total {
                    Text("Counted from \(r.read.formatted()) of \(r.total.formatted()) images (even sample)")
                        .font(.caption).foregroundColor(.secondary)
                }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.secondary) }
                if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
            }
            if res == nil && err.isEmpty { Section { ProgressView() } }
            Section("Tags (\(tags.count)) · tap = images, copy icon = copy") {
                ForEach(tags) { t in
                    HStack {
                        NavigationLink(value: WikiLabelTagRef(page: ref, tag: t.tag)) {
                            HStack {
                                Text(t.tag)
                                Spacer()
                                Text(t.count.formatted()).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        Button { Clip.copy(t.tag); note = "Copied: " + t.tag } label: {
                            Image(systemName: "doc.on.doc").foregroundColor(.accentColor)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("wiki-copy-" + t.tag)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Filter tags")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        var q = ["ver": ref.ver, "label": ref.label]
        if !ref.sub.isEmpty { q["sub"] = ref.sub }
        async let s = API.getAny("/wiki_label_paths", q)
        do {
            res = try await API.get(WikiLabelTagsResponse.self, "/wiki_label_tags", q)
        } catch { err = error.localizedDescription }
        if let d = try? await s as? [String: Any], let ps = d["paths"] as? [String] {
            samples = Array(ps.prefix(12))
        }
    }
}

struct WikiLabelTagRef: Hashable { let page: WikiLabelRef; let tag: String }

/// One tag on one label page: the sampled images whose prompt has it.
struct WikiLabelTagView: View {
    let ref: WikiLabelTagRef
    @State private var source: Source?
    @State private var err = ""

    var body: some View {
        Group {
            if let s = source {
                SourceView(source: Binding(get: { s }, set: { source = $0 }))
            } else if !err.isEmpty {
                Text(err).foregroundColor(.secondary)
            } else {
                ProgressView()
            }
        }
        .task {
            var q = ["ver": ref.page.ver, "label": ref.page.label, "tag": ref.tag]
            if !ref.page.sub.isEmpty { q["sub"] = ref.page.sub }
            do {
                let d = try await API.getAny("/wiki_label_paths", q) as? [String: Any]
                let ps = Array((d?["paths"] as? [String] ?? []).prefix(1500))
                source = Source(kind: .paths, name: ref.tag + " · " + ref.page.label, paths: ps)
            } catch { err = error.localizedDescription }
        }
    }
}
