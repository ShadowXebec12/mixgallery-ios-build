import SwiftUI

extension Notification.Name {
    /// userInfo["text"]: a status line to toast (gen started / queued / finished).
    static let genStatus = Notification.Name("genStatus")
}

// MARK: - Options (the same body the web gallery POSTs to /regen)

struct GenOptions: Equatable, Codable {
    enum Preset: String, CaseIterable, Identifiable, Codable {
        case regen, actual, i2i, charRef, i2iRef, perChar
        var id: String { rawValue }
        var title: String {
            switch self {
            case .regen: return "Regen"
            case .actual: return "Regen actual"
            case .i2i: return "i2i"
            case .charRef: return "Char ref"
            case .i2iRef: return "i2i + ref"
            case .perChar: return "Regen per character"
            }
        }
        var help: String {
            switch self {
            case .regen: return "Full gen from this image's prompt."
            case .actual: return "Full gen using the actual prompt as generated."
            case .i2i: return "Image to image at the chosen strength."
            case .charRef: return "Full gen with this image as the character reference."
            case .i2iRef: return "i2i with the actual prompt, optional character reference."
            case .perChar: return "One full gen per picked character."
            }
        }
        static func available(v3: Bool) -> [Preset] { v3 ? [.regen, .i2i] : Preset.allCases }
    }

    var preset: Preset = .regen
    var char = ""
    var charVerbatim = false
    var chars: [String] = []
    var mixId = ""
    var strength: Double = GenDefaults.i2iStrength
    var sameSeed = false
    var cref = false
    var crefMode: String = GenDefaults.crefMode
    var crefStrength: Double = GenDefaults.crefStrength
    var crefFidelity: Double = GenDefaults.crefFidelity
    // per-gen extras (same fields the phone Shortcut / Discord preset path sends to /regen)
    var model = "source"          // source | v4.5 | v5
    var vibe = false              // this image as vibe transfer
    var vibeStrength: Double = 0.6
    var minimal = false           // only the character and mix change
    var extraUC = ""              // appended to the source UC for this gen
    var extraTags = ""
    var extraTarget = "main"      // main | female | male
    var count = 1                 // N gens of this image (char gen's own repeat)

    init() {}

