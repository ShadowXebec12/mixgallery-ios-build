import SwiftUI

// MARK: - Global exclude presets ("Hide everywhere"), GET/POST /exclude_presets on the PC

struct ExcludePreset: Codable, Hashable {
    var name: String
    var on: Bool
    var tags: [String]       // "kind:value", kind = label | char | series | qt | mix
}

@MainActor
final class ExcludePresetStore: ObservableObject {
    static let shared = ExcludePresetStore()
    @Published var presets: [ExcludePreset] = []
    @Published var editing = 0
    @Published var err = ""

    private struct Payload: Codable {
        var presets: [ExcludePreset]
        var editing: Int?
    }

    func load() async {
        do {
            let p = try await API.get(Payload.self, "/exclude_presets")
            presets = p.presets
            editing = min(max(p.editing ?? 0, 0), max(presets.count - 1, 0))
            err = ""
        } catch {
            err = error.localizedDescription
        }
    }

    func save() async {
        do {
            let body: [String: Any] = [
                "presets": presets.map { ["name": $0.name, "on": $0.on, "tags": $0.tags] },
                "editing": editing,
            ]
            try await API.postJSON("/exclude_presets", body)
            err = ""
            NotificationCenter.default.post(name: .excludePresetsChanged, object: nil)
        } catch {
            err = error.localizedDescription
        }
    }

    func isHidden(_ kind: String, _ value: String) -> Bool {
        editing < presets.count && presets[editing].tags.contains(kind + ":" + value)
    }

    /// The web drawer's red X: add to the preset being edited, or take it out again.
    func toggleHide(_ kind: String, _ value: String) async {
        if presets.isEmpty { presets = [ExcludePreset(name: "Hidden", on: true, tags: [])]; editing = 0 }
        let t = kind + ":" + value
        if let i = presets[editing].tags.firstIndex(of: t) { presets[editing].tags.remove(at: i) }
        else { presets[editing].tags.append(t) }
        await save()
    }

    /// Red X / "Hide everywhere": add kind:value to the preset being edited.
    func hide(_ kind: String, _ value: String) async {
        if presets.isEmpty { presets = [ExcludePreset(name: "Hidden", on: true, tags: [])]; editing = 0 }
        let t = kind + ":" + value
        if !presets[editing].tags.contains(t) { presets[editing].tags.append(t) }
        await save()
    }
}

extension Notification.Name {
    static let excludePresetsChanged = Notification.Name("excludePresetsChanged")
    static let openPosesSidebar = Notification.Name("openPosesSidebar")
}

// MARK: - Pose labels drawer state (the web's PT): lives in the sidebar's Tags tab, picks apply at once

@MainActor
final class PosePick: ObservableObject {
    static let shared = PosePick()
    static let scopes: [(String, String)] = [("v45", "v4.5"), ("v3", "v3"), ("v5", "v5"), ("all", "All")]
    @Published var tags: [String] = []
    @Published var matchAll = false
    /// layout B sub-row (framing / secondary label) picked under the single picked pose
    @Published var sub: String? = nil
    @Published var scope: String = UserDefaults.standard.string(forKey: "posesScope") ?? "v45" {
        didSet { UserDefaults.standard.set(scope, forKey: "posesScope") }
    }
    /// Unlabeled album this drawer filters in place (nil = the Albums tab's all-albums drawer)
    var xa: String?
    /// Set by the screen hosting the drawer: show this pose view, or nil = no labels left, go back.
    var onApply: ((Source?) -> Void)?

    init(xa: String? = nil) { self.xa = xa }

    var scopeTitle: String { Self.scopes.first { $0.0 == scope }?.1 ?? scope }

    var source: Source? {
        guard !tags.isEmpty else { return nil }
        var name = tags.joined(separator: matchAll ? " + " : ", ")
        if let sb = sub { name += " + " + sb }
        var s = Source(kind: .posetag, name: name + " · all albums")
        s.tags = tags
        s.scope = scope
        s.poseBase = true
        s.sub = sub
        s.filter.labelOr = !matchAll
        return s
    }

