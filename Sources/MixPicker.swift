import SwiftUI

struct MixItem: Decodable, Identifiable, Hashable {
    let id: String
    let count: Int
    let name: String?
    let group: String

    enum K: String, CodingKey { case id, count, name, group }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        count = (try? c.decode(Int.self, forKey: .count)) ?? 0
        name = try? c.decode(String.self, forKey: .name)
        group = (try? c.decode(String.self, forKey: .group)) ?? "v45"
    }
}

/// Mix buckets, in display order: chunk names, V5 mixes, other 4.5 mixes, V3 mixes.
enum MixGroups {
    static let order: [(key: String, title: String)] = [
        ("chunk", "Chunk names"), ("v5", "V5"), ("v45", "4.5"), ("v3", "V3"),
    ]
}

struct MixGroupChips: View {
    @Binding var selected: String
    let counts: [String: Int]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MixGroups.order, id: \.key) { g in
                    Button { selected = g.key } label: {
                        Text("\(g.title) \((counts[g.key] ?? 0).formatted())")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(selected == g.key ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1),
                                        in: Capsule())
                            .foregroundColor(selected == g.key ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct MixesResponse: Decodable {
    let all: [MixItem]
}

/// Mix list, loaded once per launch and shared by the sidebar and the regen picker.
@MainActor
final class MixStore: ObservableObject {
    static let shared = MixStore()
    @Published var items: [MixItem] = []
    @Published var error: String?
    private var loaded = false

    func load(force: Bool = false) async {
        if loaded && !force { return }
        do {
            items = try await API.get(MixesResponse.self, "/genmixes", ["names": "1"]).all
            loaded = true
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func title(for id: String) -> String {
        items.first(where: { $0.id == id })?.name ?? id
    }

    /// #90: id -> name of every named mix (one dictionary for thousands of lookups)
    var titles: [String: String] {
        var d: [String: String] = [:]
        for m in items { if let n = m.name, !n.isEmpty { d[m.id] = n } }
        return d
    }
}

/// Pick a mix (shown by chunk name, then id) to regenerate with.
struct MixPickerSheet: View {
    let onPick: (String) -> Void

    @StateObject private var store = MixStore.shared
    @State private var query = ""
    @State private var group = "chunk"
    @Environment(\.dismiss) private var dismiss

    private var shown: [MixItem] {
        let base = store.items.filter { $0.group == group }
        if query.isEmpty { return Array(base.prefix(400)) }
        return base.filter {
            $0.id.localizedCaseInsensitiveContains(query) || ($0.name ?? "").localizedCaseInsensitiveContains(query)
        }.prefix(400).map { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                MixGroupChips(selected: $group,
                              counts: Dictionary(grouping: store.items, by: { $0.group }).mapValues { $0.count })
                    .listRowSeparator(.hidden)
                if let e = store.error, store.items.isEmpty {
                    Text(e).font(.footnote).foregroundColor(.secondary)
                }
                ForEach(shown) { m in
                    Button {
                        onPick(m.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name ?? m.id).lineLimit(2)
                                Text(m.id).font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(m.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Filter by name or id")
            .navigationTitle("Regen with mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await store.load() }
    }
}
