import SwiftUI

// MARK: - Models

struct WikiTag: Decodable, Identifiable, Hashable {
    let tag: String
    let count: Int
    let albums: Int?
    var id: String { tag }
}

struct WikiTagsResponse: Decodable {
    let sections: [String]?
    let total: Int?
    let tags: [WikiTag]
}

struct WikiSnippet: Decodable, Identifiable, Hashable {
    let key: String
    let display: String
    let clustered: String?
    let count: Int?
    let samples: [String]?      // a few images that use this snippet
    var id: String { key }
}

struct WikiSnippetsResponse: Decodable {
    let types: [String]?
    let total: Int?
    let snippets: [WikiSnippet]
}

struct WikiFamily: Decodable, Identifiable, Hashable {
    let t3: String
    let count: Int?
    let rep_p: String?
    let preview: String?
    var id: String { t3 }
}

struct WikiFamiliesResponse: Decodable {
    let total_families: Int?
    let families: [WikiFamily]
}

struct WikiAlbumRef: Hashable { let name: String }

/// #90: one pose label of a pose group (pose-group-map.txt), images per version (GET /pose_group_labels)
struct PoseGroupLabel: Decodable, Hashable, Identifiable {
    let label: String
    let count: Int
    let v45: Int
    let v3: Int
    let v5: Int
    var id: String { label }
}

struct PoseGroupLabelsResponse: Decodable {
    let group: String
    let labels: [PoseGroupLabel]
}
struct WikiSampleRef: Hashable { let album: String; let section: String; let tag: String }
struct WikiFamilyRef: Hashable { let album: String; let t3: String }
struct WikiSnippetRef: Hashable { let album: String; let type: String; let key: String; let title: String }

private func sectionTitle(_ s: String) -> String {
    switch s {
    case "scene": return "Background"
    case "sex_acts": return "Sex acts"
    default: return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - Wiki tab: pick an album (or all albums), then browse its tags

struct WikiTab: View {
    @State private var albums: [Pose] = []
    @State private var otherNames: [String] = []       // #106: V5 / V3 album names
    @AppStorage("wikiVer") private var ver = "45"

    private var albumNames: [(name: String, count: Int?)] {
        ver == "45" ? albums.map { (name: $0.pose, count: Optional($0.count)) } : otherNames.map { (name: $0, count: nil) }
    }
    @State private var query = ""
    @State private var path = NavigationPath()
    @State private var err = ""
    @ObservedObject private var router = Router.shared

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: WikiAlbumRef(name: "")) {
                        Label("All albums (cross-album tags)", systemImage: "globe")
                    }
                    .accessibilityIdentifier("wiki-all")
                }
                // #106: an album opens its pose labels (sublabels nested), each label has its own page
                Section {
                    WikiVerPicker(ver: $ver)
                }
                Section("Albums") {
                    if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
                    ForEach(albumNames.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }, id: \.name) { a in
                        NavigationLink(value: WikiPoseAlbumRef(name: a.name, ver: ver)) {
                            HStack {
                                Text(a.name)
                                Spacer()
                                if let c = a.count { Text(c.formatted()).font(.footnote).foregroundColor(.secondary) }
                            }
                        }
                        .accessibilityIdentifier("wiki-album-" + a.name)
                    }
                }
            }
            .searchable(text: $query, prompt: "Filter albums")
            .navigationTitle("Wiki")
            .navigationDestination(for: WikiAlbumRef.self) { ref in AlbumWikiView(album: ref.name, labels: [], embedded: false) }
            .navigationDestination(for: WikiPoseAlbumRef.self) { ref in WikiPoseAlbumView(album: ref.name, ver: ref.ver) }
            .navigationDestination(for: WikiLabelRef.self) { ref in WikiLabelPage(ref: ref) }
            .navigationDestination(for: WikiLabelTagRef.self) { ref in WikiLabelTagView(ref: ref) }
            .navigationDestination(for: WikiOpen.self) { o in PushedSource(source: o.source) }
        }
        .task(id: ver) {
            do {
                if ver == "45" {
                    albums = try await API.get([Pose].self, "/poses")
                        .sorted { $0.pose.localizedStandardCompare($1.pose) == .orderedAscending }
                    otherNames = []
                } else {
                    let d = try await API.getAny("/pose_combo_albums", ["ver": ver]) as? [String: Any]
                    otherNames = d?["albums"] as? [String] ?? []
                }
                err = ""
            } catch { err = error.localizedDescription }
        }
        .onChange(of: router.wikiAlbum) { a in
            guard let a = a else { return }
            router.wikiAlbum = nil
            path = NavigationPath()
            path.append(WikiPoseAlbumRef(name: a, ver: ver))   // #106: the album's pose labels
        }
        .onAppear {
            if let a = router.wikiAlbum {
                router.wikiAlbum = nil
                path.append(WikiPoseAlbumRef(name: a, ver: ver))   // #106: the album's pose labels
            }
        }
    }
}