    func apply() { onApply?(source) }
    /// checkbox: add / remove one label
    func toggle(_ t: String) {
        sub = nil
        if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) }
        apply()
    }
    /// row tap: only this label (tap the sole pick again to clear)
    func only(_ t: String) {
        let same = tags == [t] && sub == nil
        sub = nil
        tags = same ? [] : [t]
        apply()
    }
    /// sub-row tap: this pose AND that framing / secondary label (tap again = back to the pose alone)
    func pickSub(_ pose: String, _ label: String) {
        if tags == [pose] && sub == label { sub = nil } else { tags = [pose]; sub = label }
        apply()
    }
    func clear() { tags = []; sub = nil; apply() }
}

// MARK: - Layout B rows: pose label, chevron opens its framing (teal) / secondary (purple) sub-rows

struct PoseSub: Decodable, Hashable {
    let label: String
    let group: String       // framing | secondary
    let count: Int
}

/// #90: a full pose label of the row's pose group (pose-group-map.txt), e.g. "oral cowboy shot" under "oral"
struct PoseCombo: Decodable, Hashable {
    let label: String
    let count: Int
}

struct PoseBase: Decodable, Hashable {
    let tag: String
    let count: Int
    let subs: [PoseSub]
    /// #90: the group's full pose labels (older servers send none)
    let combos: [PoseCombo]

    enum K: String, CodingKey { case tag, count, subs, combos }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        tag = try c.decode(String.self, forKey: .tag)
        count = try c.decode(Int.self, forKey: .count)
        subs = (try? c.decodeIfPresent([PoseSub].self, forKey: .subs)) ?? []
        combos = (try? c.decodeIfPresent([PoseCombo].self, forKey: .combos)) ?? []
    }

    /// the row or one of its full pose labels matches the drawer's search text
    func matches(_ q: String) -> Bool {
        q.isEmpty || LabelMatch.matches(tag, q) || combos.contains { LabelMatch.matches($0.label, q) }
    }
}

/// The drawer list body (rows only, the host owns the List): used by the sidebar Tags tab and the
/// Unlabeled album drawer. Tick = add, row = only this, chevron = framing / secondary sub-rows.
struct PoseBaseRows: View {
    let rows: [PoseBase]
    @ObservedObject var pick: PosePick
    var showHide = true
    /// #90: the drawer's search text: rows whose full pose labels match open by themselves
    var query = ""
    @ObservedObject private var hideStore = ExcludePresetStore.shared
    @State private var open: Set<String> = []

    static let framing = (bg: Color(red: 0.03, green: 0.31, blue: 0.25), fg: Color(red: 0.62, green: 0.88, blue: 0.80))
    static let secondary = (bg: Color(red: 0.24, green: 0.20, blue: 0.54), fg: Color(red: 0.81, green: 0.80, blue: 0.96))

    var body: some View {
        ForEach(rows, id: \.tag) { t in
            poseRow(t)
            // #90: the group's full pose labels first (oral cowboy shot, oral lying on side, ...),
            // then the framing / secondary sub-rows as before
            let combos = query.isEmpty ? t.combos : t.combos.filter { LabelMatch.matches($0.label, query) }
            if open.contains(t.tag) || (!query.isEmpty && !combos.isEmpty) {
                ForEach(combos, id: \.label) { c in comboRow(c) }
            }
            if open.contains(t.tag) {
                ForEach(t.subs, id: \.label) { s in subRow(t.tag, s) }
            }
        }
    }

