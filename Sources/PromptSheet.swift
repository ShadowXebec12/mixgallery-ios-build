import SwiftUI
import UIKit

/// One displayable block of the parsed prompt.
private struct PromptBlock: Identifiable {
    let id = UUID()
    let title: String
    var text: String
    var sub: String? = nil
    var perLine = false     // Male: one Copy per subgroup line
}

struct PromptSheet: View {
    let row: Row
    var v3: Bool = false

    @State private var info: [String: Any]? = nil
    @State private var err: String? = nil
    @State private var loading = true

    // main sections in reading order; everything else goes under "More"
    private static let order: [(key: String, title: String)] = [
        ("artist_mix", "Artist mix"), ("character", "Character"), ("male", "Male"),
        ("body", "Body"), ("pose", "Pose"), ("sex_acts", "Sex acts"), ("face", "Face"),
        ("clothes", "Clothes"), ("scene", "Scene / background"), ("style", "Style"),
        ("quality", "Quality"), ("age", "Age"), ("skin", "Skin"), ("skin_tone", "Skin tone"),
        ("other", "Other"),
    ]
    private static let hidden: Set<String> = [
        "main", "seed", "request_type", "params", "comment_pretty", "chunks_used", "randomizer_choices",
        "body_section", "body_pose", "actual", "char_boxes", "negative", "uc", "negative_weights",
    ]