    /// Tolerant decode: a save from an older build (missing a field added later) still loads, with
    /// defaults for the missing fields. The synthesized decoder threw on any missing key, so the
    /// last settings silently never prefilled and "Use last settings" never showed.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ dflt: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? dflt }
        let z = GenOptions()
        preset = v(.preset, z.preset); char = v(.char, z.char); charVerbatim = v(.charVerbatim, z.charVerbatim)
        chars = v(.chars, z.chars); mixId = v(.mixId, z.mixId); strength = v(.strength, z.strength)
        sameSeed = v(.sameSeed, z.sameSeed); cref = v(.cref, z.cref); crefMode = v(.crefMode, z.crefMode)
        crefStrength = v(.crefStrength, z.crefStrength); crefFidelity = v(.crefFidelity, z.crefFidelity)
        model = v(.model, z.model); vibe = v(.vibe, z.vibe); vibeStrength = v(.vibeStrength, z.vibeStrength)
        minimal = v(.minimal, z.minimal); extraUC = v(.extraUC, z.extraUC); extraTags = v(.extraTags, z.extraTags)
        extraTarget = v(.extraTarget, z.extraTarget); count = v(.count, z.count)
    }

    private func f2(_ v: Double) -> String { String(format: "%.2f", v) }

    /// The options of the last gen started from the Generate sheet (issue #14: "generate again").
    static var last: GenOptions? {
        guard let d = UserDefaults.standard.data(forKey: "lastGenOptions") else { return nil }
        return try? JSONDecoder().decode(GenOptions.self, from: d)
    }
    /// The last options for this version: a mode it lacks (e.g. Regen actual in V3) falls back to Regen
    static func last(v3: Bool) -> GenOptions? {
        guard var o = last else { return nil }
        if !Preset.available(v3: v3).contains(o.preset) { o.preset = .regen }
        return o
    }
    static func saveLast(_ o: GenOptions) {
        if let d = try? JSONEncoder().encode(o) { UserDefaults.standard.set(d, forKey: "lastGenOptions") }
    }

    /// Short line for the menu: mode, character, mix, strength.
    var summary: String {
        var parts = [preset.title]
        if preset == .perChar { parts.append("\(chars.count) chars") } else if !char.isEmpty && preset != .i2i { parts.append(char) }
        if !mixId.isEmpty && preset != .i2i { parts.append("mix " + mixId) }
        if preset == .i2i || preset == .i2iRef { parts.append(f2(strength)) }
        return parts.joined(separator: ", ")
    }

    /// One request body per gen for this image.
    func bodies(path: String, pose: String) -> [[String: Any]] {
        var base: [String: Any] = ["p": path, "pose": pose]
        if !mixId.isEmpty { base["mix_id"] = mixId }
        if model != "source" { base["model"] = model }
        if vibe { base["vibe"] = 1; base["vibe_strength"] = f2(vibeStrength) }
        if minimal { base["minimal"] = 1 }
        if !extraUC.trimmingCharacters(in: .whitespaces).isEmpty { base["uc"] = extraUC }
        if !extraTags.trimmingCharacters(in: .whitespaces).isEmpty {
            base["extra_tags"] = extraTags
            base["extra_tags_target"] = extraTarget
        }
        if count > 1 { base["count"] = String(count) }
        func withChar(_ b: [String: Any]) -> [String: Any] {
            var o = b
            if !char.isEmpty {
                o["char"] = char
                if charVerbatim { o["char_verbatim"] = 1 }
            }
            return o
        }
        switch preset {
        case .regen:
            var b = withChar(base)
            b["mode"] = "full"
            if sameSeed && !char.isEmpty { b["same_seed"] = 1 }
            return [b]
        case .actual:
            var b = withChar(base)
            b["mode"] = "actual"
            return [b]
        case .i2i:
            var b = base
            b["mode"] = "i2i"
            b["strength"] = f2(strength)
            return [b]
        case .charRef:
            var b = withChar(base)
            b["mode"] = "full"
            b["cref"] = 1
            b["cref_mode"] = crefMode
            b["cref_strength"] = f2(crefStrength)
            b["cref_fidelity"] = f2(crefFidelity)
            b["cref_info"] = "1.0"
            return [b]
        case .i2iRef:
            var b = withChar(base)
            b["mode"] = "i2i"
            b["strength"] = f2(strength)
            if cref {
                b["cref"] = 1
                b["cref_mode"] = crefMode
                b["cref_strength"] = f2(crefStrength)
                b["cref_fidelity"] = f2(crefFidelity)
            }
            return [b]
        case .perChar:
            return chars.map { c in
                var b = base
                b["mode"] = "full"
                b["char"] = c
                return b
            }
        }
    }
}

/// Remembered generation defaults (editable in Settings).
enum GenDefaults {
    private static func d(_ key: String, _ fallback: Double) -> Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? v : fallback
    }
    static var i2iStrength: Double { d("i2iStrength", 0.78) }
    static var crefStrength: Double { d("crefStrength", 1.0) }
    static var crefFidelity: Double { d("crefFidelity", 1.0) }
    static var crefMode: String { UserDefaults.standard.string(forKey: "crefMode") ?? "character" }
    static let crefModes = ["character", "character&style", "style"]
}

// MARK: - Sending and status watching

@MainActor
enum GenService {
    private static var watching = false

    static func announce(_ text: String) {
        NotificationCenter.default.post(name: .genStatus, object: nil, userInfo: ["text": text])
    }

