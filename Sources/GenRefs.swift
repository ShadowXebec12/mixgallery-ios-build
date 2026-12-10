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
        // #100: the fill image sits in an overlay of a fixed 3:4 tile and is clipped there. In a ZStack
        // the scaledToFill image set the tile's size, so wide refs spilled over their neighbours.
        Color.white.opacity(0.08)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let img = img {
                    // framed to the tile itself, so nothing (drawing or the reported frame) reaches past it
                    GeometryReader { g in
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: g.size.width, height: g.size.height)
                            .clipped()
                    }
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: "person.crop.square").foregroundColor(.secondary)
                }
            }
            .clipped()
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

/// #106: hold-a-ref preview: just that ref, large, with its name (fixed size, so the menu never
/// previews the whole grid).
struct GenRefPreview: View {
    let path: String
    let name: String
    @State private var img: UIImage?

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let img = img {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(width: 280, height: 373)
            Text(name).font(.footnote).lineLimit(1)
        }
        .padding(8)
        .background(Color(.secondarySystemBackground))
        .onAppear {
            guard img == nil, let u = API.urlItems("/gen_ref_thumb", [("p", path)]) else { return }
            ImageLoader.shared.load(u) { i in img = i }
        }
    }
}

/// Thumbnail grid of refs: tap picks, tap the picked one again clears. Filter by character.
/// #100: hold a ref = copy it to the PC clipboard, or copy + paste + Alt+C there.
struct GenRefGrid: View {
    let items: [GenRef]
    @Binding var picked: String
    var filterPrompt = "Filter by character"
    @State private var query = ""
    @State private var showAll = false
    @State private var status = ""
    private let perRow = 5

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
            // #109: not a LazyVGrid. Inside a Form row a lazy grid changes its height as tiles appear, the
            // Form re-measures the row, and UIKit aborts on the endless relayout (crash 2026-12-09, Show all).
            // Fixed rows of 5 have one height from the start.
            let list = shown
            VStack(spacing: 6) {
                ForEach(Array(stride(from: 0, to: list.count, by: perRow)), id: \.self) { start in
                    let row = list[start..<min(start + perRow, list.count)]
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(row) { r in tile(r) }
                        // last row: empty slots keep the tiles the same width as the rows above
                        ForEach(0..<(perRow - row.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
            if !showAll && query.isEmpty && items.count > 24 {
                Button("Show all \(items.count)") { showAll = true }.font(.footnote)
            }
            if !status.isEmpty {
                Text(status).font(.caption).foregroundColor(.secondary).accessibilityIdentifier("genref-status")
            }
        }
    }

    private func tile(_ r: GenRef) -> some View {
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
        // #106: inside a Form row the default lift previewed the whole ref grid (tiny mosaic);
        // a preview of its own shows just this ref, large
        .contextMenu {
            Button { pc(r, keys: nil) } label: { Label("Copy to PC clip", systemImage: "desktopcomputer") }
            Button { pc(r, keys: "c") } label: { Label("Copy to PC + paste + Alt+C", systemImage: "keyboard") }
        } preview: {
            GenRefPreview(path: r.path, name: r.name)
        }
        .frame(maxWidth: .infinity)
    }

    /// Same route as the viewer's Copy to PC menu (keys "c" = paste, then Alt+C on the PC)
    private func pc(_ r: GenRef, keys: String?) {
        status = "Sending \(r.name) to the PC..."
        Task { @MainActor in
            do {
                var body: [String: Any] = ["path": r.path]
                if let k = keys { body["keys"] = k }
                try await API.postJSON("/copyimage", body)
                status = keys == nil ? "\(r.name): copied on the PC" : "\(r.name): copied, pasted + Alt+C on the PC"
            } catch {
                status = "Copy to PC failed: " + error.localizedDescription
            }
        }
    }
}