    var body: some View {
        NavigationStack {
            List {
                if let err = err {
                    Text(err).foregroundColor(.red)
                } else if loading {
                    ProgressView()
                }
                if let info = info {
                    Section("Quick copy") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickCopies(info), id: \.0) { item in
                                    Button(item.0) { Clip.copy(item.1) }
                                        .buttonStyle(.bordered)
                                        .font(.footnote)
                                }
                            }
                        }
                    }
                    ForEach(blocks(info)) { b in
                        Section(b.title) {
                            if b.perLine {
                                ForEach(Array(b.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.enumerated()), id: \.offset) { _, line in
                                    HStack(alignment: .top) {
                                        SelectableText(text: line)
                                        Spacer()
                                        Button("Copy") { Clip.copy(line) }.buttonStyle(.borderless)
                                    }
                                }
                            } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Spacer()
                                    Button("Copy") { Clip.copy(b.text) }.buttonStyle(.borderless)
                                }
                                SelectableText(text: b.text)     // drag-select part of a section (#74 item 4)
                                if let s = b.sub, !s.isEmpty {
                                    Text(s).font(.caption2).foregroundColor(.secondary)
                                }
                            }
                            }
                        }
                    }
                    Section("Image") {
                        field("File", row.n)
                        field("Seed", str(info["seed"]))
                        field("Mix id", str(info["mix_id"]))
                        field("Character", str(info["character"]))
                        field("Prompt id", str(info["prompt_id"]))
                        if !row.labels.isEmpty { field("Labels", row.labels.joined(separator: ", ")) }
                    }
                }
            }
            .navigationTitle("Prompt")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            do { info = try await API.promptJSON(row.p, v3: v3) }
            catch { err = error.localizedDescription }
            loading = false
        }
    }

    /// The web gallery's copy buttons: Copy prompt, Seed, Body only, Body + pose, Mix, Mix ID, Hash, Cleaned, Copy actual.
    private func quickCopies(_ info: [String: Any]) -> [(String, String)] {
        let s = (info["sections"] as? [String: Any]) ?? [:]
        let boxes = ((s["char_boxes"] as? [[String: Any]]) ?? []).map { str($0["text"]) }.filter { !$0.isEmpty }
        let full = ([str(info["prompt"])] + boxes).filter { !$0.isEmpty }.joined(separator: "\n")
        let actual = (s["actual"] as? [String: Any]) ?? [:]
        let actualBoxes = ((actual["char_boxes"] as? [[String: Any]]) ?? []).map { str($0["text"]) }.filter { !$0.isEmpty }
        let actualText = ([str(actual["text"])] + actualBoxes).filter { !$0.isEmpty }.joined(separator: "\n")
        let all: [(String, String)] = [
            ("Copy prompt", full),
            ("Seed", str(info["seed"]).isEmpty ? (row.s ?? "") : str(info["seed"])),
            ("Body only", str(s["body"])),
            ("Body + pose", str(s["body_pose"])),
            ("Mix", str((s["artist_mix"] as? [String: Any])?["text"])),
            ("Mix ID", str(info["mix_id"])),
            ("Hash", str(info["signed_hash"])),
            ("Cleaned", str(s["cleaned"])),
            ("Copy actual", actualText),
        ]
        return all.filter { !$0.1.isEmpty }
    }

    // MARK: building the readable blocks

    private func blocks(_ info: [String: Any]) -> [PromptBlock] {
        var out: [PromptBlock] = []
        let secs = (info["sections"] as? [String: Any]) ?? [:]
        var used = Set<String>()

        for (key, _) in Self.order { used.insert(key) }
        // the user's own order from Settings > Order > Prompt sections
        for key in OrderList.promptSections.visible {
            let title = OrderList.promptSections.name(key)
            guard let v = secs[key] else { continue }
            let (text, sub) = render(v)
            if !text.isEmpty { out.append(PromptBlock(title: title, text: text, sub: sub, perLine: key == "male")) }
        }

        // character boxes: one block per box, with its gender
        if let boxes = secs["char_boxes"] as? [[String: Any]] {
            for (i, b) in boxes.enumerated() {
                let t = str(b["text"])
                if t.isEmpty { continue }
                let g = str(b["gender"])
                out.append(PromptBlock(title: "Character box \(i + 1)" + (g.isEmpty ? "" : " (\(g))"), text: t))
            }
        }

        // everything else that is a plain readable string
        for key in secs.keys.sorted() where !used.contains(key) && !Self.hidden.contains(key) {
            let (text, sub) = render(secs[key] as Any)
            if !text.isEmpty { out.append(PromptBlock(title: key.replacingOccurrences(of: "_", with: " ").capitalized,
                                                     text: text, sub: sub)) }
        }

        let neg = str(secs["negative"]).isEmpty ? str(info["negative"]) : str(secs["negative"])
        if !neg.isEmpty { out.append(PromptBlock(title: "Negative", text: neg)) }

        // V3 prompts are written as one comma-separated line, so their sections must read that way
        // too - the v4.5 one-tag-per-line layout is wrong for them. Full prompt stays verbatim.
        if v3 {
            out = out.map { b in
                var b = b
                b.text = Self.commaJoined(b.text)
                return b
            }
        }

        let full = str(info["prompt"])
        if !full.isEmpty { out.append(PromptBlock(title: "Full prompt", text: full)) }
        return out
    }

    /// Collapse any line breaks into a single comma-separated line, without touching the tags
    /// themselves - V3 weight braces ({{{...}}}, [...]) must survive exactly as stored.
    static func commaJoined(_ s: String) -> String {
        let parts = s
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            // a line that already ends in a comma must not gain a second one
            .map { $0.hasSuffix(",") ? String($0.dropLast()).trimmingCharacters(in: .whitespaces) : $0 }
            .filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }

    /// Turn any section value into readable text (never raw JSON). Returns (text, optional sub line).
    private func render(_ v: Any) -> (String, String?) {
        if let s = v as? String { return (s.trimmingCharacters(in: .whitespacesAndNewlines), nil) }
        if let n = v as? NSNumber { return (n.stringValue, nil) }
        if let d = v as? [String: Any] {
            let text = str(d["text"])
            if let seq = d["sequence"] as? [Any], !seq.isEmpty {
                return (text, "Artists: " + seq.map { str($0) }.joined(separator: ", "))
            }
            if !text.isEmpty { return (text, nil) }
            // dict without text: show simple "key: value" lines for scalar entries only
            let lines = d.keys.sorted().compactMap { k -> String? in
                let s = str(d[k]); return s.isEmpty ? nil : "\(k): \(s)"
            }
            return (lines.joined(separator: "\n"), nil)
        }
        if let a = v as? [Any] {
            let parts = a.map { item -> String in
                if let d = item as? [String: Any] {
                    let t = str(d["text"])
                    let g = str(d["gender"])
                    return g.isEmpty ? t : "[\(g)] \(t)"
                }
                return str(item)
            }.filter { !$0.isEmpty }
            return (parts.joined(separator: "\n\n"), nil)
        }
        return ("", nil)
    }

    @ViewBuilder
    private func field(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack {
                Text(title).foregroundColor(.secondary)
                Spacer()
                Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
                Button("Copy") { Clip.copy(value) }.buttonStyle(.borderless)
            }
            .font(.footnote)
        }
    }

    /// Scalar to string; collections of scalars joined with commas; anything else empty.
    private func str(_ v: Any?) -> String {
        guard let v = v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let a = v as? [Any] { return a.map { str($0) }.filter { !$0.isEmpty }.joined(separator: ", ") }
        return ""
    }
}


/// Read-only text you can drag-select part of (SwiftUI's textSelection only copies the whole block).
struct SelectableText: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.isScrollEnabled = false
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.font = .preferredFont(forTextStyle: .footnote)
        v.textColor = .label
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        if v.text != text { v.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? UIScreen.main.bounds.width
        return CGSize(width: w, height: uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
    }
}