    private func poseRow(_ t: PoseBase) -> some View {
        let on = pick.tags.contains(t.tag)
        let hidden = hideStore.isHidden("label", t.tag)
        return HStack(spacing: 8) {
            Button { pick.toggle(t.tag) } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 19))
                    .foregroundColor(on ? .blue : .secondary)
                    .frame(width: 26, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("side-posecheck-" + t.tag)
            Button { pick.only(t.tag) } label: {
                HStack {
                    Text(t.tag).lineLimit(2)
                    Spacer()
                    Text(t.count.formatted()).font(.footnote).foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("side-posetag-" + t.tag)
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if open.contains(t.tag) { open.remove(t.tag) } else { open.insert(t.tag) }
                }
            } label: {
                Image(systemName: open.contains(t.tag) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(t.subs.isEmpty && t.combos.isEmpty ? Color.secondary.opacity(0.3) : .secondary)
                    .frame(width: 26, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(t.subs.isEmpty && t.combos.isEmpty)
            .accessibilityIdentifier("side-poseopen-" + t.tag)
            if showHide {
                Button { Task { await hideStore.toggleHide("label", t.tag) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(hidden ? Color(red: 0.63, green: 0.15, blue: 0.15) : Color.white.opacity(0.1), in: Circle())
                        .foregroundColor(hidden ? .white : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("side-posehide-" + t.tag)
            }
        }
        .listRowBackground(on && pick.sub == nil ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparator(.hidden)
    }

    /// #90: one full pose label of the group: tick = add it, row = only this label
    private func comboRow(_ c: PoseCombo) -> some View {
        let on = pick.tags.contains(c.label)
        return HStack(spacing: 8) {
            Button { pick.toggle(c.label) } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundColor(on ? .blue : .secondary)
                    .frame(width: 26, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("side-combocheck-" + c.label)
            Button { pick.only(c.label) } label: {
                HStack(spacing: 8) {
                    Text("pose")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color(red: 0.06, green: 0.24, blue: 0.48), in: Capsule())
                        .foregroundColor(Color(red: 0.70, green: 0.84, blue: 1.0))
                    Text(c.label).font(.subheadline).lineLimit(2)
                    Spacer()
                    Text(c.count.formatted()).font(.caption).foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("side-combo-" + c.label)
        }
        .padding(.leading, 26)
        .listRowBackground(on && pick.tags.count == 1 && pick.sub == nil ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparator(.hidden)
    }

    private func subRow(_ pose: String, _ s: PoseSub) -> some View {
        let on = pick.tags == [pose] && pick.sub == s.label
        let c = s.group == "framing" ? Self.framing : Self.secondary
        return Button { pick.pickSub(pose, s.label) } label: {
            HStack(spacing: 8) {
                Text(s.group == "framing" ? "framing" : "secondary")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(c.bg, in: Capsule())
                    .foregroundColor(c.fg)
                Text(s.label).font(.subheadline).lineLimit(1)
                Spacer()
                Text(s.count.formatted()).font(.caption).foregroundColor(.secondary)
            }
            .padding(.leading, 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(on ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("side-posesub-" + pose + "-" + s.label)
    }
}

/// Chips over a pose-labels grid, like the web: the scope chip clears all, a label chip drops that label.
struct PosePickChips: View {
    @ObservedObject private var pick = PosePick.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(pick.scopeTitle) { pick.clear() }
                ForEach(pick.tags, id: \.self) { t in chip(t) { pick.toggle(t) } }
                if let sb = pick.sub { chip(sb) { if let p = pick.tags.first { pick.pickSub(p, sb) } } }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .background(Color(white: 0.07))
        .accessibilityIdentifier("pose-chips")
    }

    private func chip(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(t).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(0.14), in: Capsule())
            .foregroundColor(.white)
        }
        .buttonStyle(.plain)
    }
}

/// Top of the Filters sheet: the hide-everywhere presets with On/Off.
struct ExcludePresetBox: View {
    @ObservedObject private var store = ExcludePresetStore.shared
    @State private var newName = ""
    @State private var showTags: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hide everywhere").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            ForEach(store.presets.indices, id: \.self) { i in
                HStack {
                    Button { store.editing = i } label: {
                        Image(systemName: store.editing == i ? "pencil.circle.fill" : "pencil.circle")
                    }
                    .buttonStyle(.plain)
                    Button { showTags = i } label: {
                        Text("\(store.presets[i].name)  (\(store.presets[i].tags.count))").lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Toggle("", isOn: Binding(get: { store.presets[i].on },
                                             set: { store.presets[i].on = $0; Task { await store.save() } }))
                        .labelsHidden()
                }
                .font(.footnote)
            }
            HStack {
                TextField("New preset name", text: $newName).font(.footnote)
                Button("+ Add") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    store.presets.append(ExcludePreset(name: n, on: true, tags: []))
                    store.editing = store.presets.count - 1
                    newName = ""
                    Task { await store.save() }
                }
                .font(.footnote)
            }
            if !store.err.isEmpty { Text(store.err).font(.caption).foregroundColor(.red) }
            Text("Hold any tag, character or mix below and pick \"Hide everywhere\" to add it to the preset with the pencil.")
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .task { await store.load() }
        .sheet(item: Binding(get: { showTags.map { PresetIndex(i: $0) } }, set: { showTags = $0?.i })) { p in
            PresetTagsSheet(index: p.i)
        }
    }
}

private struct PresetIndex: Identifiable { let i: Int; var id: Int { i } }

private struct PresetTagsSheet: View {
    let index: Int
    @ObservedObject private var store = ExcludePresetStore.shared
    @ObservedObject private var groupFile = LabelGroups.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if index < store.presets.count {
                    Section {
                        TextField("Name", text: $store.presets[index].name)
                    }
                    Section("Hidden") {
                        ForEach(store.presets[index].tags, id: \.self) { t in
                            if t.hasPrefix("group:") {
                                Label(String(t.dropFirst(6)) + " (whole group)", systemImage: "folder")
                            } else {
                                Text(t)
                            }
                        }
                        .onDelete { store.presets[index].tags.remove(atOffsets: $0) }
                    }
                    // a whole label_groups.txt group (subgroups included): the server resolves it, so
                    // labels added to the group later are hidden too
                    Section("Hide a label group") {
                        Menu {
                            ForEach(groupFile.fileOrder, id: \.self) { g in
                                Button(g) {
                                    let t = "group:" + g
                                    if !store.presets[index].tags.contains(t) { store.presets[index].tags.append(t) }
                                }
                            }
                        } label: { Label("Add group...", systemImage: "plus.circle") }
                        .accessibilityIdentifier("preset-add-group")
                    }
                    Section {
                        Button("Delete preset", role: .destructive) {
                            store.presets.remove(at: index)
                            store.editing = 0
                            Task { await store.save() }
                            dismiss()
                        }
                    }
                }
            }
            .task { await groupFile.loadFile() }
            .navigationTitle("Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await store.save() }; dismiss() }
                }
            }
        }
    }
}

// MARK: - Poses drawer: combined pose tags across albums, any/all, v4.5 / v3 / v5 / all

struct PoseTagCount: Decodable, Hashable {
    let tag: String
    let count: Int
}

struct PosesDrawer: View {
    let onShow: (Source) -> Void
    @AppStorage("posesScope") private var scope = "v45"
    @State private var tags: [PoseTagCount] = []
    @State private var picked: [String] = []
    @State private var matchAll = false
    @State private var query = ""
    @State private var err = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Scope", selection: $scope) {
                    Text("v4.5").tag("v45")
                    Text("v3").tag("v3")
                    Text("v5").tag("v5")
                    Text("All").tag("all")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                if !picked.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(picked, id: \.self) { t in
                                Button { picked.removeAll { $0 == t } } label: {
                                    Text(t + " ✕").font(.footnote.weight(.semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Color.blue, in: Capsule()).foregroundColor(.white)
                                }
                            }
                            Picker("", selection: $matchAll) {
                                Text("Any").tag(false)
                                Text("All").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 110)
                            .disabled(picked.count < 2)
                        }
                        .padding(.horizontal, 12)
                    }
                }
                if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.red) }
                List(tags.filter { LabelMatch.matches($0.tag, query) }, id: \.tag) { t in
                    Button {
                        if picked.contains(t.tag) { picked.removeAll { $0 == t.tag } } else { picked.append(t.tag) }
                    } label: {
                        HStack {
                            Image(systemName: picked.contains(t.tag) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(picked.contains(t.tag) ? .blue : .secondary)
                            Text(t.tag)
                            Spacer()
                            Text(t.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("posetag-" + t.tag)
                }
                .listStyle(.plain)
            }
            .searchable(text: $query, prompt: "Search pose tags")
            .navigationTitle("Poses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        var s = Source(kind: .posetag, name: picked.joined(separator: " + "))
                        s.tags = picked
                        s.scope = scope
                        s.filter.labelOr = !matchAll
                        onShow(s)
                        dismiss()
                    }
                    .disabled(picked.isEmpty)
                    .accessibilityIdentifier("poses-show")
                }
            }
        }
        .task(id: scope) { await load() }
    }

    private func load() async {
        do {
            tags = try await API.get([PoseTagCount].self, "/posetags", ["scope": scope])
            err = ""
        } catch {
            err = error.localizedDescription
        }
    }
}
