import SwiftUI
import UIKit

/// One displayable block of the parsed prompt.
private struct PromptBlock: Identifiable {
    let id = UUID()
    let title: String
    var text: String
    var sub: String? = nil
    var perLine = false     // Male: one Copy per subgroup line
    var key = ""            // section key (randomizer switch, mix card button)
}

struct PromptSheet: View {
    let row: Row
    var v3: Bool = false

    @State private var info: [String: Any]? = nil
    @State private var err: String? = nil
    @State private var loading = true
    @State private var showOriginal = false            // an edited prompt shows first
    @State private var randomOn: Set<String> = []      // sections showing their ||randomizer|| as typed
    @State private var editing = false
    @State private var confirmRemove = false
    @State private var mixCard: FoundMix?
    @State private var mixNote = ""
    @State private var openSource: PromptRoute?

    struct FoundMix: Identifiable {
        let card: MixCard
        let version: String
        var id: String { version + card.name }
    }

    private var hasEdit: Bool { info?["edited"] is [String: Any] }
    /// What the sheet shows: the edited prompt when there is one (unless Original is picked).
    private var shownInfo: [String: Any]? {
        guard let i = info else { return nil }
        return showOriginal ? i : ((i["edited"] as? [String: Any]) ?? i)
    }
    private func randomTexts(_ i: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in (i["section_random"] as? [String: Any]) ?? [:] {
            if let d = v as? [String: Any], let t = d["random"] as? String, !t.isEmpty { out[k] = t }
        }
        return out
    }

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
                if let info = shownInfo {
                    let random = randomTexts(info)
                    let list = blocks(info)
                    if !random.isEmpty {
                        Section {
                            HStack {
                                Text("All sections").font(.footnote)
                                Spacer()
                                randomSwitch(Binding(
                                    get: { Set(random.keys).isSubset(of: randomOn) },
                                    set: { on in randomOn = on ? randomOn.union(random.keys) : randomOn.subtracting(random.keys) }))
                                    .accessibilityIdentifier("prompt-random-all")
                            }
                        }
                    }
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
                    ForEach(list) { b in
                        let rand = b.key.isEmpty ? nil : random[b.key]
                        let shownText = rand != nil && randomOn.contains(b.key) ? (rand ?? b.text) : b.text
                        Section {
                            if b.perLine {
                                ForEach(Array(shownText.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.enumerated()), id: \.offset) { _, line in
                                    HStack(alignment: .top) {
                                        SelectableText(text: line)
                                        Spacer()
                                        Button("Copy") { Clip.copy(line) }.buttonStyle(.borderless)
                                    }
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 18) {
                                        Spacer()
                                        if b.key == "full" && self.info?["editable"] != nil {
                                            if hasEdit {
                                                Button("Remove edit", role: .destructive) { confirmRemove = true }
                                                    .buttonStyle(.borderless)
                                                    .accessibilityIdentifier("prompt-edit-remove")
                                            }
                                            Button("Edit") { editing = true }.buttonStyle(.borderless)
                                                .accessibilityIdentifier("prompt-edit")
                                        }
                                        Button("Copy") { Clip.copy(shownText) }.buttonStyle(.borderless)
                                    }
                                    SelectableText(text: shownText, edited: b.key == "full" && hasEdit && !showOriginal ? str(self.info?["prompt"]) : nil)
                                    if let s = b.sub, !s.isEmpty {
                                        Text(s).font(.caption2).foregroundColor(.secondary)
                                    }
                                    if b.key == "full" && hasEdit {
                                        Text("Edited copy in use for imports and char gen").font(.caption2).foregroundColor(.orange)
                                    }
                                }
                            }
                        } header: {
                            header(b, hasRandom: rand != nil, mixId: str(info["mix_id"]))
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
        .task { await load() }
        .sheet(isPresented: $editing) {
            PromptEditSheet(path: row.p,
                            text: EditablePrompt(((info?["edited"] as? [String: Any]) ?? info ?? [:])["editable"]),
                            original: EditablePrompt(info?["editable"])) {
                showOriginal = false
                Task { await load() }
            }
        }
        .sheet(item: $mixCard) { f in
            MixDetailSheet(mix: f.card, isV3: f.version == "v3", isV5: f.version == "v5",
                           note: MixCardsStore.shared.note(f.version == "v45" ? "v4.5" : f.version, f.card.name)) { s in
                mixCard = nil
                // let the card close first, then open its images on top
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openSource = PromptRoute(source: s) }
            }
        }
        .fullScreenCover(item: $openSource) { r in PromptIdScreen(start: r.source) { openSource = nil } }
        .confirmationDialog("Remove the edited prompt?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove edit", role: .destructive) {
                Task { @MainActor in
                    do { try await API.postJSON("/prompt_edit", ["p": row.p, "remove": true]) }
                    catch { err = "Remove failed: " + error.localizedDescription }
                    await load()
                }
            }
        } message: { Text("Imports and char gen use the original prompt again.") }
    }

    private func load() async {
        do { info = try await API.promptJSON(row.p, v3: v3) }
        catch { err = error.localizedDescription }
        loading = false
    }

    private func randomSwitch(_ on: Binding<Bool>) -> some View {
        Picker("Randomizer", selection: on) {
            Text("Actual").tag(false)
            Text("Random").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 150)
    }

    /// Section title, with the section's own switch or button on the right.
    @ViewBuilder
    private func header(_ b: PromptBlock, hasRandom: Bool, mixId: String) -> some View {
        HStack(spacing: 8) {
            Text(b.title)
            Spacer()
            if b.key == "artist_mix" && !mixId.isEmpty {
                Button(mixNote.isEmpty ? "Mix card \(mixId) ›" : mixNote) { findMix(mixId) }
                    .font(.footnote)
                    .textCase(nil)
                    .accessibilityIdentifier("prompt-mixcard")
            }
            if hasRandom {
                randomSwitch(Binding(get: { randomOn.contains(b.key) },
                                     set: { on in if on { randomOn.insert(b.key) } else { randomOn.remove(b.key) } }))
                    .textCase(nil)
                    .accessibilityIdentifier("prompt-random-" + b.key)
            }
            if b.key == "full" && hasEdit {
                Picker("Version", selection: $showOriginal) {
                    Text("Original").tag(true)
                    Text("Edited").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                .textCase(nil)
                .accessibilityIdentifier("prompt-edit-switch")
            }
        }
    }

    /// #107: the mix's card page, in the version the image is from (then the other 4.5 sets).
    private func findMix(_ id: String) {
        let versions = v3 ? (API.v5 ? ["v5", "v3"] : ["v3", "v5"]) : (API.v5 ? ["v5"] : ["v45", "v45c", "v4"])
        mixNote = "Looking..."
        Task { @MainActor in
            if let (c, v) = await MixCardsStore.shared.find(id, versions: versions) {
                mixNote = ""
                mixCard = FoundMix(card: c, version: v)
            } else {
                mixNote = "No card for \(id)"
            }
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
            if !text.isEmpty { out.append(PromptBlock(title: title, text: text, sub: sub, perLine: key == "male", key: key)) }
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
        if !full.isEmpty { out.append(PromptBlock(title: "Full prompt", text: full, key: "full")) }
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
    /// Full prompt of an edited image: lines this text does not have are shown in orange
    var edited: String? = nil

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
        guard let orig = edited else {
            if v.text != text || v.textColor != .label {
                v.attributedText = nil
                v.font = .preferredFont(forTextStyle: .footnote)
                v.textColor = .label
                v.text = text
            }
            return
        }
        let old = Set(orig.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) })
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        let out = NSMutableAttributedString()
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(NSAttributedString(string: (i > 0 ? "\n" : "") + line,
                                          attributes: [.font: font, .foregroundColor: old.contains(t) ? UIColor.label : UIColor.systemOrange]))
        }
        if v.attributedText != out { v.attributedText = out }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? UIScreen.main.bounds.width
        return CGSize(width: w, height: uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
    }
}
