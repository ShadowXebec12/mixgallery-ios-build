import SwiftUI

// #106 round: date pickers, Fix / Body menu order, image notes, Move on PC.

// MARK: - Dates on a calendar (Filters sheet, drawer filters)

enum DayText {
    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func date(_ s: String) -> Date? { s.isEmpty ? nil : fmt.date(from: s) }
    static func text(_ d: Date) -> String { fmt.string(from: d) }
}

/// From / To on a graphical calendar plus presets. The filter keeps its YYYY-MM-DD strings.
struct DateRangeSection: View {
    @Binding var from: String
    @Binding var to: String
    @State private var editing = 0     // 0 = From, 1 = To

    private var day: Binding<Date> {
        Binding(get: { DayText.date(editing == 0 ? from : to) ?? Date() },
                set: { d in
                    if editing == 0 {
                        from = DayText.text(d)
                        if let t = DayText.date(to), t < d { to = from }
                        editing = 1                    // next tap picks the end day
                    } else {
                        to = DayText.text(d)
                        if let f = DayText.date(from), f > d { from = to }
                    }
                })
    }

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    preset("Today", 0)
                    preset("Last 7 days", 6)
                    preset("Last 30 days", 29)
                    Button("This month") {
                        let c = Calendar.current
                        let start = c.date(from: c.dateComponents([.year, .month], from: Date())) ?? Date()
                        from = DayText.text(start); to = DayText.text(Date())
                    }
                    .buttonStyle(.bordered).font(.footnote)
                }
            }
            Picker("Editing", selection: $editing) {
                Text("From  " + (from.isEmpty ? "any" : from)).tag(0)
                Text("To  " + (to.isEmpty ? "any" : to)).tag(1)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("filter-date-edit")
            DatePicker("Day", selection: day, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .accessibilityIdentifier(editing == 0 ? "filter-date-from" : "filter-date-to")
            if !from.isEmpty || !to.isEmpty {
                Button("Clear dates") { from = ""; to = ""; editing = 0 }
            }
        } header: {
            Text("Dates: tap From, pick a day, then pick the To day")
        }
    }

    private func preset(_ title: String, _ daysBack: Int) -> some View {
        Button(title) {
            let now = Date()
            from = DayText.text(Calendar.current.date(byAdding: .day, value: -daysBack, to: now) ?? now)
            to = DayText.text(now)
        }
        .buttonStyle(.bordered).font(.footnote)
    }
}

/// One date as a compact calendar button (drawer filters): picking a day applies it; x clears.
struct CompactDateField: View {
    let title: String
    @Binding var value: String
    let commit: (String) -> Void

    var body: some View {
        HStack {
            if let d = DayText.date(value) {
                DatePicker(title, selection: Binding(get: { d }, set: { value = DayText.text($0); commit(value) }),
                           displayedComponents: .date)
                    .font(.footnote)
                Button { value = ""; commit("") } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundColor(.secondary)
            } else {
                Text(title).font(.footnote)
                Spacer()
                Button("Pick a day") { value = DayText.text(Date()); commit(value) }
                    .font(.footnote)
            }
        }
    }
}

// MARK: - Fix / Body menu order (Settings > Order)

/// Phone-only order + hidden set for the labels of the selection bar's Fix and Body menus
/// (label_groups.txt is never touched). Ids: "qt:<key>" for quick tags, "label:<name>" for labels.
enum MenuOrder: String, CaseIterable, Identifiable {
    case fix, body
    var id: String { rawValue }
    var title: String { self == .fix ? "Fix menu" : "Body menu" }
    private var orderKey: String { "menuOrder_" + rawValue }
    private var hiddenKey: String { "menuHidden_" + rawValue }

    var hidden: Set<String> { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }
    func setHidden(_ s: Set<String>) { UserDefaults.standard.set(Array(s), forKey: hiddenKey) }

