import SwiftUI

// MARK: - Saved jobs

struct SavedJob: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var cmd: String
    var argsJSON: String
}

enum JobJSON {
    static func string(_ any: Any) -> String {
        guard JSONSerialization.isValidJSONObject(any),
              let d = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: d, encoding: .utf8) else { return "\(any)" }
        return s
    }

    static func args(_ text: String) -> [String: Any]? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return [:] }
        guard let d = t.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o
    }

    /// One short line describing a job's arguments.
    static func summary(_ text: String) -> String {
        guard let a = args(text), !a.isEmpty else { return "" }
        return a.keys.sorted().map { k -> String in
            let v = a[k]
            if let arr = v as? [Any] { return "\(k): " + arr.prefix(3).map { "\($0)" }.joined(separator: ", ") + (arr.count > 3 ? " +\(arr.count - 3)" : "") }
            let s = "\(v ?? "")"
            return "\(k): " + (s.count > 40 ? String(s.prefix(40)) + "..." : s)
        }.joined(separator: " · ")
    }
}

@MainActor
final class JobStore: ObservableObject {
    static let shared = JobStore()
    private static let key = "saved_jobs"
    @Published private(set) var items: [SavedJob] = []
    @Published var lastResult = ""
    @Published var busy = false

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let a = try? JSONDecoder().decode([SavedJob].self, from: d) {
            items = a
        } else {
            items = []
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    func add(title: String, cmd: String, args: [String: Any]) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        items.insert(SavedJob(title: t.isEmpty ? cmd : t, cmd: cmd, argsJSON: JobJSON.string(args)), at: 0)
        save()
    }

    func remove(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where i < items.count { items.remove(at: i) }
        save()
    }

    func move(from: IndexSet, to: Int) {
        items.move(fromOffsets: from, toOffset: to)
        save()
    }

