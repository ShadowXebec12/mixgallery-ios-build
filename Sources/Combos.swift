import SwiftUI

/// The last non-empty grid selection (paths), for "Restore last selection" on the select button.
@MainActor
enum SelectionMemory {
    static var paths: [String] = []
}

/// Saved label combos in groups, kept on the PC (gallery GET/POST /label_combos -> label_combos.json),
/// so every device sees the same ones. A combo = a name + labels applied together.
@MainActor
final class ComboStore: ObservableObject {
    static let shared = ComboStore()

    struct Combo: Hashable, Identifiable {
        var id = UUID()
        var name: String
        var labels: [String]
        var group: String       // "" = ungrouped
    }

    @Published private(set) var groups: [String] = []
    @Published private(set) var combos: [Combo] = []
    @Published var error: String?
    private var loaded = false

    func load(force: Bool = false) async {
        if loaded && !force { return }
        guard let any = try? await API.getAny("/label_combos"), let d = any as? [String: Any] else {
            error = "Could not load combos"
            return
        }
        groups = (d["groups"] as? [String]) ?? []
        combos = ((d["combos"] as? [[String: Any]]) ?? []).compactMap { c in
            let labs = (c["labels"] as? [String]) ?? []
            guard !labs.isEmpty else { return nil }
            return Combo(name: (c["name"] as? String) ?? labs.joined(separator: " + "), labels: labs,
                         group: (c["group"] as? String) ?? "")
        }
        error = nil
        loaded = true
    }

    private func save() {
        let body: [String: Any] = [
            "groups": groups,
            "combos": combos.map { ["name": $0.name, "labels": $0.labels, "group": $0.group] as [String: Any] },
        ]
        Task { @MainActor in
            do { try await API.postJSON("/label_combos", body) } catch { self.error = "Combos not saved: " + error.localizedDescription }
        }
    }

    func add(name: String, labels: [String], group: String = "") {
        guard !labels.isEmpty else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        combos.insert(Combo(name: n.isEmpty ? labels.joined(separator: " + ") : n, labels: labels, group: group), at: 0)
        save()
    }

    /// Add a combo to the folder of its pose: the DOpus pose group of its labels (pose-group-map.txt,
    /// asked from the server), e.g. "cowgirl from side + lower body" -> "cowgirl". An existing folder
    /// is used when its name matches exactly (any case), else the folder is made. No pose label = ungrouped.
    func addSmart(name: String, labels: [String]) async {
        guard !labels.isEmpty else { return }
        var g = ""
        if let any = try? await API.getAny("/pose_group_of", ["labels": labels.joined(separator: "|")]),
           let d = any as? [String: Any], let pg = d["group"] as? String {
            g = pg.trimmingCharacters(in: .whitespaces)
        }
        if !g.isEmpty {
            if let have = groups.first(where: { $0.caseInsensitiveCompare(g) == .orderedSame }) { g = have }
            else { groups.append(g) }
        }
        add(name: name, labels: labels, group: g)
    }

    func update(_ c: Combo) {
        guard let i = combos.firstIndex(where: { $0.id == c.id }) else { return }
        combos[i] = c
        save()
    }

    func delete(_ c: Combo) {
        combos.removeAll { $0.id == c.id }
        save()
    }

    func addGroup(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !groups.contains(n) else { return }
        groups.append(n)
        save()
    }

    func renameGroup(_ old: String, _ new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = groups.firstIndex(of: old) else { return }
        groups[i] = n
        for k in combos.indices where combos[k].group == old { combos[k].group = n }
        save()
    }

    /// the group goes; its combos become ungrouped (never deleted with it)
    func deleteGroup(_ g: String) {
        groups.removeAll { $0 == g }
        for k in combos.indices where combos[k].group == g { combos[k].group = "" }
        save()
    }

    func move(_ c: Combo, to group: String) {
        var x = c
        x.group = group
        update(x)
    }
}

