import SwiftUI
import UIKit

struct CrefChar: Decodable, Identifiable, Hashable {
    let name: String
    let mode: String?
    let count: Int
    var id: String { name }
}

struct CrefsResponse: Decodable {
    let chars: [CrefChar]
}

struct GenCharsResponse: Decodable {
    let all: [String]
}

/// One cref thumbnail loaded through the shared image cache.
struct CrefThumb: View {
    let name: String
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img = img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.square").foregroundColor(.secondary)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { load() }
    }

    private func load() {
        guard img == nil, let u = API.url("/cref_thumb", ["c": name, "i": "0"]) else { return }
        ImageLoader.shared.load(u) { i in img = i }
    }
}

/// Pick a character to regenerate as. Ref characters (with thumbnails) first, then the favorites list.
struct CharPickerSheet: View {
    var title = "Regen as character"
    let onPick: (String) -> Void

    @State private var crefs: [CrefChar] = []
    @State private var favs: [String] = []
    @State private var query = ""
    @State private var typed = ""
    @State private var err: String?
    @Environment(\.dismiss) private var dismiss

    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    private var shownCrefs: [CrefChar] {
        query.isEmpty ? crefs : crefs.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var shownFavs: [String] {
        query.isEmpty ? favs : favs.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let e = err { Text(e).font(.footnote).foregroundColor(.secondary) }

                    if !shownCrefs.isEmpty {
                        Text("Character refs").font(.footnote).foregroundColor(.secondary)
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(shownCrefs) { c in
                                Button { pick(c.name) } label: {
                                    VStack(spacing: 4) {
                                        CrefThumb(name: c.name)
                                        Text(c.name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !shownFavs.isEmpty {
                        Text("Favorites").font(.footnote).foregroundColor(.secondary).padding(.top, 6)
                        ForEach(shownFavs, id: \.self) { n in
                            Button { pick(n) } label: {
                                HStack {
                                    Text(n)
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }

                    Text("Other name").font(.footnote).foregroundColor(.secondary).padding(.top, 6)
                    HStack {
                        TextField("type a character name", text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .padding(10)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        Button("Go") {
                            let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { pick(t) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14)
            }
            .searchable(text: $query, prompt: "Filter characters")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await load() }
    }

    private func pick(_ name: String) {
        onPick(name)
        dismiss()
    }

    private func load() async {
        do {
            crefs = try await API.get(CrefsResponse.self, "/crefs").chars
        } catch {
            err = "Ref list: " + error.localizedDescription
        }
        if let r = try? await API.get(GenCharsResponse.self, "/genchars") {
            favs = r.all.filter { !$0.lowercased().hasPrefix("custom char") }
        }
    }
}

/// Pick several characters at once: every name is a row with its own check mark. Lists, in order:
/// character refs (with thumbnails), favorites, the character clips, characters that have images
/// in the gallery (4.5 and V3), and Danbooru matches for what is typed.
struct MultiCharPicker: View {
    let title: String
    @Binding var picked: [String]
    /// Pick-one mode: tapping a name hands it here and closes the picker.
    var onSingle: ((String) -> Void)? = nil

    @State private var crefs: [CrefChar] = []
    @State private var favs: [String] = []
    @State private var clips: [String] = []
    @State private var gallery: [CountedName] = []
    @State private var galleryV3: [CountedName] = []
    @State private var danbooru: [String] = []
    @State private var query = ""
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss

    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func hit(_ name: String) -> Bool { q.isEmpty || name.localizedCaseInsensitiveContains(q) }

    private func toggle(_ name: String) {
        if let one = onSingle { one(name); dismiss(); return }
        if let i = picked.firstIndex(of: name) { picked.remove(at: i) } else { picked.append(name) }
    }

    /// True when the typed text is already one of the listed names (so no "use the typed name" row).
    private var typedIsListed: Bool {
        let t = q.lowercased()
        return crefs.contains { $0.name.lowercased() == t } || favs.contains { $0.lowercased() == t }
            || clips.contains { $0.lowercased() == t } || gallery.contains { $0.name.lowercased() == t }
            || galleryV3.contains { $0.name.lowercased() == t } || danbooru.contains { $0.lowercased() == t }
    }

    var body: some View {
        NavigationStack {
            List {
                if !picked.isEmpty {
                    Section("Picked (\(picked.count))") {
                        ForEach(picked, id: \.self) { n in row(n, nil, "picked") }
                    }
                }
                if !q.isEmpty && !typedIsListed {
                    Section("Use the typed name") { row(q, nil, "typed") }
                }
                let refs = crefs.filter { hit($0.name) }
                if !refs.isEmpty {
                    Section("Character refs") { ForEach(refs) { c in refRow(c) } }
                }
                let f = favs.filter { hit($0) }
                if !f.isEmpty {
                    Section("Favorites") { ForEach(f, id: \.self) { n in row(n, nil, "fav") } }
                }
                let cl = clips.filter { hit($0) }
                if !cl.isEmpty {
                    Section("Character clips (\(cl.count))") {
                        ForEach(Array(cl.prefix(400)), id: \.self) { n in row(n, nil, "clip") }
                    }
                }
                let g = gallery.filter { hit($0.name) }
                if !g.isEmpty {
                    Section("In the gallery (\(g.count))") {
                        ForEach(Array(g.prefix(400))) { c in row(c.name, c.count, "gallery") }
                    }
                }
                let g3 = galleryV3.filter { hit($0.name) }
                if !g3.isEmpty {
                    Section("In the V3 gallery (\(g3.count))") {
                        ForEach(Array(g3.prefix(400))) { c in row(c.name, c.count, "v3") }
                    }
                }
                if !danbooru.isEmpty {
                    Section("Danbooru matches") { ForEach(danbooru, id: \.self) { n in row(n, nil, "danbooru") } }
                }
                if loading { Section { ProgressView() } }
            }
            .searchable(text: $query, prompt: "Search characters")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if onSingle != nil {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Clear") { picked = [] }.disabled(picked.isEmpty)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done" + (picked.isEmpty ? "" : " (\(picked.count))")) { dismiss() }
                        .accessibilityIdentifier("charpick-done")
                }
            }
        }
        .task { await load() }
        .task(id: q) { await suggest() }
    }

    private func check(_ name: String) -> some View {
        let on = picked.contains(name)
        return Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 21))
            .foregroundColor(on ? .green : .secondary)
    }

    private func row(_ name: String, _ count: Int?, _ list: String) -> some View {
        Button { toggle(name) } label: {
            HStack(spacing: 10) {
                check(name)
                Text(name).lineLimit(2)
                Spacer()
                if let c = count, c > 0 { Text(c.formatted()).font(.footnote).foregroundColor(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("charpick-" + list + "-" + name)
    }

    private func refRow(_ c: CrefChar) -> some View {
        Button { toggle(c.name) } label: {
            HStack(spacing: 10) {
                check(c.name)
                CrefThumb(name: c.name).frame(width: 40)
                Text(c.name).lineLimit(2)
                Spacer()
                Text("\(c.count) ref" + (c.count == 1 ? "" : "s")).font(.footnote).foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("charpick-ref-" + c.name)
    }

    private func counted(_ path: String) async -> [CountedName] {
        guard let any = try? await API.getAny(path), let d = any as? [String: Any] else { return [] }
        let counts = (d["counts"] as? [String: Any]) ?? [:]
        let all = (d["all"] as? [String]) ?? Array(counts.keys)
        return all.map { CountedName(name: $0, count: (counts[$0] as? Int) ?? 0) }.sorted { $0.count > $1.count }
    }

    private func load() async {
        if let r = try? await API.get(CrefsResponse.self, "/crefs") { crefs = r.chars }
        if let r = try? await API.get(GenCharsResponse.self, "/genchars") {
            favs = r.all.filter { !$0.lowercased().hasPrefix("custom char") }
        }
        gallery = await counted("/chars")
        loading = false
        if let r = try? await API.get(GenCharsResponse.self, "/genchars", ["all": "1"]) {
            let known = Set(favs.map { $0.lowercased() })
            clips = r.all.filter { !$0.lowercased().hasPrefix("custom char") && !known.contains($0.lowercased()) }
        }
        galleryV3 = await counted("/v3chars")
    }

    /// Danbooru name matches for the typed text (the char gen's own suggester).
    private func suggest() async {
        let t = q
        guard t.count >= 2 else { danbooru = []; return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        guard let d = try? await Chargen.send("charsuggest", ["q": t, "limit": 12]) else { return }
        let m = (d["matches"] as? [Any]) ?? []
        danbooru = m.compactMap { v in
            if let s = v as? String { return s }
            if let dd = v as? [String: Any] { return (dd["name"] as? String) ?? (dd["char"] as? String) }
            if let a = v as? [Any], let s = a.first as? String { return s }
            return nil
        }
    }
}
