import SwiftUI

/// #84 Settings > Label badges: small letter badges on grid tiles (top left, like HashPhotos' "P")
/// for chosen labels. Pick a label, its letters (1 to 3) and a color.
struct BadgeSettingsView: View {
    @ObservedObject private var groups = LabelGroups.shared
    @State private var badges = Prefs.labelBadges
    @State private var colors = Prefs.labelBadgeColors
    @State private var query = ""
    @State private var editing: String?
    @State private var text = ""

    private var allLabels: [String] {
        groups.tabs.flatMap { $0.1 }.reduce(into: [String]()) { a, l in if !a.contains(l) { a.append(l) } }
    }

    var body: some View {
        List {
            Section("Badges") {
                if badges.isEmpty {
                    Text("No badges yet. Pick a label below.").font(.footnote).foregroundColor(.secondary)
                }
                ForEach(badges.keys.sorted(), id: \.self) { l in
                    HStack {
                        badgeView(badges[l] ?? "", l)
                        Text(l)
                        Spacer()
                        Menu {
                            ForEach(Prefs.badgeColors.map { $0.name }, id: \.self) { name in
                                Button(name) { Prefs.setLabelBadgeColor(l, name); colors = Prefs.labelBadgeColors }
                            }
                        } label: { Text(colors[l] ?? "White").font(.footnote) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { text = badges[l] ?? ""; editing = l }
                }
                .onDelete { idx in
                    let keys = badges.keys.sorted()
                    for i in idx { Prefs.setLabelBadge(keys[i], "") }
                    reload()
                }
            }
            Section("Add a badge") {
                TextField("Search labels", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !query.isEmpty {
                    ForEach(allLabels.filter { LabelMatch.matches($0, query) }.prefix(30), id: \.self) { l in
                        Button(l) { text = badges[l.lowercased()] ?? String(l.prefix(1)).uppercased(); editing = l }
                    }
                }
            }
        }
        .navigationTitle("Label badges")
        .task { await groups.load() }
        .alert("Badge letters", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("1 to 3 letters, empty = none", text: $text)
            Button("Save") { if let l = editing { Prefs.setLabelBadge(l, text); reload() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(editing ?? "") }
    }

    private func reload() {
        badges = Prefs.labelBadges
        colors = Prefs.labelBadgeColors
    }

    private func badgeView(_ t: String, _ l: String) -> some View {
        let c = Prefs.badgeColor(l)
        return Text(t).font(.caption2.weight(.bold))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color(c.bg), in: RoundedRectangle(cornerRadius: 4))
            .foregroundColor(Color(c.fg))
    }
}
