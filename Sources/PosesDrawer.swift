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
    @Published var scope: String = UserDefaults.standard.string(forKey: "posesScope") ?? "v45" {
        didSet { UserDefaults.standard.set(scope, forKey: "posesScope") }
    }
    /// Set by the Albums tab: show this pose view, or nil = no labels left, go back to where you were.
    var onApply: ((Source?) -> Void)?

    var scopeTitle: String { Self.scopes.first { $0.0 == scope }?.1 ?? scope }

    var source: Source? {
        guard !tags.isEmpty else { return nil }
        var s = Source(kind: .posetag, name: tags.joined(separator: matchAll ? " + " : ", ") + " · all albums")
        s.tags = tags
        s.scope = scope
        s.filter.labelOr = !matchAll
        return s
    }

    func apply() { onApply?(source) }
    /// checkbox: add / remove one label
    func toggle(_ t: String) {
        if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) }
        apply()
    }
    /// row tap: only this label (tap the sole pick again to clear)
    func only(_ t: String) {
        tags = tags == [t] ? [] : [t]
        apply()
    }
    func clear() { tags = []; apply() }
}

/// Chips over a pose-labels grid, like the web: the scope chip clears all, a label chip drops that label.
struct PosePickChips: View {
    @ObservedObject private var pick = PosePick.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(pick.scopeTitle) { pick.clear() }
                ForEach(pick.tags, id: \.self) { t in chip(t) { pick.toggle(t) } }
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if index < store.presets.count {
                    Section {
                        TextField("Name", text: $store.presets[index].name)
                    }
                    Section("Hidden") {
                        ForEach(store.presets[index].tags, id: \.self) { t in Text(t) }
                            .onDelete { store.presets[index].tags.remove(atOffsets: $0) }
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
                List(tags.filter { query.isEmpty || $0.tag.localizedCaseInsensitiveContains(query) }, id: \.tag) { t in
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
