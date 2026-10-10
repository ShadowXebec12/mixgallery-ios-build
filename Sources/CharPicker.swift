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
            .navigationTitle("Regen as character")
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
