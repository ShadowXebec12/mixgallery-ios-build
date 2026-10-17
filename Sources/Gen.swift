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

    private func f2(_ v: Double) -> String { String(format: "%.2f", v) }

    /// The options of the last gen started from the Generate sheet (issue #14: "generate again").
    static var last: GenOptions? {
        guard let d = UserDefaults.standard.data(forKey: "lastGenOptions") else { return nil }
        return try? JSONDecoder().decode(GenOptions.self, from: d)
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
    @StateObject private var mixStore = MixStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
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
                    Text(opts.preset.help + "  " + "\(rows.count) image\(rows.count == 1 ? "" : "s").")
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

                if opts.preset == .i2iRef {
                    Section("Character reference") {
                        Toggle("Use the base image as character reference", isOn: $opts.cref)
                    }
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
            .navigationTitle("Generate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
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

    private func start() {
        sending = true
        let o = opts
        UserDefaults.standard.set(o.strength, forKey: "i2iStrength")
        GenOptions.saveLast(o)
        Task { @MainActor in
            let msg = await GenService.send(rows: rows, pose: pose, opts: o)
            sending = false
            onDone(msg)
            dismiss()
        }
    }
}
