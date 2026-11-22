import SwiftUI
import UIKit

/// #95: the char gen settings page's char ref images (each with its character) and the registered
/// vibes, from the gallery server's /gen_refs. Loaded once per app run (Refresh reloads).
struct GenRef: Decodable, Hashable, Identifiable {
    let path: String
    var char: String?
    var strength: Double?
    var id: String { path }
    var name: String {
        let c = (char ?? "").trimmingCharacters(in: .whitespaces)
        if !c.isEmpty { return c }
        return path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? path
    }
}

struct GenRefsResponse: Decodable {
    let refs: [GenRef]
    let vibes: [GenRef]
}

@MainActor
final class GenRefStore: ObservableObject {
    static let shared = GenRefStore()
    @Published private(set) var refs: [GenRef] = []
    @Published private(set) var vibes: [GenRef] = []
    @Published private(set) var loaded = false
    @Published var error: String?

    func load(force: Bool = false) async {
        if loaded && !force { return }
        do {
            let r = try await API.get(GenRefsResponse.self, "/gen_refs", force ? ["refresh": "1"] : [:])
            refs = r.refs
            vibes = r.vibes
            loaded = true
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Word-set match, so "hinata hyuuga" finds refs saved as "hyuuga hinata".
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().replacingOccurrences(of: "_", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    func refs(for char: String) -> [GenRef] {
        let w = Self.words(char)
        guard !w.isEmpty else { return [] }
        return refs.filter { r in
            let rw = Self.words(r.char ?? "")
            return !rw.isEmpty && (rw == w || rw.isSuperset(of: w) && w.count >= 2)
        }
    }
}

/// One /gen_ref_thumb thumbnail through the shared image cache.
struct GenRefThumb: View {
    let path: String
    var selected = false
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
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
        .onAppear { load() }
    }

    private func load() {
        guard img == nil, let u = API.urlItems("/gen_ref_thumb", [("p", path)]) else { return }
        ImageLoader.shared.load(u) { i in img = i }
    }
}

/// Thumbnail grid of refs: tap picks, tap the picked one again clears. Filter by character.
struct GenRefGrid: View {
    let items: [GenRef]
    @Binding var picked: String
    var filterPrompt = "Filter by character"
    @State private var query = ""
    @State private var showAll = false
    private let cols = [GridItem(.adaptive(minimum: 64), spacing: 6)]

    private var shown: [GenRef] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let f = q.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(q) }
        // the picked one stays visible; long lists show 24 until "Show all"
        return showAll || !q.isEmpty ? f : Array(f.prefix(24))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if items.count > 8 {
                TextField(filterPrompt, text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .font(.footnote)
            }
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(shown) { r in
                    Button {
                        picked = picked == r.path ? "" : r.path
                    } label: {
                        VStack(spacing: 2) {
                            GenRefThumb(path: r.path, selected: picked == r.path)
                            Text(r.name).font(.system(size: 10)).lineLimit(1).foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("genref-" + r.name)
                }
            }
            if !showAll && query.isEmpty && items.count > 24 {
                Button("Show all \(items.count)") { showAll = true }.font(.footnote)
            }
        }
    }
}