    func job(named name: String) -> SavedJob? {
        items.first { $0.title.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Run one char-gen command. `use_queue: true` in the args is replaced by the queued image paths.
    @discardableResult
    func run(_ cmd: String, _ rawArgs: [String: Any], title: String,
             queuePaths: [String]? = nil, account: String? = nil) async -> Bool {
        busy = true
        defer { busy = false }
        var args = rawArgs
        if (args["use_queue"] as? Bool) == true {
            args.removeValue(forKey: "use_queue")
            let paths = queuePaths ?? JobQueue.shared.paths
            if paths.isEmpty {
                lastResult = title + ": no images are queued"
                return false
            }
            args["content"] = paths.joined(separator: "\n")
        }
        do {
            let d = try await Chargen.send(cmd, args, account: account)
            lastResult = title + "\n" + JobJSON.string(d)
            if ["run", "genseries", "genfilelist", "resume"].contains(cmd) { GenService.watch() }
            return true
        } catch {
            lastResult = title + " failed: " + error.localizedDescription
            return false
        }
    }

    func run(_ job: SavedJob) async {
        guard let a = JobJSON.args(job.argsJSON) else {
            lastResult = job.title + ": the saved arguments are not valid JSON"
            return
        }
        await run(job.cmd, a, title: job.title)
    }
}

// MARK: - Run / Save bar shared by every job form

struct JobRunBar: View {
    let cmd: String
    let defaultTitle: String
    let args: () -> [String: Any]?

    @ObservedObject private var store = JobStore.shared
    @State private var naming = false
    @State private var name = ""
    @State private var note = ""

    var body: some View {
        Section {
            HStack(spacing: 10) {
                Button {
                    guard let a = args() else { note = "The arguments are not valid"; return }
                    note = ""
                    Task { await store.run(cmd, a, title: defaultTitle) }
                } label: {
                    Text(store.busy ? "Running..." : "Run").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.busy)
                .accessibilityIdentifier("job-run")

                Button {
                    guard args() != nil else { note = "The arguments are not valid"; return }
                    name = defaultTitle
                    naming = true
                } label: {
                    Text("Save as job").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("job-save")
            }
            if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.red) }
            if !store.lastResult.isEmpty {
                Text(store.lastResult).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("job-result")
            }
        }
        .alert("Save as job", isPresented: $naming) {
            TextField("Job name", text: $name)
            Button("Save") {
                if let a = args() {
                    store.add(title: name, cmd: cmd, args: a)
                    note = "Saved \"\(name)\""
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It will appear under Saved jobs with a Run button.")
        }
    }
}

// MARK: - Job forms

struct AddCharsForm: View {
    @State private var picked: [String] = []
    @State private var showPicker = false

    private var names: String { picked.joined(separator: ", ") }

    var body: some View {
        Form {
            Section {
                if picked.isEmpty {
                    Text("No characters picked yet").foregroundColor(.secondary)
                }
                ForEach(picked, id: \.self) { n in
                    HStack {
                        Text(n)
                        Spacer()
                        Button { picked.removeAll { $0 == n } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("job-char-remove-" + n)
                    }
                }
                Button { showPicker = true } label: {
                    Label(picked.isEmpty ? "Pick characters" : "Pick more characters", systemImage: "person.crop.circle.badge.plus")
                }
                .accessibilityIdentifier("job-chars")
            } header: { Text("Characters") } footer: {
                Text("Adds them to the char gen's list. While a batch is running they are appended to it.")
            }
            JobRunBar(cmd: "addchar", defaultTitle: "Queue " + String(names.prefix(30))) {
                picked.isEmpty ? nil : ["value": names]
            }
            Section {
                Button("Show the current list") { Task { await JobStore.shared.run("chars", [:], title: "Characters") } }
                Button("Clear the list", role: .destructive) { Task { await JobStore.shared.run("clearchars", [:], title: "Clear characters") } }
            }
        }
        .navigationTitle("Queue characters")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPicker) { MultiCharPicker(title: "Pick characters", picked: $picked) }
    }
}

/// A character field that can be typed or picked from the character lists (one name).
struct CharField: View {
    let placeholder: String
    @Binding var text: String
    @State private var showPicker = false

    var body: some View {
        HStack {
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled(true)
            Button("Pick") { showPicker = true }
                .buttonStyle(.bordered)
        }
        .sheet(isPresented: $showPicker) {
            MultiCharPicker(title: "Pick a character", picked: .constant([]), onSingle: { name in text = name })
        }
    }
}

struct GenSeriesForm: View {
    @State private var all: [String] = []
    @State private var picked: [String] = []
    @State private var query = ""
    @State private var poseFilter = ""
    @State private var err = ""

    var body: some View {
        Form {
            Section("Pose filter (optional)") {
                TextField("blank = the char gen's current poses", text: $poseFilter)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
            }
            JobRunBar(cmd: "genseries", defaultTitle: "Series " + picked.joined(separator: ", ")) {
                if picked.isEmpty { return nil }
                var a: [String: Any] = ["names": picked]
                let p = poseFilter.trimmingCharacters(in: .whitespaces)
                if !p.isEmpty { a["pose_filter"] = p }
                return a
            }
            Section("Series (\(picked.count) picked)") {
                if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
                ForEach(all.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { s in
                    Button {
                        if let i = picked.firstIndex(of: s) { picked.remove(at: i) } else { picked.append(s) }
                    } label: {
                        HStack {
                            Image(systemName: picked.contains(s) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(picked.contains(s) ? .green : .secondary)
                            Text(s)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $query, prompt: "Filter series")
        .navigationTitle("Gen a series")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let d = try await Chargen.send("serieslist")
                all = (d["series"] as? [String]) ?? []
            } catch { err = error.localizedDescription }
        }
    }
}

struct GenFilelistForm: View {
    @State private var char = ""
    @State private var mode = "full"
    @State private var from = "queue"
    @State private var content = ""
    @State private var folder = ""
    @ObservedObject private var queue = JobQueue.shared

    var body: some View {
        Form {
            Section("Character") {
                CharField(placeholder: "blank = keep each source's character", text: $char)
            }
            Section("Mode") {
                Picker("Mode", selection: $mode) {
                    Text("full").tag("full")
                    Text("actual").tag("actual")
                    Text("i2i").tag("i2i")
                    Text("vibe+i2i").tag("vibe+i2i")
                }
                .pickerStyle(.segmented)
            }
            Section("Images") {
                Picker("From", selection: $from) {
                    Text("Queued (\(queue.paths.count))").tag("queue")
                    Text("Pasted paths").tag("paste")
                    Text("Folder").tag("folder")
                }
                .pickerStyle(.segmented)
                if from == "paste" {
                    TextField("one path per line", text: $content, axis: .vertical)
                        .lineLimit(3...10)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                } else if from == "folder" {
                    TextField("folder path on the PC", text: $folder)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                } else {
                    Text(queue.paths.isEmpty ? "Nothing queued. Use \"Queue for job\" on images first."
                                             : "Sends the \(queue.paths.count) queued images.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            JobRunBar(cmd: "genfilelist", defaultTitle: "Filelist " + mode + (char.isEmpty ? "" : " " + char)) {
                var a: [String: Any] = ["mode": mode]
                let c = char.trimmingCharacters(in: .whitespaces)
                if !c.isEmpty { a["char"] = c }
                switch from {
                case "paste":
                    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                    a["content"] = content
                case "folder":
                    if folder.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
                    a["folder_path"] = folder
                default:
                    a["use_queue"] = true
                }
                return a
            }
        }
        .navigationTitle("Gen from a filelist")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TogglesForm: View {
    private let toggles = ["clipboard", "vibe", "phoneuc", "femalebox", "detailbox", "lowertags", "lowercase",
                           "cleartext", "vibecollapse", "ignorevibe"]
    private let fields = ["count", "cap", "delay", "strengths", "folder", "from", "to", "style", "enhance_strength",
                          "crefmode", "crefstrength", "creffidelity", "crefinfo", "creftsv"]
    @State private var field = "count"
    @State private var value = ""
    @State private var exclude = ""
    @ObservedObject private var store = JobStore.shared

    var body: some View {
        Form {
            Section("Toggles") {
                ForEach(toggles, id: \.self) { t in
                    HStack {
                        Text(t)
                        Spacer()
                        Button("On") { Task { await store.run("toggle", ["name": t, "value": true], title: t + " on") } }
                            .buttonStyle(.bordered)
                        Button("Off") { Task { await store.run("toggle", ["name": t, "value": false], title: t + " off") } }
                            .buttonStyle(.bordered)
                    }
                }
            }
            Section("Set a value") {
                Picker("Field", selection: $field) { ForEach(fields, id: \.self) { Text($0).tag($0) } }
                TextField("value", text: $value).textInputAutocapitalization(.never).autocorrectionDisabled(true)
            }
            JobRunBar(cmd: "set", defaultTitle: "Set \(field) = \(value)") { ["name": field, "value": value] }
            Section {
                TextField("shoota, todd   (or: off)", text: $exclude)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                Button("Apply excluded labels") { Task { await store.run("exclude", ["labels": exclude], title: "Exclude labels") } }
            } header: { Text("Labels never used as sources") }
        }
        .navigationTitle("Toggles and settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TemplatesForm: View {
    @State private var char = ""
    @State private var index = 1
    @State private var vibeStrength = ""
    @State private var vibeInfo = ""
    @State private var crefMode = "character"
    @ObservedObject private var store = JobStore.shared

    private func go(_ cmd: String, _ args: [String: Any] = [:], _ title: String) {
        Task { await store.run(cmd, args, title: title) }
    }

    var body: some View {
        Form {
            Section("Template") {
                Button("Show the active template") { go("gettemplate", [:], "Template") }
                Button("Clear template and char ref", role: .destructive) { go("cleartemplate", [:], "Clear template") }
                Button("Clear only the char ref", role: .destructive) { go("clearref", [:], "Clear char ref") }
            }
            Section("Saved templates") {
                CharField(placeholder: "character name", text: $char)
                Button("Save the current template under this name") { go("savetemplate_named", ["char": char], "Save template " + char) }
                Button("List saved templates") { go("listtemplates", ["char": char], "Saved templates") }
                Stepper("Load number \(index)", value: $index, in: 1...50)
                Button("Load it") { go("loadtemplate", ["char": char, "index": index], "Load template \(char) #\(index)") }
            }
            Section("Char ref") {
                Picker("Mode", selection: $crefMode) { ForEach(GenDefaults.crefModes, id: \.self) { Text($0).tag($0) } }
                Button("Apply mode to the active char ref") { go("editcref", ["mode": crefMode], "Char ref mode " + crefMode) }
            }
            Section("Vibe") {
                TextField("strength (blank = unchanged)", text: $vibeStrength).keyboardType(.decimalPad)
                TextField("info (blank = unchanged)", text: $vibeInfo).keyboardType(.decimalPad)
                Button("Update every registered vibe") {
                    var a: [String: Any] = [:]
                    if let s = Double(vibeStrength) { a["strength"] = s }
                    if let i = Double(vibeInfo) { a["info"] = i }
                    go("editvibe", a, "Edit vibe")
                }
                Button("Clear all vibes", role: .destructive) { go("vibe_clear", [:], "Clear vibes") }
            }
            if !store.lastResult.isEmpty {
                Section("Result") {
                    Text(store.lastResult).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Templates, char ref, vibe")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct RawJobForm: View {
    private let cmds = ["status", "run", "stop", "resume", "clearqueue", "chars", "clearchars", "addchar", "toggle", "set",
                        "exclude", "genseries", "serieslist", "serieschars", "genfilelist", "charsuggest", "gettemplate",
                        "cleartemplate", "clearref", "listtemplates", "loadtemplate", "savetemplate_named", "vibe_clear",
                        "editvibe", "vibedefault", "editcref", "upscale", "mixfallback", "macrosearch", "detectchar",
                        "charref", "vibe_register", "setcref", "settemplate", "getprompt", "pose"]
    @State private var cmd = "status"
    @State private var argsText = "{}"

    var body: some View {
        Form {
            Section("Command") {
                Picker("Command", selection: $cmd) { ForEach(cmds, id: \.self) { Text($0).tag($0) } }
                    .accessibilityIdentifier("job-raw-cmd")
            }
            Section {
                TextField("{\"name\": \"value\"}", text: $argsText, axis: .vertical)
                    .lineLimit(3...10)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .accessibilityIdentifier("job-raw-args")
            } header: { Text("Arguments (JSON)") } footer: {
                Text("The same commands the Discord and Telegram bots send. \"use_queue\": true sends the queued images as content.")
            }
            JobRunBar(cmd: cmd, defaultTitle: cmd) { JobJSON.args(argsText) }
        }
        .navigationTitle("Any command")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Discord bot job lists

/// One /rerunjob past job (gallery /job_history).
struct PastJob: Identifiable, Hashable {
    let file: String, id: String, model: String, time: String, char: String, mode: String
    let n: Int
    var date: String { String(time.prefix(10)) }
    init(_ d: [String: Any]) {
        file = (d["file"] as? String) ?? ""
        let i = (d["id"] as? String) ?? ""
        id = i.isEmpty ? file : i
        model = (d["model"] as? String) ?? "?"
        time = (d["time"] as? String) ?? ""
        char = (d["char"] as? String) ?? ""
        mode = (d["mode"] as? String) ?? ""
        n = (d["n"] as? Int) ?? 0
    }
}

/// One char gen (or the mix GUI) from gallery /jobs_live, like the bot's /jobs.
struct LiveTarget: Identifiable, Hashable {
    let id: String, state: String, last: String, what: String
    let chars: [String], queued: [String]
    let queueCount: Int
    init(_ d: [String: Any]) {
        id = (d["id"] as? String) ?? "?"
        state = (d["state"] as? String) ?? "?"
        last = (d["last"] as? String) ?? ""
        what = (d["what"] as? String) ?? ((d["error"] as? String) ?? "")
        chars = (d["chars"] as? [String]) ?? []
        queued = ((d["queued"] as? [[String: Any]]) ?? []).map { q in
            ((q["n"] as? Int).map(String.init) ?? "?") + " " + ((q["what"] as? String) ?? "")
        }
        queueCount = (d["queue_count"] as? Int) ?? 0
    }
}

// MARK: - The Jobs tab

struct JobsTab: View {
    @ObservedObject private var store = JobStore.shared
    @ObservedObject private var queue = JobQueue.shared
    @ObservedObject private var router = Router.shared
    @AppStorage("chargenAccount") private var account = "default"
    @AppStorage("queueJobCmd") private var queueJobCmd = "genfilelist"
    @AppStorage("queueJobMode") private var queueJobMode = "full"
    @AppStorage("queueJobChar") private var queueJobChar = ""
    @State private var running = false
    @State private var queueDepth = 0
    @State private var chars: [String] = []
    @State private var log: [String] = []
    @State private var reachable = true
    @State private var statusNote = ""
    @State private var visible = false
    @State private var live: [LiveTarget] = []
    @State private var liveNote = ""
    @State private var past: [PastJob] = []
    @State private var pastNote = ""
    @State private var pastQuery = ""
    @State private var openModels: Set<String> = ["v4.5", "v5", "v3"]
    @State private var showAllModels: Set<String> = []
    @State private var pinnedJobs: [String] = UserDefaults.standard.stringArray(forKey: "pinnedPastJobs") ?? []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Account", selection: $account) {
                        Text("Main").tag("default")
                        Text("Alt").tag("alt")
                        Text("V5").tag("v5")
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("jobs-account")
                    statusCard
                }

                if !queue.paths.isEmpty {
                    // grouped by the source model; each group sends to that model's char gen
                    ForEach(queueModels, id: \.self) { m in
                        let n = queue.paths.filter { queue.model($0) == m }.count
                        Section("Queued images · " + m) {
                            HStack {
                                Text("\(n) queued").accessibilityIdentifier("jobs-queue-count-" + m)
                                Spacer()
                                Button("Send") { Task { await sendQueue(model: m) } }.buttonStyle(.borderedProminent)
                                    .disabled(store.busy)
                                    .accessibilityIdentifier("jobs-queue-send-" + m)
                                Button("Clear") { queue.remove(model: m) }.buttonStyle(.bordered)
                            }
                            Text(queueSummary + (m == "v3" ? " V3 goes to the account picked above (the app has no V3 route)."
                                                           : " Goes to the " + m + " char gen."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                liveSection
                pastSection

                Section("Saved jobs") {
                    if store.items.isEmpty {
                        Text("None yet. Open a job below and tap \"Save as job\".").foregroundColor(.secondary).font(.footnote)
                    }
                    ForEach(store.items) { j in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(j.title).fontWeight(.semibold).lineLimit(2)
                                Text(j.cmd + (JobJSON.summary(j.argsJSON).isEmpty ? "" : ": " + JobJSON.summary(j.argsJSON)))
                                    .font(.caption).foregroundColor(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Button("Run") { Task { await store.run(j); await refresh() } }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.busy)
                                .accessibilityIdentifier("saved-run-" + j.title)
                        }
                    }
                    .onDelete { store.remove(at: $0) }
                    .onMove { store.move(from: $0, to: $1) }
                }

                Section("New job") {
                    NavigationLink("Queue characters") { AddCharsForm() }
                        .accessibilityIdentifier("jobs-addchars")
                    NavigationLink("Gen a series") { GenSeriesForm() }
                    NavigationLink("Gen from a filelist or queued images") { GenFilelistForm() }
                    NavigationLink("Toggles and settings") { TogglesForm() }
                    NavigationLink("Templates, char ref, vibe") { TemplatesForm() }
                    NavigationLink("Any command") { RawJobForm() }
                        .accessibilityIdentifier("jobs-raw")
                }

                if !store.lastResult.isEmpty {
                    Section("Last result") {
                        Text(store.lastResult).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .accessibilityIdentifier("jobs-last-result")
                    }
                }
            }
            .navigationTitle("Jobs")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { EditButton() } }
            .refreshable { await refresh(); await loadPast() }
        }
        .task { await loadPast() }
        // #90: the tab bar is the app's own now; a hidden tab stays on screen, so the polling follows
        // which tab is picked (onAppear / onDisappear no longer fire on a tab switch)
        .onAppear { visible = router.tab == 2 }
        .onDisappear { visible = false }
        .onChange(of: router.tab) { t in visible = t == 2 }
        .task(id: visible) {
            // poll only while this tab is on screen; one request every 4 s
            guard visible else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .onChange(of: account) { _ in Task { await refresh() } }
        .onChange(of: router.runJobName) { name in
            guard let name = name else { return }
            router.runJobName = nil
            if let j = store.job(named: name) { Task { await store.run(j); await refresh() } }
            else { store.lastResult = "No saved job named \"\(name)\"" }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(!reachable ? Color.red : (running ? Color.green : Color.gray)).frame(width: 10, height: 10)
                Text(!reachable ? "Char gen not reachable" : (running ? "Running" : "Idle"))
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("jobs-state")
                Spacer()
                Text("Queue \(queueDepth)").font(.footnote).foregroundColor(.secondary)
            }
            if !chars.isEmpty {
                Text(chars.prefix(6).joined(separator: ", ") + (chars.count > 6 ? " +\(chars.count - 6)" : ""))
                    .font(.footnote).foregroundColor(.secondary)
            }
            if !statusNote.isEmpty { Text(statusNote).font(.caption).foregroundColor(.secondary) }
            if !log.isEmpty {
                Text(log.suffix(4).joined(separator: "\n"))
                    .font(.system(.caption2, design: .monospaced)).foregroundColor(.secondary).lineLimit(6)
            }
            HStack(spacing: 8) {
                control("Run", "run", true)
                control("Stop", "stop", false)
                control("Resume", "resume", false)
                control("Clear", "clearqueue", false)
            }
        }
        .padding(.vertical, 4)
    }

    private func control(_ title: String, _ cmd: String, _ prominent: Bool) -> some View {
        Button {
            Task { await store.run(cmd, [:], title: title); await refresh() }
        } label: {
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(prominent ? .blue : (cmd == "stop" ? .red : .gray))
        .disabled(store.busy)
        .accessibilityIdentifier("jobs-" + cmd)
    }

    private var queueSummary: String {
        switch queueJobCmd {
        case "regen": return "Send = one Regen per image. Change this in Settings > Queue for job."
        case "i2i": return "Send = one i2i per image. Change this in Settings > Queue for job."
        default:
            return "Send = one filelist gen (\(queueJobMode)" + (queueJobChar.isEmpty ? "" : ", " + queueJobChar)
                + "). Change this in Settings > Queue for job."
        }
    }

    /// Models that have queued images, v4.5 first.
    private var queueModels: [String] {
        let have = Set(queue.paths.map { queue.model($0) })
        return ["v4.5", "v5", "v3"].filter { have.contains($0) } + have.subtracting(["v4.5", "v5", "v3"]).sorted()
    }

    private func sendQueue(model m: String) async {
        let paths = queue.paths.filter { queue.model($0) == m }
        guard !paths.isEmpty else { return }
        // v4.5 -> the main char gen, V5 -> the v5 one; V3 has no app route: the account picked above
        let acct: String? = m == "v5" ? "v5" : (m == "v4.5" ? (account == "alt" ? "alt" : "default") : nil)
        switch queueJobCmd {
        case "regen", "i2i":
            var o = GenOptions()
            o.preset = queueJobCmd == "i2i" ? .i2i : .regen
            store.lastResult = await GenService.send(rows: paths.map { Row(path: $0) }, pose: "", opts: o)
        default:
            var a: [String: Any] = ["mode": queueJobMode, "use_queue": true]
            if !queueJobChar.isEmpty { a["char"] = queueJobChar }
            await store.run("genfilelist", a, title: "Queued \(m) images", queuePaths: paths, account: acct)
        }
        await refresh()
    }

    // MARK: Discord bot lists: /jobs (live) and /rerunjob (past jobs)

    @ViewBuilder private var liveSection: some View {
        Section {
            if live.isEmpty {
                Text(liveNote.isEmpty ? "Loading..." : liveNote).font(.footnote).foregroundColor(.secondary)
            }
            ForEach(live) { t in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(t.state == "running" ? Color.green : (t.state == "queued" ? Color.orange
                                      : (t.state == "idle" ? Color.gray : Color.red.opacity(0.7))))
                            .frame(width: 8, height: 8)
                        Text(t.id).font(.subheadline.weight(.semibold))
                        Text(t.state).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        if t.queueCount > 0 { Text("\(t.queueCount) queued").font(.caption).foregroundColor(.secondary) }
                    }
                    if !t.chars.isEmpty && t.state != "idle" {
                        Text(t.chars.joined(separator: ", ")).font(.caption).lineLimit(2)
                    }
                    if !t.what.isEmpty { Text(t.what).font(.caption).foregroundColor(.secondary).lineLimit(2) }
                    if !t.last.isEmpty && t.state == "running" {
                        Text(t.last).font(.system(.caption2, design: .monospaced)).foregroundColor(.secondary).lineLimit(2)
                    }
                    ForEach(t.queued, id: \.self) { q in
                        Text("#" + q).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                    }
                }
                .accessibilityIdentifier("jobs-live-" + t.id)
            }
        } header: { Text("Running now (Discord /jobs)") }
    }

    private func pastHit(_ j: PastJob) -> Bool {
        pastQuery.isEmpty || j.char.localizedCaseInsensitiveContains(pastQuery)
            || j.mode.localizedCaseInsensitiveContains(pastQuery) || j.id.localizedCaseInsensitiveContains(pastQuery)
    }

    @ViewBuilder private var pastSection: some View {
        Section {
            LabelSearchBar(text: $pastQuery, prompt: "Filter past jobs (character, mode, id)")
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            if past.isEmpty { Text(pastNote.isEmpty ? "Loading..." : pastNote).font(.footnote).foregroundColor(.secondary) }
        } header: { Text("Past jobs (Discord /rerunjob)") }
        let pinned = past.filter { pinnedJobs.contains($0.file) && pastHit($0) }
        if !pinned.isEmpty {
            Section("Pinned") { ForEach(pinned) { pastRow($0) } }
        }
        ForEach(pastModels, id: \.self) { m in
            pastModelSection(m)
        }
    }

    private func pastModelSection(_ m: String) -> some View {
        let list = past.filter { $0.model == m && !pinnedJobs.contains($0.file) && pastHit($0) }
        let open = openModels.contains(m) || !pastQuery.isEmpty
        let all = showAllModels.contains(m)
        return Section {
            if open {
                ForEach(all ? list : Array(list.prefix(25))) { pastRow($0) }
                if list.count > 25 && !all {
                    Button("Show all \(list.count)") { showAllModels.insert(m) }
                        .accessibilityIdentifier("jobs-past-all-" + m)
                }
            }
        } header: {
            Button {
                if openModels.contains(m) { openModels.remove(m) } else { openModels.insert(m) }
            } label: {
                HStack {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                    Text(m)
                    Spacer()
                    Text("\(list.count)")
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("jobs-past-model-" + m)
        }
    }

    private var pastModels: [String] {
        let have = Set(past.map { $0.model })
        return ["v4.5", "v5", "v3"].filter { have.contains($0) } + have.subtracting(["v4.5", "v5", "v3"]).sorted()
    }

    private func pastRow(_ j: PastJob) -> some View {
        let pinned = pinnedJobs.contains(j.file)
        return HStack(spacing: 8) {
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundColor(.orange) }
            VStack(alignment: .leading, spacing: 2) {
                Text(j.char).fontWeight(.semibold).lineLimit(1)
                Text("\(j.n) imgs · \(j.mode) · \(j.date) · \(j.id)").font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Button { togglePin(j.file) } label: {
                Image(systemName: pinned ? "pin.slash" : "pin")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("jobs-pin-" + j.id)
        }
        .contextMenu {
            Button { togglePin(j.file) } label: { Label(pinned ? "Unpin" : "Pin", systemImage: "pin") }
            Button { Clip.copy(j.file) } label: { Label("Copy job name (for /rerunjob)", systemImage: "doc.on.doc") }
            Button { Clip.copy(j.id) } label: { Label("Copy id " + j.id, systemImage: "number") }
        }
    }

    private func togglePin(_ file: String) {
        var p = pinnedJobs
        if let i = p.firstIndex(of: file) { p.remove(at: i) } else { p.insert(file, at: 0) }
        pinnedJobs = p
        UserDefaults.standard.set(p, forKey: "pinnedPastJobs")
    }

    private func loadPast() async {
        guard let any = try? await API.getAny("/job_history"), let d = any as? [String: Any],
              let list = d["jobs"] as? [[String: Any]] else {
            pastNote = "Past jobs need the gallery server's /job_history (restart 8899)"
            return
        }
        past = list.map(PastJob.init)
        pastNote = past.isEmpty ? "No past jobs" : ""
    }

    private func loadLive() async {
        guard let any = try? await API.getAny("/jobs_live"), let d = any as? [String: Any],
              let list = d["targets"] as? [[String: Any]] else {
            liveNote = "Live jobs need the gallery server's /jobs_live (restart 8899)"
            return
        }
        live = list.map(LiveTarget.init)
        liveNote = ""
    }

    private func refresh() async {
        await loadLive()
        do {
            let d = try await Chargen.send("status")
            reachable = true
            running = (d["running"] as? Bool) ?? false
            queueDepth = (d["queue"] as? Int) ?? 0
            chars = (d["chars"] as? [String]) ?? []
            log = (d["log"] as? [String]) ?? []
            statusNote = ""
        } catch {
            reachable = false
            running = false
            statusNote = error.localizedDescription
        }
    }
}
