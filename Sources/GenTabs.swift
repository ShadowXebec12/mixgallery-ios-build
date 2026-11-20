import SwiftUI

// The Generate page's other tabs. These change the char gen itself (the same settings the Discord
// bot's /uc, /template, /load and on/off commands change), so they stay for later gens too.

/// Which char gen(s) a setting goes to.
enum GenTarget: String, CaseIterable, Identifiable {
    case both, v45, v5
    var id: String { rawValue }
    var title: String { self == .both ? "Both" : (self == .v45 ? "v4.5" : "v5") }
    var accounts: [String] { self == .both ? ["default", "v5"] : [self == .v5 ? "v5" : "default"] }
}

// MARK: - UC / Negs

struct GenUCTab: View {
    @State private var target: GenTarget = .both
    @State private var global = ""
    @State private var mode = "append"
    @State private var neg = ""
    @State private var female = ""
    @State private var male = ""
    @State private var status = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Picker("Char gen", selection: $target) {
                    ForEach(GenTarget.allCases) { t in Text(t.title).tag(t) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("These are the char gen's UC / Negs boxes (Discord /uc). They apply to every gen until changed.")
            }
            box("Global UC", $global, field: "global") {
                Picker("Mode", selection: $mode) {
                    Text("Append").tag("append")
                    Text("Replace").tag("replace")
                }
                .pickerStyle(.segmented)
            }
            box("Main-prompt negatives", $neg, field: "neg") { EmptyView() }
            box("Female box UC", $female, field: "female") { EmptyView() }
            box("Male box UC", $male, field: "male") { EmptyView() }
            if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
        }
        .task(id: target) { await load() }
    }

    private func box<E: View>(_ title: String, _ text: Binding<String>, field: String,
                              @ViewBuilder extra: () -> E) -> some View {
        Section(title) {
            extra()
            TextField("empty", text: text, axis: .vertical)
                .lineLimit(2...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .accessibilityIdentifier("uc-" + field)
            HStack {
                Button("Paste") { if let s = UIPasteboard.general.string { text.wrappedValue = s } }
                Spacer()
                Button("Clear") { text.wrappedValue = "" }
                Spacer()
                Button("Save") { Task { await save(field, text.wrappedValue) } }
                    .accessibilityIdentifier("uc-save-" + field)
            }
            .buttonStyle(.borderless)
        }
    }

    private func load() async {
        guard let d = try? await Chargen.send("ucfield", ["field": "show"], account: target.accounts[0]) else {
            status = "Could not read the UC boxes"
            return
        }
        global = (d["global"] as? String) ?? ""
        mode = (d["global_mode"] as? String) ?? "append"
        neg = (d["neg"] as? String) ?? ""
        female = (d["female"] as? String) ?? ""
        male = (d["male"] as? String) ?? ""
        loaded = true
        status = ""
    }

    private func save(_ field: String, _ value: String) async {
        var args: [String: Any] = ["field": field, "value": value.isEmpty ? "clear" : value]
        if field == "global" { args["mode"] = mode }
        var bad: [String] = []
        for a in target.accounts {
            do { try await Chargen.send("ucfield", args, account: a) } catch { bad.append(a + ": " + error.localizedDescription) }
        }
        status = bad.isEmpty ? "Saved \(field) on " + target.title : "Failed: " + bad.joined(separator: "; ")
    }
}

// MARK: - Count (Discord !count: per-source repeats + chain i2i settings)

/// #90: the char gen's /count settings: how many times EVERY source is generated and the i2i chain
/// (the result is i2i'd again, N steps). They stay for every gen until changed (not this gen only:
/// that is Basic > Repeat).
struct GenCountTab: View {
    @State private var target: GenTarget = .both
    @State private var rep2img = 1
    @State private var repi2i = 1
    @State private var chainStrength = 0.0
    @State private var chainMix = ""
    @State private var finalMix = ""
    @State private var finalStrength = 0.0
    @State private var chainVibe = "off"
    @State private var status = ""
    @State private var showMix: Int?          // 1 = chain mix, 2 = final mix
    @StateObject private var mixStore = MixStore.shared

