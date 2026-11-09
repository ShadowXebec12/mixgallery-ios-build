import SwiftUI

/// Every view opened in the Albums tab (HashPhotos style history): newest first, 100 kept,
/// each view once (opening it again moves it to the top). Sort-only changes are not new views.
struct HistoryEntry: Codable, Hashable, Identifiable {
    var source: Source
    var date: Date
    var id: String { (try? JSONEncoder().encode(source.identityIgnoringSort)).map { String(decoding: $0, as: UTF8.self) } ?? source.title }
}

@MainActor
final class AlbumHistory: ObservableObject {
    static let shared = AlbumHistory()
    private static let key = "album_history"
    @Published private(set) var items: [HistoryEntry] = []

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let a = try? JSONDecoder().decode([HistoryEntry].self, from: d) {
            items = a
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    func add(_ s: Source) {
        let e = HistoryEntry(source: s, date: Date())
        items.removeAll { $0.id == e.id }
        items.insert(e, at: 0)
        if items.count > 100 { items.removeLast(items.count - 100) }
        save()
    }

    func remove(_ id: String) { items.removeAll { $0.id == id }; save() }
    func clear() { items = []; save() }

    static func icon(_ s: Source) -> String {
        switch s.kind {
        case .album: return "rectangle.stack"
        case .label: return "tag"
        case .mix: return "paintpalette"
        case .global: return "globe"
        case .posetag: return "figure.stand"
        case .unlabeled, .xalbum: return "tray"
        case .query, .paths: return "photo.on.rectangle"
        }
    }
}

/// "More history...": every entry by day, search, swipe to remove.
struct HistorySheet: View {
    let onPick: (Source) -> Void
    @ObservedObject private var store = AlbumHistory.shared
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var days: [(String, [HistoryEntry])] {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.doesRelativeDateFormatting = true
        let shown = store.items.filter { query.isEmpty || $0.source.title.localizedCaseInsensitiveContains(query) }
        var out: [(String, [HistoryEntry])] = []
        for e in shown {
            let d = f.string(from: e.date)
            if out.last?.0 == d { out[out.count - 1].1.append(e) } else { out.append((d, [e])) }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty { Text("Nothing opened yet.").foregroundColor(.secondary) }
                ForEach(days, id: \.0) { day in
                    Section(day.0) {
                        ForEach(day.1) { e in
                            Button { onPick(e.source); dismiss() } label: {
                                HStack {
                                    Image(systemName: AlbumHistory.icon(e.source)).foregroundColor(.secondary).frame(width: 22)
                                    Text(e.source.title).lineLimit(2)
                                    Spacer()
                                    Text(e.date, style: .time).font(.caption).foregroundColor(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions { Button(role: .destructive) { store.remove(e.id) } label: { Label("Remove", systemImage: "trash") } }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search history")
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) { Button("Clear", role: .destructive) { store.clear() } }
            }
        }
    }
}