/// "More" from the label sheet: every combo, grouped and foldable. Tap = apply (stage its labels);
/// hold = rename, edit labels, move to group, delete.
struct ComboSheet: View {
    let onApply: ([String]) -> Void
    @ObservedObject private var store = ComboStore.shared
    @State private var query = ""
    @State private var closed: Set<String> = []
    @State private var renaming: ComboStore.Combo?
    @State private var editingLabels: ComboStore.Combo?
    @State private var text = ""
    @State private var newGroup = false
    @State private var renamingGroup: String?
    @Environment(\.dismiss) private var dismiss

    private var sections: [(String, [ComboStore.Combo])] {
        let hit: (ComboStore.Combo) -> Bool = { c in
            query.isEmpty || LabelMatch.matches(c.name, query) || c.labels.contains { LabelMatch.matches($0, query) }
        }
        var out = store.groups.map { g in (g, store.combos.filter { $0.group == g && hit($0) }) }
        let known = Set(store.groups)
        let loose = store.combos.filter { !known.contains($0.group) && hit($0) }
        if !loose.isEmpty { out.append(("Ungrouped", loose)) }
        return out
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                LabelSearchBar(text: $query, prompt: "Search combos")
                List {
                    if let e = store.error { Text(e).font(.footnote).foregroundColor(.red) }
                    if store.combos.isEmpty {
                        Text("No combos yet. In the label sheet, pick labels and tap Save as combo.")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(sections, id: \.0) { s in
                        Section {
                            if !closed.contains(s.0) || !query.isEmpty {
                                ForEach(s.1) { c in row(c) }
                            }
                        } header: {
                            Button {
                                if closed.contains(s.0) { closed.remove(s.0) } else { closed.insert(s.0) }
                            } label: {
                                HStack {
                                    Image(systemName: closed.contains(s.0) ? "chevron.right" : "chevron.down")
                                    Text(s.0)
                                    Spacer()
                                    Text("\(s.1.count)")
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if s.0 != "Ungrouped" {
                                    Button("Rename group...") { text = s.0; renamingGroup = s.0 }
                                    Button("Delete group (keeps its combos)", role: .destructive) { store.deleteGroup(s.0) }
                                }
                            }
                            .accessibilityIdentifier("combo-group-" + s.0)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .navigationTitle("Combos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { text = ""; newGroup = true } label: { Label("New group", systemImage: "folder.badge.plus") }
                        .accessibilityIdentifier("combo-new-group")
                }
            }
            .alert("New group", isPresented: $newGroup) {
                TextField("Group name", text: $text)
                Button("Add") { store.addGroup(text) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename group", isPresented: Binding(get: { renamingGroup != nil }, set: { if !$0 { renamingGroup = nil } })) {
                TextField("Group name", text: $text)
                Button("Save") { if let g = renamingGroup { store.renameGroup(g, text) } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename combo", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $text)
                Button("Save") { if var c = renaming { c.name = text; store.update(c) } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Edit labels", isPresented: Binding(get: { editingLabels != nil }, set: { if !$0 { editingLabels = nil } })) {
                TextField("label, label", text: $text)
                Button("Save") {
                    if var c = editingLabels {
                        let ls = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        if !ls.isEmpty { c.labels = ls; store.update(c) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Labels separated by commas") }
        }
        .task { await store.load(force: true) }
    }

    private func row(_ c: ComboStore.Combo) -> some View {
        Button { onApply(c.labels); dismiss() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name)
                if c.name != c.labels.joined(separator: " + ") {
                    Text(c.labels.joined(separator: ", ")).font(.caption).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename...") { text = c.name; renaming = c }
            Button("Edit labels...") { text = c.labels.joined(separator: ", "); editingLabels = c }
            Menu("Move to group") {
                Button("Ungrouped") { store.move(c, to: "") }
                ForEach(store.groups, id: \.self) { g in Button(g) { store.move(c, to: g) } }
            }
            Button("Delete", role: .destructive) { store.delete(c) }
        }
        .accessibilityIdentifier("combo-" + c.name)
    }
}