    var body: some View {
        Form {
            Section {
                Picker("Char gen", selection: $target) {
                    ForEach(GenTarget.allCases) { t in Text(t.title).tag(t) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Discord !count. Applies to every gen of the char gen until changed, not just this one (that is Basic > Repeat).")
            }
            Section("Per source") {
                Stepper("txt2img: \(rep2img) per source", value: $rep2img, in: 1...20)
                    .accessibilityIdentifier("count-rep2img")
                Stepper(repi2i == 1 ? "i2i chain: off" : "i2i chain: \(repi2i) steps", value: $repi2i, in: 1...20)
                    .accessibilityIdentifier("count-repi2i")
            }
            Section {
                VStack(alignment: .leading) {
                    Text(chainStrength == 0 ? "Chain strength: same as the first i2i" : "Chain strength " + String(format: "%.2f", chainStrength))
                        .font(.footnote)
                    Slider(value: $chainStrength, in: 0...1, step: 0.01)
                }
                mixRow("Chain mix (steps 2..N)", chainMix, 1) { chainMix = "" }
                mixRow("Final step mix", finalMix, 2) { finalMix = "" }
                VStack(alignment: .leading) {
                    Text(finalStrength == 0 ? "Final step strength: same as the chain" : "Final step strength " + String(format: "%.2f", finalStrength))
                        .font(.footnote)
                    Slider(value: $finalStrength, in: 0...1, step: 0.01)
                }
                if target != .v5 {
                    Picker("Chain vibe (v4.5)", selection: $chainVibe) {
                        Text("Off").tag("off")
                        Text("First result").tag("first")
                        Text("Previous result").tag("prev")
                    }
                }
            } header: {
                Text("Chain i2i settings")
            }
            Section {
                Button("Save") { Task { await save() } }
                    .accessibilityIdentifier("count-save")
                Button("Reset to 1 / off") {
                    rep2img = 1; repi2i = 1; chainStrength = 0; chainMix = ""; finalMix = ""; finalStrength = 0; chainVibe = "off"
                    Task { await save() }
                }
            }
            if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary).accessibilityIdentifier("count-status") }
        }
        .task(id: target) { await load() }
        .sheet(item: Binding(get: { showMix.map { MixSlot(id: $0) } }, set: { showMix = $0?.id })) { slot in
            MixPickerSheet(onPick: { id in if slot.id == 1 { chainMix = id } else { finalMix = id } })
        }
    }

    private struct MixSlot: Identifiable { let id: Int }

    private func mixRow(_ title: String, _ value: String, _ slot: Int, clear: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote).foregroundColor(.secondary)
                Text(value.isEmpty ? "Same as step 1" : mixStore.title(for: value))
            }
            Spacer()
            if !value.isEmpty { Button("Clear", action: clear).buttonStyle(.borderless) }
            Button("Pick...") { showMix = slot }.buttonStyle(.borderless)
        }
    }

    private func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    private func load() async {
        // an empty value only reads the current settings
        guard let d = try? await Chargen.send("set", ["name": "rep2img", "value": ""], account: target.accounts[0]) else {
            status = "Could not read the count settings"
            return
        }
        rep2img = max(1, Int(num(d["rep2img"])))
        repi2i = max(1, Int(num(d["repi2i"])))
        chainStrength = num(d["chainstrength"])
        chainMix = (d["chainmix"] as? String) ?? ""
        finalMix = (d["chainfinalmix"] as? String) ?? ""
        finalStrength = num(d["chainfinalstrength"])
        let v = (d["chainvibe"] as? String) ?? ""
        chainVibe = v.isEmpty ? "off" : v
        status = ""
    }

    private func save() async {
        var sets: [(String, String)] = [
            ("rep2img", String(rep2img)), ("repi2i", String(repi2i)),
            ("chainstrength", String(format: "%.2f", chainStrength)),
            ("chainmix", chainMix.isEmpty ? "off" : chainMix),
            ("chainfinalmix", finalMix.isEmpty ? "off" : finalMix),
            ("chainfinalstrength", String(format: "%.2f", finalStrength)),
        ]
        var bad: [String] = []
        for a in target.accounts {
            // the v5 char gen has no chain vibe setting
            if a != "v5" { sets.append(("chainvibe", chainVibe)) } else { sets.removeAll { $0.0 == "chainvibe" } }
            for (n, v) in sets {
                do {
                    let d = try await Chargen.send("set", ["name": n, "value": v], account: a)
                    if (d["ok"] as? Bool) == false { bad.append("\(a) \(n): \((d["error"] as? String) ?? "failed")"); break }
                } catch { bad.append(a + ": " + error.localizedDescription); break }
            }
        }
        status = bad.isEmpty
            ? "Saved on \(target.title): txt2img x\(rep2img), i2i chain x\(repi2i)"
            : "Failed: " + bad.joined(separator: "; ")
    }
}

// MARK: - Template (Discord /template, /load, /savetemplate, /cleartemplate)

