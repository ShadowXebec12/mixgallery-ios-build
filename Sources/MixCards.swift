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
    let test: Bool

    enum K: String, CodingKey { case id, rank, count, family, name, block, images, test }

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
        test = (try? c.decode(Bool.self, forKey: .test)) ?? false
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
    @State private var testOnly = false
    @State private var query = ""
    @State private var detail: MixCard?
    @State private var note = ""
    @State private var pagerMixes: [MixCard] = []
    @State private var pagerStart = 0
    @State private var showPager = false
    @ObservedObject private var store = MixCardsStore.shared
    @ObservedObject private var ratings = RatingsStore.shared

    private var isV3: Bool { version == "v3" }

    private var shown: [MixCard] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = store.mixes.filter { m in
            if m.test != testOnly { return false }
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
                    Toggle("Test", isOn: $testOnly).toggleStyle(.button).font(.footnote)
                        .accessibilityIdentifier("mixcards-test")
                    Toggle("Favs", isOn: $favOnly).toggleStyle(.button).font(.footnote)
                    Toggle(sortByName ? "Name" : "Most used", isOn: $sortByName).toggleStyle(.button).font(.footnote)
                }

                if store.loading { ProgressView("Loading mixes...") }
                if let e = store.error { Text(e).font(.footnote).foregroundColor(.secondary) }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.secondary) }
                Text("\(shown.count.formatted()) mixes").font(.caption).foregroundColor(.secondary)
                    .accessibilityIdentifier("mixcards-count")

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10, alignment: .top)],
                          alignment: .leading, spacing: 10) {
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
        .navigationDestination(isPresented: $showPager) {
            MixPager(mixes: pagerMixes, start: pagerStart, isV3: isV3)
        }
    }

    /// Tapping a card goes straight to that mix's images; from there you can swipe to the next mix.
    private func openImages(_ m: MixCard) {
        let list = shown
        pagerMixes = list
        pagerStart = list.firstIndex { $0.id == m.id && $0.rank == m.rank } ?? 0
        showPager = true
    }

    private func card(_ m: MixCard) -> some View {
        let fav = ratings.isFavMix(m.name, v3: isV3)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                PathThumb(path: m.images.first)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 6) {
                    Button { detail = m } label: {
                        Image(systemName: "info").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Mix details")
                    .accessibilityIdentifier("mixinfo-" + m.id)
                    Button { Clip.copy(m.block); note = "Copied mix text of #\(m.rank)" } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Copy mix text")
                    Button { toggleFav(m) } label: {
                        Image(systemName: fav ? "heart.fill" : "heart").font(.system(size: 14, weight: .semibold))
                            .foregroundColor(fav ? .pink : .white)
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel(fav ? "Remove favorite" : "Favorite")
                }
                .buttonStyle(.plain)
                .padding(6)
            }
            // Fixed caption height: a free-growing caption gives every cell a different height and
            // LazyVGrid then staggers the rows, which is what made the cards look broken.
            Text("#\(m.rank) " + m.name)
                .font(.caption).lineLimit(2).truncationMode(.tail)
                .frame(height: 30, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(m.count.formatted()) imgs · \(m.images.count) samples").font(.caption2).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { openImages(m) }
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

/// One mix's images as a grid. Swipe left or right (or use the arrows) for the next or previous mix,
/// in the same order as the cards you came from.
struct MixPager: View {
    let mixes: [MixCard]
    let isV3: Bool
    @State private var index: Int

    init(mixes: [MixCard], start: Int, isV3: Bool) {
        self.mixes = mixes
        self.isV3 = isV3
        _index = State(initialValue: min(max(0, start), max(0, mixes.count - 1)))
    }

    private func source(_ m: MixCard) -> Source {
        m.id.isEmpty ? Source(kind: .paths, name: "#\(m.rank) samples", v3: isV3, paths: m.images)
                     : Source(kind: .mix, name: m.id, v3: isV3)
    }

    private func step(_ by: Int) {
        let next = index + by
        if next >= 0 && next < mixes.count { index = next }
    }

    var body: some View {
        Group {
            if mixes.isEmpty {
                Text("No mixes").foregroundColor(.secondary)
            } else {
                PushedSource(source: source(mixes[index]))
                    .id("\(index)-" + mixes[index].id)
            }
        }
        .safeAreaInset(edge: .bottom) { if !mixes.isEmpty { bar } }
        .simultaneousGesture(
            DragGesture(minimumDistance: 40).onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                // a clearly sideways swipe only, so scrolling the grid never changes the mix
                guard abs(dx) > 90, abs(dx) > abs(dy) * 2.5 else { return }
                step(dx < 0 ? 1 : -1)
            }
        )
    }

    private var bar: some View {
        let m = mixes[index]
        return HStack(spacing: 12) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 36) }
                .disabled(index == 0)
                .accessibilityIdentifier("mixpager-prev")
            VStack(spacing: 2) {
                Text("#\(m.rank) " + m.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("mixpager-title")
                Text("\(index + 1) of \(mixes.count) · swipe sideways for the next mix")
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 36) }
                .disabled(index >= mixes.count - 1)
                .accessibilityIdentifier("mixpager-next")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial)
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