    /// `defaults` in their default order -> the saved order (new ids keep their default place at the end).
    func ordered(_ defaults: [String]) -> [String] {
        let saved = (UserDefaults.standard.stringArray(forKey: orderKey) ?? []).filter { defaults.contains($0) }
        return saved + defaults.filter { !saved.contains($0) }
    }
    func visible(_ defaults: [String]) -> [String] {
        let off = hidden
        return ordered(defaults).filter { !off.contains($0) }
    }
    func save(_ ids: [String]) { UserDefaults.standard.set(ids, forKey: orderKey) }
    func reset() {
        UserDefaults.standard.removeObject(forKey: orderKey)
        UserDefaults.standard.removeObject(forKey: hiddenKey)
    }

    static func title(_ id: String) -> String {
        if id.hasPrefix("qt:") {
            let k = String(id.dropFirst(3))
            return "QT: " + (QuickTags.all.first { $0.key == k }?.title ?? k)
        }
        return id.hasPrefix("label:") ? String(id.dropFirst(6)) : id
    }

    /// The default ids, the same lists the menus showed before this setting existed.
    @MainActor static func defaults(_ m: MenuOrder) -> [String] {
        let tabs = LabelGroups.shared.tabs
        switch m {
        case .fix:
            let qts = QuickTags.all.filter { ["bad", "average", "no_name", "cref", "i2i_only"].contains($0.key) }.map { "qt:" + $0.key }
            let impaint = (tabs.first { $0.0 == "Inpaint" }?.1 ?? [])
                + LabelCatalog.shared.names.filter { $0.lowercased().contains("impainted") }
            return qts + Array(Set(impaint)).sorted().map { "label:" + $0 }
        case .body:
            return (tabs.first { $0.0 == "Body" }?.1 ?? []).map { "label:" + $0 }
        }
    }
}

struct MenuOrderSettings: View {
    let menu: MenuOrder
    @State private var ids: [String] = []
    @State private var off: Set<String> = []
    @ObservedObject private var groups = LabelGroups.shared

