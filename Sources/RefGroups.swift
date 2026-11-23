import SwiftUI
import UIKit

/// Char refs of a NAI website gen, from the gallery server (/web_ref_info).
struct WebRef: Decodable {
    let hash: String
    let id: String
    let char: String
    let count: Int
    let path: String
}

struct WebRefInfo: Decodable {
    let refs: [WebRef]
}

struct WebRefVariant: Decodable, Hashable, Identifiable {
    let key: String
    let title: String
    let count: Int
    var id: String { key }
}

struct WebRefGroupRow: Decodable, Hashable, Identifiable {
    let p: String
    let n: String
    let h: String
    let v: String
    var id: String { p }

    var row: Row {
        var r = Row(path: p)
        r.h = h
        return r
    }
}

struct WebRefGroup: Decodable {
    let id: String
    let char: String
    let total: Int
    let variants: [WebRefVariant]
    let rows: [WebRefGroupRow]
}

private struct RefGroupTile: View {
    let path: String
    @State private var img: UIImage?
    @State private var token: ThumbToken?

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img = img {
                Image(uiImage: img).resizable().scaledToFill()
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
        .contentShape(Rectangle())
        .onAppear {
            guard img == nil else { return }
            token = ImageLoader.shared.thumb(path) { img = $0 }
        }
        .onDisappear { token = nil }
    }
}

/// Every gen with this ref + character. Pills split gens that also used another ref.
struct RefGroupSheet: View {
    let groupID: String
    let onOpen: ([Row], Int) -> Void
    @State private var group: WebRefGroup?
    @State private var picked = ""
    @State private var error: String?
    private let cols = [GridItem(.adaptive(minimum: 88), spacing: 3)]

    private var shown: [WebRefGroupRow] {
        guard let g = group else { return [] }
        if picked.isEmpty { return g.rows }
        let want = picked == "=" ? "" : picked
        return g.rows.filter { $0.v == want }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let g = group {
                Text("Ref \(g.id)  \(g.char)").font(.headline).lineLimit(1)
                Text("\(shown.count) images").font(.footnote).foregroundColor(.secondary)
                if g.variants.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(g.variants) { v in
                                Button("\(v.title) \(v.count)") { picked = v.key }
                                    .font(.footnote)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(picked == v.key ? Color.accentColor : Color.white.opacity(0.12))
                                    .foregroundColor(.white)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 3) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                            Button {
                                onOpen(shown.map(\.row), i)
                            } label: {
                                RefGroupTile(path: r.p)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if let e = error {
                Text(e).font(.footnote).foregroundColor(.secondary)
                Spacer()
            } else {
                ProgressView().frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 16)
        .task {
            do {
                group = try await API.get(WebRefGroup.self, "/web_ref_group", ["id": groupID])
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
