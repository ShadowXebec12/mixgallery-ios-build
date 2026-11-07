import SwiftUI

/// Images to play as a slideshow (current selection or a saved slideshow txt on the PC).
struct SlidePlay: Identifiable {
    let id = UUID()
    let rows: [Row]
    var v3 = false
}

struct SavedSlideshow: Decodable, Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

private struct SlideshowPaths: Decodable { let paths: [String] }

enum Slideshows {
    /// Saves the paths as slideshow_<date>_<name>.txt in temp file lists\mix gallery slideshow txts.
    static func save(name: String, paths: [String]) async -> String {
        let clean = name.replacingOccurrences(of: ":", with: "")
        do {
            let r = try await API.postJSON("/slideshow_save", ["name": clean, "paths": paths])
            return "Saved " + ((r["name"] as? String) ?? "slideshow")
        } catch {
            return "Save failed: " + error.localizedDescription
        }
    }
}

/// Settings > Slideshows: the saved txts, newest first. Tap one to play it.
struct SlideshowsView: View {
    @State private var list: [SavedSlideshow] = []
    @State private var error = ""
    @State private var loading = true
    @State private var play: SlidePlay?

    var body: some View {
        List {
            if !error.isEmpty { Text(error).foregroundColor(.secondary) }
            if !loading && list.isEmpty && error.isEmpty {
                Text("No slideshows yet. Select images, then More > Save as slideshow.").foregroundColor(.secondary)
            }
            ForEach(list) { s in
                Button { open(s) } label: {
                    HStack {
                        Text(s.name.replacingOccurrences(of: ".txt", with: "")).foregroundColor(.primary)
                        Spacer()
                        Text("\(s.count)").foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Slideshows")
        .overlay { if loading { ProgressView() } }
        .task { await load() }
        .refreshable { await load() }
        .fullScreenCover(item: $play) { p in
            ViewerRepresentable(rows: p.rows, start: 0, isV3: p.v3, autoplay: true, onClose: { play = nil })
                .ignoresSafeArea()
        }
    }

    private func load() async {
        do {
            list = try await API.get([SavedSlideshow].self, "/slideshows")
            error = ""
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func open(_ s: SavedSlideshow) {
        Task { @MainActor in
            do {
                let r = try await API.get(SlideshowPaths.self, "/slideshow", ["name": s.name])
                guard !r.paths.isEmpty else { error = "That slideshow is empty"; return }
                play = SlidePlay(rows: r.paths.map { Row(path: $0) }, v3: s.name.lowercased().contains("v3"))
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
