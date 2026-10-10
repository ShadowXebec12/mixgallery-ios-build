import SwiftUI
import UIKit

// MARK: - Mix cards (the web gallery's v4.5 / v3 / v5 mix tabs)

struct MixCard: Decodable, Identifiable, Hashable {
    let id: String
    let rank: Int
    let count: Int
    let family: String
    let name: String
    let block: String
    let images: [String]

    enum K: String, CodingKey { case id, rank, count, family, name, block, images }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func int(_ k: K) -> Int {
            if let v = try? c.decode(Int.self, forKey: k) { return v }
            if let s = try? c.decode(String.self, forKey: k) { return Int(s) ?? 0 }
            return 0
        }
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        id = (try? c.decode(String.self, forKey: .id)) ?? name
        rank = int(.rank)
        count = int(.count)
        family = (try? c.decode(String.self, forKey: .family)) ?? ""
        block = (try? c.decode(String.self, forKey: .block)) ?? ""
        images = (try? c.decode([String].self, forKey: .images)) ?? []
    }
}

struct MixCardsFile: Decodable {
    let mixes: [MixCard]
    let families: [String]?
}

@MainActor
final class MixCardsStore: ObservableObject {
    static let shared = MixCardsStore()
    @Published var mixes: [MixCard] = []
    @Published var families: [String] = []
    @Published var loading = false
    @Published var error: String?
    private var cache: [String: MixCardsFile] = [:]

    static func file(_ version: String) -> String {
        switch version {
        case "v3": return "/mixes_v3.json"
        case "v5": return "/mixes_v5.json"
        default: return "/mixes.json"
        }
    }

    func load(_ version: String) async {
        if let hit = cache[version] {
            mixes = hit.mixes
            families = hit.families ?? []
            return
        }
        guard let u = API.url(Self.file(version)) else { error = "Set the server address in Settings"; return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: u)
            // several MB of JSON: decode off the main thread
            let parsed = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(MixCardsFile.self, from: data)
            }.value
            cache = [version: parsed]      // keep only the version on screen in memory
            mixes = parsed.mixes
            families = parsed.families ?? []
        } catch {
            self.error = error.localizedDescription
            mixes = []
            families = []
        }
    }
}

/// A thumbnail for any image path, through the shared cache.
struct PathThumb: View {
    let path: String?
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img = img {
                Image(uiImage: img).resizable().scaledToFill()
            }
        }
        .onAppear {
            guard img == nil, let p = path, let u = API.url("/thumb", ["p": p]) else { return }
            ImageLoader.shared.load(u) { i in img = i }
        }
    }
}

struct MixCardsScreen: View {
    let onOpen: (Source) -> Void

    @AppStorage("mixCardsVersion") private var version = "v45"
    @State private var family = ""
    @State private var sortByName = false
    @State private var favOnly = false
    @State private var query = ""
    @State private var detail: MixCard?
    @State private var note = ""
    @ObservedObject private var store = MixCardsStore.shared
    @ObservedObject private var ratings = RatingsStore.shared

    private var isV3: Bool { version == "v3" }

    private var shown: [MixCard] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = store.mixes.filter { m in
            if !family.isEmpty && m.family != family { return false }
            if favOnly && !ratings.isFavMix(m.name, v3: isV3) { return false }
            if !q.isEmpty && !(m.name.lowercased().contains(q) || m.block.lowercased().contains(q) || m.id.lowercased().contains(q)) { return false }
            return true
        }
        if sortByName { list.sort { $0.name.localizedCompare($1.name) == .orderedAscending } }
        else { list.sort { $0.count > $1.count } }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Version", selection: $version) {
                    Text("v4.5").tag("v45")
                    Text("v3").tag("v3")
                    Text("v5").tag("v5")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("mixcards-version")

                HStack {
                    Menu {
                        Button("All families") { family = "" }
                        ForEach(store.families.prefix(300), id: \.self) { f in Button(f) { family = f } }
                    } label: {
                        Label(family.isEmpty ? "All families" : family, systemImage: "square.stack.3d.up")
                            .lineLimit(1).font(.footnote)
                    }
                    Spacer()
                    Toggle("Favs", isOn: $favOnly).toggleStyle(.button).font(.footnote)
                    Toggle(sortByName ? "Name" : "Most used", isOn: $sortByName).toggleStyle(.button).font(.footnote)
                }

                if store.loading { ProgressView("Loading mixes...") }
                if let e = store.error { Text(e).font(.footnote).foregroundColor(.secondary) }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.secondary) }
                Text("\(shown.count.formatted()) mixes").font(.caption).foregroundColor(.secondary)
                    .accessibilityIdentifier("mixcards-count")

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                    ForEach(shown) { m in card(m) }
                }
            }
            .padding(12)
        }
        .searchable(text: $query, prompt: "Search artist or mix text")
        .navigationTitle("Mix cards")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: version) {
            family = ""
            await store.load(version)
            await ratings.refresh()
        }
        .sheet(item: $detail) { m in
            MixDetailSheet(mix: m, isV3: isV3) { s in
                detail = nil
                onOpen(s)
            }
        }
    }

    private func card(_ m: MixCard) -> some View {
        let fav = ratings.isFavMix(m.name, v3: isV3)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                PathThumb(path: m.images.first)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 6) {
                    Button { Clip.copy(m.block); note = "Copied mix text of #\(m.rank)" } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Copy mix text")
                    Button { toggleFav(m) } label: {
                        Image(systemName: fav ? "heart.fill" : "heart").font(.system(size: 14, weight: .semibold))
                            .foregroundColor(fav ? .pink : .white)
                            .frame(width: 34, height: 34).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel(fav ? "Remove favorite" : "Favorite")
                }
                .buttonStyle(.plain)
                .padding(6)
            }
            Text("#\(m.rank) " + m.name).font(.caption).lineLimit(3)
            Text("\(m.count.formatted()) imgs · \(m.images.count) samples").font(.caption2).foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { detail = m }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mixcard-" + m.id)
    }

    private func toggleFav(_ m: MixCard) {
        let v3 = isV3
        let now = !ratings.isFavMix(m.name, v3: v3)
        ratings.setFavMix(m.name, v3: v3, on: now)
        Task { @MainActor in
            do { try await API.postJSON("/fav", ["kind": v3 ? "mixes_v3" : "mixes", "key": m.name, "on": now]) }
            catch { ratings.setFavMix(m.name, v3: v3, on: !now); note = "Fav failed: " + error.localizedDescription }
        }
    }
}

struct MixDetailSheet: View {
    let mix: MixCard
    let isV3: Bool
    let onOpen: (Source) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("#\(mix.rank)  " + mix.name).font(.subheadline)
                    Text("\(mix.count.formatted()) images, \(mix.images.count) samples · id \(mix.id)")
                        .font(.caption).foregroundColor(.secondary)
                }
                Section("Mix text") {
                    Text(mix.block).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    Button("Copy mix text") { Clip.copy(mix.block) }
                        .accessibilityIdentifier("mix-copy")
                    Button("Copy mix id") { Clip.copy(mix.id) }
                }
                Section("Images") {
                    Button { onOpen(Source(kind: .paths, name: "#\(mix.rank) samples", v3: isV3, paths: mix.images)) } label: {
                        Label("Sample images (\(mix.images.count))", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("mix-samples")
                    if !mix.id.isEmpty {
                        Button { onOpen(Source(kind: .mix, name: mix.id)) } label: {
                            Label("Every image with this mix", systemImage: "square.grid.3x3")
                        }
                    }
                }
            }
            .navigationTitle("Mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