    /// Queue the gens (sequentially, like the web gallery) and return a one-line result.
    static func send(rows: [Row], pose: String, opts: GenOptions) async -> String {
        var ok = 0
        var failed = 0
        var lastErr = ""
        var started = ""
        if rows.count > 1 {
            // Many images: ONE /regen_many request per body variant -> server makes one char gen job
            // (per v3/v5 group), so a single stop/kill stops the whole selection.
            let per = rows.map { opts.bodies(path: $0.p, pose: pose) }
            for i in 0..<(per.first?.count ?? 0) {
                var body = per[0][i]
                body.removeValue(forKey: "p")
                body["paths"] = per.compactMap { $0.count > i ? ($0[i]["p"] as? String) : nil }
                do {
                    let d = try await API.postJSON("/regen_many", body, timeout: 120)
                    if (d["ok"] as? Bool) == false {
                        failed += rows.count; lastErr = (d["error"] as? String) ?? "failed"
                    } else { ok += (d["queued"] as? Int) ?? rows.count }
                } catch {
                    failed += rows.count
                    lastErr = error.localizedDescription
                }
            }
            if ok > 0 { watch() }
            if failed == 0 { return "\(opts.preset.title): \(ok) queued as one job" }
            return "\(opts.preset.title): \(ok) queued, \(failed) failed (\(lastErr))"
        }
        for r in rows {
            for body in opts.bodies(path: r.p, pose: pose) {
                do {
                    let d = try await API.postJSON("/regen", body, timeout: 120)
                    ok += 1
                    if let q = d["queued"] { started = "queued #\(q)" } else { started = "started" }
                } catch {
                    failed += 1
                    lastErr = error.localizedDescription
                }
            }
        }
        if ok > 0 { watch() }
        if ok + failed == 0 { return "\(opts.preset.title): nothing to send" }
        if failed == 0 { return "\(opts.preset.title): \(ok) \(ok == 1 ? started : "queued")" }
        return "\(opts.preset.title): \(ok) queued, \(failed) failed (\(lastErr))"
    }

    /// Poll /regen_status until the queue is idle, then announce it. One watcher at a time.
    static func watch() {
        guard !watching else { return }
        watching = true
        Task { @MainActor in
            defer { watching = false }
            var sawRunning = false
            for _ in 0..<300 {          // 4 s x 300 = 20 min ceiling
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let any = try? await API.getAny("/regen_status"), let d = any as? [String: Any] else { continue }
                let running = (d["running"] as? Bool) ?? false
                let queue = (d["queue"] as? Int) ?? 0
                if running || queue > 0 { sawRunning = true; continue }
                if sawRunning { announce("Gen finished") }
                return
            }
        }
    }
}

// MARK: - The generate sheet (single image or a batch)

struct GenSheet: View {
    let rows: [Row]
    let pose: String
    let v3: Bool
    let onDone: (String) -> Void

    @State private var opts = GenOptions()
    @State private var typedChar = ""
    @State private var showCharPicker = false
    @State private var showMixPicker = false
    @State private var roster: [String] = []
    @State private var rosterFilter = ""
    @State private var sending = false
    @State private var tab = "Basic"
    @State private var lastResult = ""
    @State private var showPresets = false
    /// Gen with the images queued for later (viewer / grid "Queue for later") instead of these rows (#78).
    @State private var useQueued = false
    @ObservedObject private var queue = JobQueue.shared
    @StateObject private var mixStore = MixStore.shared

    private var genRows: [Row] { useQueued ? queue.paths.map { Row(path: $0) } : rows }
    @Environment(\.dismiss) private var dismiss
    /// The viewer shows this sheet in a UIKit host, where SwiftUI's dismiss() does nothing, so the
    /// sheet stayed open after Start there. The viewer passes its own close; the grid's .sheet uses dismiss.
    var onClose: (() -> Void)? = nil

    private func close() {
        if let c = onClose { c() } else { dismiss() }
    }