struct GenTemplateTab: View {
    @State private var target: GenTarget = .v45
    @State private var active = ""
    @State private var query = ""
    @State private var matches: [(String, Int)] = []
    @State private var saveAs = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                Picker("Char gen", selection: $target) {
                    Text("v4.5").tag(GenTarget.v45)
                    Text("v5").tag(GenTarget.v5)
                }
                .pickerStyle(.segmented)
            }
            Section("Active template") {
                Text(active.isEmpty ? "None" : active)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Refresh") { Task { await loadActive() } }
                    Spacer()
                    Button("Clear template", role: .destructive) { Task { await run("cleartemplate", [:]) } }
                }
                .buttonStyle(.borderless)
            }
            Section("Save the active one under a character") {
                TextField("character name", text: $saveAs)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                Button("Save as template") {
                    let n = saveAs.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { Task { await run("savetemplate_named", ["char": n]) } }
                }
            }
            Section("Saved templates") {
                TextField("search a character", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .onSubmit { Task { await search() } }
                ForEach(matches, id: \.0) { m in
                    Menu {
                        ForEach(1...max(m.1, 1), id: \.self) { i in
                            Button("Load #\(i)") { Task { await run("loadtemplate", ["char": m.0, "index": i]) } }
                        }
                    } label: {
                        HStack { Text(m.0); Spacer(); Text("\(m.1)").foregroundColor(.secondary) }
                    }
                }
            }
            if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
        }
        .task(id: target) { await loadActive(); await search() }
    }

    private var account: String { target.accounts[0] }

    private func loadActive() async {
        guard let d = try? await Chargen.send("gettemplate", account: account) else { active = ""; return }
        if let t = d["template"], !(t is NSNull),
           let data = try? JSONSerialization.data(withJSONObject: t, options: [.prettyPrinted, .sortedKeys]) {
            active = String(data: data, encoding: .utf8) ?? ""
        } else {
            active = ""
        }
    }

    private func search() async {
        guard let d = try? await Chargen.send("listtemplates", ["char": query], account: account),
              let m = d["matches"] as? [String: Any] else { return }
        matches = m.map { ($0.key, ($0.value as? [Any])?.count ?? 0) }.sorted { $0.0 < $1.0 }
    }

    private func run(_ cmd: String, _ args: [String: Any]) async {
        do {
            try await Chargen.send(cmd, args, account: account)
            status = "Done: " + cmd
            await loadActive()
            await search()
        } catch {
            status = cmd + " failed: " + error.localizedDescription
        }
    }
}

// MARK: - Cards: on/off flags + selective mix replace list

struct GenCardsTab: View {
    struct Flag: Identifiable { let name: String; let help: String; var id: String { name } }
    static let flags: [Flag] = [
        Flag(name: "noqos", help: "Strip qos / BLACKED tags and tattoos"),
        Flag(name: "cleartext", help: "Strip text / speech bubbles"),
        Flag(name: "forcequality", help: "Always add NAI's quality tags"),
        Flag(name: "norepeat", help: "No repeated tags"),
        Flag(name: "smallpose", help: "Small pose block"),
        Flag(name: "vibecollapse", help: "Collapse 5+ embedded vibes"),
        Flag(name: "ignorevibe", help: "Ignore the source image's vibes"),
        Flag(name: "lowercase", help: "Lowercase the whole prompt"),
        Flag(name: "lowertags", help: "Lowercase tags, keep written text"),
        Flag(name: "waterfill", help: "Water fill"),
        Flag(name: "fuzzychar", help: "Fuzzy character names"),
        Flag(name: "phoneuc", help: "Phone regens use your UC boxes"),
    ]

    @State private var target: GenTarget = .both
    @State private var states: [String: Bool] = [:]
    @State private var replaceText = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                Picker("Char gen", selection: $target) {
                    ForEach(GenTarget.allCases) { t in Text(t.title).tag(t) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("The Discord bot's on/off commands. Each switch sends on or off to the char gen.")
            }
            Section("Flags") {
                ForEach(Self.flags) { f in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name)
                            Text(f.help).font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Off") { Task { await set(f.name, false) } }
                            .buttonStyle(.bordered)
                            .tint(states[f.name] == false ? .red : .gray)
                        Button("On") { Task { await set(f.name, true) } }
                            .buttonStyle(.bordered)
                            .tint(states[f.name] == true ? .green : .gray)
                    }
                    .accessibilityIdentifier("flag-" + f.name)
                }
            }
            Section("Selective mix replace") {
                Text(replaceText.isEmpty ? "Tap Show to read the list" : replaceText)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Show") { Task { await replace("show") } }
                    Spacer()
                    Button("On") { Task { await replace("on") } }
                    Spacer()
                    Button("Off") { Task { await replace("off") } }
                }
                .buttonStyle(.borderless)
            }
            if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
        }
    }

    private func set(_ name: String, _ on: Bool) async {
        var bad: [String] = []
        for a in target.accounts {
            do { try await Chargen.send("toggle", ["name": name, "value": on], account: a) }
            catch { bad.append(a + ": " + error.localizedDescription) }
        }
        if bad.isEmpty { states[name] = on }
        status = bad.isEmpty ? "\(name) \(on ? "on" : "off") on " + target.title : "Failed: " + bad.joined(separator: "; ")
    }

    private func replace(_ action: String) async {
        let acct = target == .v5 ? "v5" : "default"
        do {
            let d = try await Chargen.send("mixfallback", ["action": action], account: acct)
            let skip: Set<String> = ["ok"]
            replaceText = d.filter { !skip.contains($0.key) }
                .map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n")
            status = ""
        } catch {
            status = "Selective replace: " + error.localizedDescription
        }
    }
}