// MARK: - One album's wiki page (also the "Album tags" sheet opened from a grid)

struct AlbumWikiView: View {
    let album: String          // "" = all albums
    let labels: [String]       // active label filter of the grid it was opened from (scopes the random buttons)
    let embedded: Bool

    @State private var sections: [String] = ["face", "clothes", "scene", "body", "pose", "sex_acts", "male"]
    @State private var mode = "face"       // a section name, or "snippets" / "randomizers" / "families"
    @State private var tags: [WikiTag] = []
    @State private var snippetTypes: [String] = ["body", "face", "pose", "combo", "clothes"]
    @State private var snippetType = "body"
    @State private var snippets: [WikiSnippet] = []
    @State private var randomizers: [String] = []
    @State private var families: [WikiFamily] = []
    /// #90: every pose label of this album's pose group (empty = the album is no pose group)
    @State private var poseLabels: [PoseGroupLabel] = []
    @State private var query = ""
    @State private var picked: [String] = []
    @State private var loading = false
    @State private var note = ""
    @Environment(\.dismiss) private var dismiss

    private var modes: [(id: String, title: String)] {
        // Snippets go first: at the end of the row they were easy to miss
        var m: [(id: String, title: String)] = album.isEmpty ? [] : [(id: "snippets", title: "Snippets")]
        if !poseLabels.isEmpty { m.insert((id: "poselabels", title: "Pose labels"), at: 0) }
        m += sections.map { (id: $0, title: sectionTitle($0)) }
        if !album.isEmpty {
            m.append(("randomizers", "Randomizers"))
            m.append(("families", "Prompt families"))
        }
        return m
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(modes, id: \.id) { m in
                            Button { mode = m.id } label: {
                                Text(m.title)
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(mode == m.id ? Color(red: 0, green: 0.4, blue: 0.8) : Color.white.opacity(0.1), in: Capsule())
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wiki-mode-" + m.id)
                        }
                    }
                }
                if !album.isEmpty {
                    HStack(spacing: 8) {
                        randomButton("Random face", "face")
                        randomButton("Random pose", "pose")
                        randomButton("Random clothes", "clothes")
                    }
                }
                if !note.isEmpty {
                    Text(note).font(.footnote).foregroundColor(.secondary).lineLimit(5)
                        .accessibilityIdentifier("wiki-note")
                }
            }

            if loading { Section { ProgressView() } }

            switch mode {
            case "poselabels": poseLabelRows
            case "snippets": snippetRows
            case "randomizers": randomizerRows
            case "families": familyRows
            default: tagRows
            }
        }
        .searchable(text: $query, prompt: "Filter")
        .navigationTitle(album.isEmpty ? "All albums" : album)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if embedded { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .safeAreaInset(edge: .bottom) { if !picked.isEmpty { pickedBar } }
        .navigationDestination(for: WikiSampleRef.self) { r in WikiSampleView(ref: r) }
        .navigationDestination(for: WikiFamilyRef.self) { r in WikiFamilyView(ref: r) }
        .navigationDestination(for: WikiSnippetRef.self) { r in WikiSnippetView(ref: r) }
        .task(id: mode + "|" + snippetType + "|" + query) { await load() }
        .task(id: album) { await loadPoseLabels() }
    }

    // MARK: rows

    @ViewBuilder
    private var tagRows: some View {
        Section(sectionTitle(mode) + " tags (\(tags.count))") {
            if tags.isEmpty && !loading { Text("No tags").foregroundColor(.secondary) }
            ForEach(tags) { t in
                HStack(spacing: 10) {
                    pickCircle(t.tag)
                    Button { Clip.copy(t.tag); note = "Copied: " + t.tag } label: {
                        HStack {
                            Text(t.tag)
                            Spacer()
                            Text(t.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wiki-tag-" + t.tag)
                    NavigationLink(value: WikiSampleRef(album: album, section: mode, tag: t.tag)) { EmptyView() }
                        .frame(width: 26)
                        .accessibilityIdentifier("wiki-samples-" + t.tag)
                }
            }
        }
    }

    /// #90: the pose group's labels (ass pinup from side, ...), tap = copy; counts 4.5 / V3 / V5
    @ViewBuilder
    private var poseLabelRows: some View {
        let shown = poseLabels.filter { query.isEmpty || LabelMatch.matches($0.label, query) }
        Section("Pose labels in \(album) (\(shown.count))") {
            ForEach(shown) { l in
                HStack(spacing: 10) {
                    pickCircle(l.label)
                    Button { Clip.copy(l.label); note = "Copied: " + l.label } label: {
                        HStack {
                            Text(l.label).foregroundColor(l.count == 0 ? .secondary : .primary)
                            Spacer()
                            Text("4.5 \(l.v45) · V3 \(l.v3) · V5 \(l.v5)")
                                .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wiki-poselabel-" + l.label)
                }
            }
        }
    }

    private func loadPoseLabels() async {
        guard !album.isEmpty,
              let r = try? await API.get(PoseGroupLabelsResponse.self, "/pose_group_labels", ["group": album]) else { return }
        poseLabels = r.labels
    }

    @ViewBuilder
    private var snippetRows: some View {
        Section {
            Picker("Type", selection: $snippetType) {
                ForEach(snippetTypes, id: \.self) { Text(sectionTitle($0)).tag($0) }
            }
        }
        Section("Snippets (\(snippets.count))") {
            if snippets.isEmpty && !loading { Text("No snippets").foregroundColor(.secondary) }
            ForEach(snippets) { s in
                HStack(alignment: .top, spacing: 10) {
                    pickCircle(s.display)
                    Button { Clip.copy(s.display); note = "Copied snippet" } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.display).font(.footnote)
                            if let c = s.count { Text("\(c.formatted()) images").font(.caption2).foregroundColor(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let sm = s.samples, !sm.isEmpty {
                        // the thumbnails open every sample image that uses this snippet
                        NavigationLink(value: WikiSnippetRef(album: album, type: snippetType, key: s.key,
                                                             title: String(s.display.prefix(40)))) {
                            HStack(spacing: 3) {
                                ForEach(Array(sm.prefix(3)), id: \.self) { p in
                                    PathThumb(path: p)
                                        .frame(width: 34, height: 50)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                            }
                        }
                        .frame(width: 132)
                        .accessibilityIdentifier("wiki-snippet-samples-" + s.key)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var randomizerRows: some View {
        Section("Randomizers used in this album (tap to copy)") {
            let shown = randomizers.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            if shown.isEmpty && !loading { Text("None").foregroundColor(.secondary) }
            ForEach(shown, id: \.self) { r in
                Button { Clip.copy(r); note = "Copied randomizer" } label: {
                    Text(r).font(.system(.caption, design: .monospaced)).lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var familyRows: some View {
        Section("Similar-prompt families") {
            if families.isEmpty && !loading { Text("None").foregroundColor(.secondary) }
            ForEach(families) { f in
                NavigationLink(value: WikiFamilyRef(album: album, t3: f.t3)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.preview ?? f.t3).font(.footnote).lineLimit(3)
                        Text("\(f.t3) · \((f.count ?? 0).formatted()) images").font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    private func pickCircle(_ text: String) -> some View {
        let on = picked.contains(text)
        return Button {
            if let i = picked.firstIndex(of: text) { picked.remove(at: i) } else { picked.append(text) }
        } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundColor(on ? .green : .secondary)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wiki-pick-" + text)
    }

    private func randomButton(_ title: String, _ type: String) -> some View {
        Button {
            Task { @MainActor in
                var items: [(String, String)] = [("type", type), ("album", album)]
                labels.forEach { items.append(("label", $0)) }
                guard let u = API.urlItems("/wikirandom", items),
                      let (d, _) = try? await URLSession.shared.data(from: u),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let text = o["text"] as? String, !text.isEmpty else {
                    note = title + ": nothing found"
                    return
                }
                Clip.copy(text)
                note = "Copied " + title.lowercased() + ": " + text
            }
        } label: {
            Text(title).font(.footnote.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("wiki-" + title)
    }

    private var pickedBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(picked.count) picked").font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("wiki-picked-count")
                Text(Randomizer.build(picked)).font(.system(.caption2, design: .monospaced)).lineLimit(2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Clear") { picked = [] }.buttonStyle(.bordered)
            Button("Copy as randomizer") {
                Clip.copy(Randomizer.build(picked))
                note = "Copied randomizer with \(picked.count) options"
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("wiki-copy-randomizer")
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }

    // MARK: loading

    private func load() async {
        loading = true
        defer { loading = false }
        // small debounce so typing does not fire a request per keystroke
        try? await Task.sleep(nanoseconds: 220_000_000)
        if Task.isCancelled { return }
        switch mode {
        case "poselabels":
            break                   // loaded once per album (loadPoseLabels), filtered on the phone
        case "snippets":
            if let r = try? await API.get(WikiSnippetsResponse.self, "/wikisnippets",
                                          ["type": snippetType, "album": album, "q": query, "limit": "200"]) {
                snippets = r.snippets
                if let t = r.types, !t.isEmpty { snippetTypes = t }
            }
        case "randomizers":
            if let any = try? await API.getAny("/wikialbum", ["album": album]), let d = any as? [String: Any] {
                let a = ((d["randomizers"] as? [[String: Any]]) ?? []) + ((d["pose_randomizers"] as? [[String: Any]]) ?? [])
                randomizers = a.compactMap { $0["text"] as? String }
            }
        case "families":
            if let r = try? await API.get(WikiFamiliesResponse.self, "/wikifamilies", ["album": album, "page": "0", "per": "20"]) {
                let q = query.lowercased()
                families = q.isEmpty ? r.families : r.families.filter { ($0.preview ?? "").lowercased().contains(q) }
            }
        default:
            if let r = try? await API.get(WikiTagsResponse.self, "/wikitags",
                                          ["section": mode, "album": album, "q": query, "limit": "400"]) {
                tags = r.tags
                if let s = r.sections, !s.isEmpty { sections = s }
            } else {
                tags = []
            }
        }
    }
}

// MARK: - Sample images for one tag

struct WikiSampleView: View {
    let ref: WikiSampleRef
    @State private var source: Source?
    @State private var err = ""

    var body: some View {
        Group {
            if let s = source {
                PushedSource(source: s)
            } else if !err.isEmpty {
                Text(err).foregroundColor(.secondary).padding()
            } else {
                ProgressView()
            }
        }
        .task {
            guard source == nil else { return }
            do {
                let r: RowsResponse
                if ref.album.isEmpty {
                    r = try await API.get(RowsResponse.self, "/wikitag_all", ["section": ref.section, "tag": ref.tag, "limit": "24"])
                } else {
                    r = try await API.get(RowsResponse.self, "/wikitag", ["section": ref.section, "tag": ref.tag, "album": ref.album])
                }
                source = Source(kind: .paths, name: ref.tag, paths: r.rows.map { $0.p })
            } catch { err = error.localizedDescription }
        }
    }
}

// MARK: - Sample images for one snippet

struct WikiSnippetView: View {
    let ref: WikiSnippetRef
    @State private var source: Source?
    @State private var err = ""

    var body: some View {
        Group {
            if let s = source {
                PushedSource(source: s)
            } else if !err.isEmpty {
                Text(err).foregroundColor(.secondary).padding()
            } else {
                ProgressView()
            }
        }
        .task {
            guard source == nil else { return }
            do {
                let r = try await API.get(RowsResponse.self, "/wikisnippet",
                                          ["type": ref.type, "album": ref.album, "key": ref.key])
                source = Source(kind: .paths, name: ref.title, paths: r.rows.map { $0.p })
            } catch { err = error.localizedDescription }
        }
    }
}

// MARK: - One prompt family: its sections (copyable) and its images

struct WikiFamilyView: View {
    let ref: WikiFamilyRef
    @State private var sections: [(String, String)] = []
    @State private var paths: [String] = []
    @State private var err = ""
    @State private var loading = true

    var body: some View {
        List {
            if loading { ProgressView() }
            if !err.isEmpty { Text(err).foregroundColor(.secondary) }
            if !paths.isEmpty {
                NavigationLink(value: Source(kind: .paths, name: "Family " + ref.t3, paths: paths)) {
                    Label("\(paths.count) images", systemImage: "photo.on.rectangle")
                }
            }
            ForEach(sections, id: \.0) { s in
                Section(sectionTitle(s.0)) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Spacer(); Button("Copy") { Clip.copy(s.1) }.buttonStyle(.borderless) }
                        Text(s.1).font(.footnote).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle("Family " + ref.t3)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        .task {
            defer { loading = false }
            guard let any = try? await API.getAny("/wikifamily", ["album": ref.album, "t3": ref.t3]),
                  let d = any as? [String: Any] else { err = "Could not load this family"; return }
            let order = ["body", "pose", "male", "face", "clothes", "scene", "other", "negative"]
            let secs = (d["sections"] as? [String: Any]) ?? [:]
            sections = order.compactMap { k in
                guard let v = secs[k] else { return nil }
                let text: String
                if let s = v as? String { text = s }
                else if let a = v as? [Any] { text = a.compactMap { $0 as? String }.joined(separator: ", ") }
                else { text = "" }
                return text.isEmpty ? nil : (k, text)
            }
            paths = ((d["rows"] as? [[String: Any]]) ?? []).compactMap { $0["p"] as? String }
        }
    }
}