    /// #90: the sheet opens with the last gen's options (character, mix, settings) already filled in
    init(rows: [Row], pose: String, v3: Bool, onClose: (() -> Void)? = nil, onDone: @escaping (String) -> Void) {
        self.rows = rows
        self.pose = pose
        self.v3 = v3
        self.onClose = onClose
        self.onDone = onDone
        if let last = GenOptions.last(v3: v3) {          // last settings always prefill
            _opts = State(initialValue: last)
            _typedChar = State(initialValue: last.charVerbatim ? last.char : "")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Tab", selection: $tab) {
                    ForEach(["Basic", "UC / Negs", "Template", "Cards", "Count"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .accessibilityIdentifier("gen-tabs")
                switch tab {
                case "UC / Negs": GenUCTab()
                case "Template": GenTemplateTab()
                case "Cards": GenCardsTab()
                case "Count": GenCountTab()
                default: basicForm
                }
            }
            .navigationTitle("Generate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(lastResult.isEmpty ? "Cancel" : "Done") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending..." : "Start") { start() }
                        .disabled(sending || (opts.preset == .perChar && opts.chars.isEmpty))
                        .accessibilityIdentifier("gen-start")
                }
            }
            .sheet(isPresented: $showCharPicker) {
                MultiCharPicker(title: "Regen as character", picked: .constant([]),
                                onSingle: { name in opts.char = name; opts.charVerbatim = false })
            }
            .sheet(isPresented: $showMixPicker) {
                MixPickerSheet(onPick: { id in opts.mixId = id })
            }
            .sheet(isPresented: $showPresets) {
                PresetPickerSheet { name in
                    let paths = genRows.map { $0.p }
                    // #90: the sheet closes; the result comes as a toast
                    let done = onDone
                    Task { @MainActor in done(await GenService.sendPresetBatch(paths: paths, preset: name)) }
                    close()
                }
            }
        }
        .task {
            await mixStore.load()
            var names: [String] = []
            if let c = try? await API.get(CrefsResponse.self, "/crefs") { names += c.chars.map { $0.name } }
            if let g = try? await API.get(GenCharsResponse.self, "/genchars") {
                names += g.all.filter { !$0.lowercased().hasPrefix("custom char") }
            }
            var seen = Set<String>()
            roster = names.filter { seen.insert($0.lowercased()).inserted }
        }
    }

    private var basicForm: some View {
            Form {
                if !lastResult.isEmpty {
                    Section { Text(lastResult).font(.footnote).accessibilityIdentifier("gen-result") }
                }
                if !queue.paths.isEmpty {
                    Section {
                        Toggle("Use queued images (\(queue.paths.count))", isOn: $useQueued)
                            .accessibilityIdentifier("gen-usequeued")
                    } footer: {
                        Text(useQueued ? "Generates from the images you queued for later, not the current image." : "")
                    }
                }
                Section {
                    Button("Use Discord preset...") { showPresets = true }
                        .accessibilityIdentifier("gen-preset")
                }
                if let last = GenOptions.last, GenOptions.Preset.available(v3: v3).contains(last.preset) {
                    Section {
                        Button("Use last settings: " + last.summary) { opts = last }
                            .accessibilityIdentifier("gen-use-last")
                    }
                }
                Section {
                    Picker("Mode", selection: $opts.preset) {
                        ForEach(GenOptions.Preset.available(v3: v3)) { p in Text(p.title).tag(p) }
                    }
                    .accessibilityIdentifier("gen-mode")
                } footer: {
                    Text(opts.preset.help + "  " + "\(genRows.count) image\(genRows.count == 1 ? "" : "s").")
                }

                if opts.preset == .perChar {
                    Section("Characters (\(opts.chars.count) picked)") {
                        TextField("Filter", text: $rosterFilter)
                            .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                        ForEach(roster.filter { rosterFilter.isEmpty || $0.localizedCaseInsensitiveContains(rosterFilter) }, id: \.self) { n in
                            Button {
                                if let i = opts.chars.firstIndex(of: n) { opts.chars.remove(at: i) } else { opts.chars.append(n) }
                            } label: {
                                HStack {
                                    Image(systemName: opts.chars.contains(n) ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(opts.chars.contains(n) ? .green : .secondary)
                                    Text(n)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if opts.preset != .i2i {
                    Section("Character") {
                        HStack {
                            Text(opts.char.isEmpty ? "Keep source" : opts.char)
                                .foregroundColor(opts.char.isEmpty ? .secondary : .primary)
                            Spacer()
                            if !opts.char.isEmpty { Button("Clear") { opts.char = ""; opts.charVerbatim = false; typedChar = "" } }
                            Button("Pick...") { showCharPicker = true }
                                .accessibilityIdentifier("gen-pick-char")
                        }
                        HStack {
                            TextField("or type a name (used verbatim)", text: $typedChar)
                                .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                            Button("Use") {
                                let t = typedChar.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !t.isEmpty { opts.char = t; opts.charVerbatim = true }
                            }
                        }
                        if opts.preset == .regen && !opts.char.isEmpty {
                            Toggle("Keep the same seed", isOn: $opts.sameSeed)
                        }
                    }
                }

                if opts.preset != .i2i {
                    Section("Mix") {
                        HStack {
                            Text(opts.mixId.isEmpty ? "Keep source" : mixStore.title(for: opts.mixId))
                                .foregroundColor(opts.mixId.isEmpty ? .secondary : .primary)
                            Spacer()
                            if !opts.mixId.isEmpty { Button("Clear") { opts.mixId = "" } }
                            Button("Pick...") { showMixPicker = true }
                                .accessibilityIdentifier("gen-pick-mix")
                        }
                    }
                }

                if opts.preset == .i2i || opts.preset == .i2iRef {
                    Section("i2i strength: " + String(format: "%.2f", opts.strength)) {
                        Slider(value: $opts.strength, in: 0.05...0.99, step: 0.01)
                            .accessibilityIdentifier("gen-strength")
                    }
                }

                // char reference and vibe side by side (#74 item 6)
                if opts.preset == .i2iRef || !v3 {
                    Section("Reference") {
                        if opts.preset == .i2iRef {
                            Toggle("Use the base image as character reference", isOn: $opts.cref)
                        }
                        if !v3 {
                            Toggle("Use this image as vibe", isOn: $opts.vibe)
                            if opts.vibe {
                                VStack(alignment: .leading) {
                                    Text("Vibe strength " + String(format: "%.2f", opts.vibeStrength)).font(.footnote)
                                    Slider(value: $opts.vibeStrength, in: 0...1, step: 0.05)
                                }
                            }
                        }
                    }
                }
                Section {
                    Picker("Model", selection: $opts.model) {
                        Text("Same as source").tag("source")
                        Text("v4.5").tag("v4.5")
                        Text("v5").tag("v5")
                    }
                    Toggle("Minimal (only character and mix change)", isOn: $opts.minimal)
                    Stepper("Repeat: \(opts.count)", value: $opts.count, in: 1...10)
                } header: {
                    Text("This gen only")
                }
                Section("Extra for this gen") {
                    TextField("extra UC (appended to the source UC)", text: $opts.extraUC, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    TextField("extra tags", text: $opts.extraTags, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    Picker("Tags go to", selection: $opts.extraTarget) {
                        Text("Main").tag("main")
                        Text("Female box").tag("female")
                        Text("Male box").tag("male")
                    }
                    .pickerStyle(.segmented)
                }
                if opts.preset == .charRef || (opts.preset == .i2iRef && opts.cref) {
                    Section("Reference settings") {
                        Picker("Mode", selection: $opts.crefMode) {
                            ForEach(GenDefaults.crefModes, id: \.self) { Text($0).tag($0) }
                        }
                        VStack(alignment: .leading) {
                            Text("Strength " + String(format: "%.2f", opts.crefStrength)).font(.footnote)
                            Slider(value: $opts.crefStrength, in: 0...1, step: 0.05)
                        }
                        VStack(alignment: .leading) {
                            Text("Fidelity " + String(format: "%.2f", opts.crefFidelity)).font(.footnote)
                            Slider(value: $opts.crefFidelity, in: 0...1, step: 0.05)
                        }
                    }
                }
            }
    }

    private func start() {
        sending = true
        let o = opts
        UserDefaults.standard.set(o.strength, forKey: "i2iStrength")
        GenOptions.saveLast(o)
        // #90: the sheet closes as soon as the gen is sent off; the result comes as a toast (onDone)
        let rs = genRows, p = pose, done = onDone
        done(o.preset.title + ": sending \(rs.count)...")
        Task { @MainActor in done(await GenService.send(rows: rs, pose: p, opts: o)) }
        close()
    }
}