    var body: some View {
        List {
            Section {
                ForEach(ids, id: \.self) { id in
                    Button {
                        if off.contains(id) { off.remove(id) } else { off.insert(id) }
                        menu.setHidden(off)
                    } label: {
                        HStack {
                            Text(MenuOrder.title(id)).foregroundColor(off.contains(id) ? .secondary : .primary)
                            Spacer()
                            Image(systemName: off.contains(id) ? "circle" : "checkmark.circle.fill")
                                .foregroundColor(off.contains(id) ? .secondary : .accentColor)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onMove { from, to in
                    ids.move(fromOffsets: from, toOffset: to)
                    menu.save(ids)
                }
            } footer: {
                Text("Drag to reorder, tap to show or hide in the menu. Phone only: label_groups.txt is not changed.")
            }
            Section { Button("Reset to default order", role: .destructive) { menu.reset(); reload() } }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(menu.title)
        .task {
            await groups.load()
            reload()
        }
    }

    private func reload() {
        ids = menu.ordered(MenuOrder.defaults(menu))
        off = menu.hidden
    }
}

// MARK: - Notes on images (selection bar > More > Note)

struct NoteCount: Identifiable, Hashable {
    let note: String
    let count: Int
    var id: String { note }
}

enum NotesAPI {
    static func items(_ rows: [Row]) -> [[String: String]] { rows.map { ["p": $0.p, "h": $0.h ?? ""] } }

    static func all() async throws -> [NoteCount] {
        let any = try await API.getAny("/notes_all")
        let arr = (any as? [String: Any])?["notes"] as? [[String: Any]] ?? []
        return arr.compactMap { d in
            guard let n = d["note"] as? String else { return nil }
            return NoteCount(note: n, count: (d["count"] as? Int) ?? 0)
        }
    }

    static func on(_ rows: [Row]) async throws -> [String: [String]] {
        let d = try await API.postJSON("/notes_for", ["items": items(rows)])
        return d["notes"] as? [String: [String]] ?? [:]
    }

    static func set(_ rows: [Row], add: [String] = [], remove: [String] = []) async throws -> Int {
        let d = try await API.postJSON("/notes_set", ["items": items(rows), "add": add, "remove": remove])
        return d["changed"] as? Int ?? 0
    }

    static func paths(_ note: String, contains: Bool = false) async throws -> [String] {
        let any = try await API.getAny("/note_paths", ["note": note, "contains": contains ? "1" : "0"])
        return (any as? [String: Any])?["paths"] as? [String] ?? []
    }
}

struct NoteSheet: View {
    let rows: [Row]
    let onDone: (String) -> Void
    @State private var all: [NoteCount] = []
    @State private var onImages: [String: Int] = [:]     // note -> how many of the selected images have it
    @State private var query = ""
    @State private var err = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [NoteCount] {
        q.isEmpty ? all : all.filter { $0.note.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Note for \(rows.count) image\(rows.count == 1 ? "" : "s")") {
                    TextField("Type a note or search notes", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                        .onSubmit { if !q.isEmpty { apply(q) } }
                        .accessibilityIdentifier("note-field")
                    if !q.isEmpty && !all.contains(where: { $0.note.caseInsensitiveCompare(q) == .orderedSame }) {
                        Button { apply(q) } label: { Label("Add \"\(q)\" as a new note", systemImage: "plus.circle") }
                            .accessibilityIdentifier("note-add-new")
                    }
                }
                if !onImages.isEmpty {
                    Section("On these images (tap to remove)") {
                        ForEach(onImages.keys.sorted(), id: \.self) { n in
                            Button(role: .destructive) { remove(n) } label: {
                                HStack {
                                    Text(n)
                                    Spacer()
                                    if onImages[n, default: 0] < rows.count {
                                        Text("\(onImages[n, default: 0]) of \(rows.count)").font(.caption).foregroundColor(.secondary)
                                    }
                                    Image(systemName: "xmark.circle")
                                }
                            }
                        }
                    }
                }
                Section(q.isEmpty ? "All notes" : "Matching notes") {
                    if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
                    if matches.isEmpty && err.isEmpty { Text(all.isEmpty ? "No notes yet" : "No match").foregroundColor(.secondary) }
                    ForEach(matches) { n in
                        Button { apply(n.note) } label: {
                            HStack {
                                Text(n.note)
                                Spacer()
                                Text(n.count.formatted()).font(.footnote).foregroundColor(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("note-pick-" + n.note)
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await reload() }
        }
    }

    private func reload() async {
        do {
            async let a = NotesAPI.all()
            async let o = NotesAPI.on(rows)
            all = try await a
            var c: [String: Int] = [:]
            for (_, ns) in try await o { for n in ns { c[n, default: 0] += 1 } }
            onImages = c
            err = ""
        } catch { err = error.localizedDescription }
    }

    private func apply(_ note: String) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                _ = try await NotesAPI.set(rows, add: [note])
                onDone("Note \"\(note)\" on \(rows.count) image\(rows.count == 1 ? "" : "s")")
                query = ""
                await reload()
            } catch { err = "Note failed: " + error.localizedDescription }
        }
    }

    private func remove(_ note: String) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                _ = try await NotesAPI.set(rows, remove: [note])
                onDone("Note \"\(note)\" removed")
                await reload()
            } catch { err = "Remove failed: " + error.localizedDescription }
        }
    }
}

/// Search tab: every note with counts; tap = the images with that note.
struct NotesSearchList: View {
    let open: (Source) -> Void
    @State private var all: [NoteCount] = []
    @State private var query = ""
    @State private var err = ""

    var body: some View {
        List {
            Section {
                TextField("Note contains", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .onSubmit { openContains() }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Every image whose note contains \"\(query)\"") { openContains() }
                }
            }
            Section("Notes") {
                if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
                ForEach(all.filter { query.isEmpty || $0.note.localizedCaseInsensitiveContains(query) }) { n in
                    Button { openNote(n.note, contains: false) } label: {
                        HStack { Text(n.note); Spacer(); Text(n.count.formatted()).font(.footnote).foregroundColor(.secondary) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("notes-search-" + n.note)
                }
            }
        }
        .navigationTitle("Notes")
        .task {
            do { all = try await NotesAPI.all() } catch { err = error.localizedDescription }
        }
    }

    private func openContains() {
        let t = query.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { openNote(t, contains: true) }
    }

    private func openNote(_ note: String, contains: Bool) {
        Task { @MainActor in
            do {
                let ps = try await NotesAPI.paths(note, contains: contains)
                open(Source(kind: .paths, name: "Note: " + note, paths: ps))
            } catch { err = error.localizedDescription }
        }
    }
}

// MARK: - Move on PC (selection bar > More > Move)

struct MoveDest: Identifiable, Hashable {
    let i: Int
    let name: String
    var id: Int { i }
}

struct MoveGroup: Identifiable {
    let ver: String
    let title: String
    let dests: [MoveDest]
    var id: String { ver }
}

/// Moves ONLY each image's source file (NAI gens / before 4.30 / 00 full sets, found by signed_hash on
/// the PC) into one of the Everything F-key move folders, like the Immich app. Album hardlinks stay.
struct MoveSheet: View {
    let rows: [Row]
    let startVer: String
    let onDone: (String) -> Void
    @State private var groups: [MoveGroup] = []
    @State private var ver = "v4.5"
    @State private var query = ""
    @State private var err = ""
    @State private var confirm: MoveDest?
    @State private var result = ""
    @State private var undo = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private var dests: [MoveDest] {
        let ds = groups.first { $0.ver == ver }?.dests ?? []
        return query.isEmpty ? ds : ds.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !result.isEmpty {
                    Section {
                        Text(result)
                        if !undo.isEmpty {
                            Button { undoMove() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                                .accessibilityIdentifier("move-undo")
                        }
                    }
                }
                Section {
                    Picker("Model", selection: $ver) {
                        ForEach(groups) { g in Text(g.ver == "v4.5" ? "v4.5" : g.ver.uppercased()).tag(g.ver) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Filter folders", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                } footer: {
                    Text("Moves only the source file in NAI gens, NAI gens before 4.30 or 00 full sets (found by hash), like the Immich app. Same folders as the F-key move AHK.")
                }
                Section("Move \(rows.count) to") {
                    if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
                    ForEach(dests) { d in
                        Button { confirm = d } label: {
                            HStack { Image(systemName: "folder"); Text(d.name); Spacer() }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("move-dest-\(d.i)")
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("Move on PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Move on PC?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                   presenting: confirm) { d in
                Button("Move") { move(d) }
                Button("Cancel", role: .cancel) {}
            } message: { d in
                Text("Move the source file\(rows.count == 1 ? "" : "s") of \(rows.count) image\(rows.count == 1 ? "" : "s") to \"\(d.name)\"?")
            }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let any = try await API.getAny("/immich_move_dests")
            let arr = (any as? [String: Any])?["groups"] as? [[String: Any]] ?? []
            groups = arr.map { g in
                MoveGroup(ver: g["ver"] as? String ?? "", title: g["title"] as? String ?? "",
                          dests: (g["dests"] as? [[String: Any]] ?? []).compactMap { d in
                              guard let i = d["i"] as? Int, let n = d["name"] as? String else { return nil }
                              return MoveDest(i: i, name: n)
                          })
            }
            if groups.contains(where: { $0.ver == startVer }) { ver = startVer } else if let f = groups.first { ver = f.ver }
        } catch { err = error.localizedDescription }
    }

    private func move(_ d: MoveDest) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let r = try await API.postJSON("/gallery_move", ["ver": ver, "dest": d.i, "items": NotesAPI.items(rows)],
                                               timeout: 120)
                let n = r["moved"] as? Int ?? 0
                let failed = r["failed"] as? [[String: Any]] ?? []
                undo = r["undo"] as? String ?? ""
                var msg = "Moved \(n) to \(d.name)"
                if !failed.isEmpty {
                    let why = (failed.first?["why"] as? String) ?? ""
                    msg += ", \(failed.count) not moved (\(why))"
                }
                result = msg
                onDone(msg)
            } catch { err = "Move failed: " + error.localizedDescription }
        }
    }

    private func undoMove() {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let r = try await API.postJSON("/gallery_move_undo", ["undo": undo], timeout: 120)
                undo = ""
                result = r["ok"] as? Bool == true ? "Undone: \(r["undone"] as? Int ?? 0) moved back" : "Undo failed: \(r["error"] as? String ?? "")"
                onDone(result)
            } catch { err = "Undo failed: " + error.localizedDescription }
        }
    }
}
