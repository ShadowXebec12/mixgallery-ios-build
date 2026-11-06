import SwiftUI

/// The last 5 labels added from the app, newest first (the viewer's "+ Label" dropdown).
enum RecentLabels {
    private static let key = "recentLabels"
    static var list: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func push(_ l: String) {
        UserDefaults.standard.set(Array(([l] + list.filter { $0 != l }).prefix(5)), forKey: key)
    }
}

/// Labels from /labels?counts=1 grouped like the web gallery's label sheet:
/// Pose / Secondary / Inpaint / Framing / Male / Body / Scene.
@MainActor
final class LabelGroups: ObservableObject {
    static let shared = LabelGroups()
    static let sectionTabs = ["inpaint", "framing", "male", "body", "scene"]
    @Published private(set) var tabs: [(String, [String])] = []
    @Published private(set) var counts: [String: Int] = [:]
    private var loaded = false

    func load() async {
        if loaded { return }
        guard let any = try? await API.getAny("/labels", ["counts": "1"]), let d = any as? [String: Any] else { return }
        let all = (d["all"] as? [String]) ?? []
        let meta = Set(((d["meta"] as? [String]) ?? []).map { $0.lowercased() })
        let secs = (d["sections"] as? [String: Any]) ?? [:]
        var c: [String: Int] = [:]
        for (k, v) in (d["counts"] as? [String: Any]) ?? [:] { c[k] = (v as? NSNumber)?.intValue ?? 0 }
        var inSec = Set<String>()
        var secLists: [String: [String]] = [:]
        for k in Self.sectionTabs {
            let l = (secs[k] as? [String]) ?? []
            secLists[k] = l
            l.forEach { inSec.insert($0.lowercased()) }
        }
        var pose: [String] = [], second: [String] = []
        for l in all where !inSec.contains(l.lowercased()) {
            if meta.contains(l.lowercased()) || ViewerVC.isStyleLabel(l) { second.append(l) } else { pose.append(l) }
        }
        func az(_ a: [String]) -> [String] { a.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        tabs = [("Pose", az(pose)), ("Secondary", az(second))]
            + Self.sectionTabs.map { ($0.prefix(1).uppercased() + $0.dropFirst(), az(secLists[$0] ?? [])) }
        counts = c
        loaded = true
    }

    /// Every "impaint needed ..." style label (Filters: exclude all inpaint needed, border rules).
    var inpaintNeeded: [String] {
        (tabs.first { $0.0 == "Inpaint" }?.1 ?? []).filter { $0.lowercased().contains("impaint needed") }
    }
}

/// "+ Label > More...": every label in tabs, search across all, tap to stage, Save applies.
struct TabbedLabelSheet: View {
    let current: Set<String>
    let onSave: (_ adds: [String], _ removes: [String]) -> Void
    @ObservedObject private var groups = LabelGroups.shared
    @State private var tab = "Pose"
    @State private var query = ""
    @State private var staged: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    init(current: Set<String>, onSave: @escaping (_ adds: [String], _ removes: [String]) -> Void) {
        self.current = current
        self.onSave = onSave
        _staged = State(initialValue: current)
    }

    private var shown: [String] {
        if !query.isEmpty {
            return groups.tabs.flatMap { $0.1 }.filter { $0.localizedCaseInsensitiveContains(query) }
        }
        return groups.tabs.first { $0.0 == tab }?.1 ?? []
    }

    private var changes: Int { staged.symmetricDifference(current).count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if query.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(groups.tabs.map { $0.0 }, id: \.self) { t in
                                Button(t) { tab = t }
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(tab == t ? Color.blue : Color.white.opacity(0.12), in: Capsule())
                                    .foregroundColor(.white)
                                    .accessibilityIdentifier("labelsheet-tab-" + t)
                            }
                        }.padding(.horizontal, 12)
                    }
                }
                ScrollView {
                    WrapLayout(spacing: 6) {
                        ForEach(shown, id: \.self) { l in
                            let on = staged.contains(l)
                            Button {
                                if on { staged.remove(l) } else { staged.insert(l) }
                            } label: {
                                Text(on ? l + " ✓" : l)
                                    .font(.footnote.weight(.medium))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(on ? Color.blue : Color.white.opacity(0.12), in: Capsule())
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("labelsheet-" + l)
                        }
                    }
                    .padding(12)
                }
            }
            .searchable(text: $query, prompt: "Search all labels")
            .navigationTitle("Labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(changes == 0 ? "Save" : "Save (\(changes))") {
                        let adds = staged.subtracting(current).sorted()
                        let removes = current.subtracting(staged).sorted()
                        onSave(adds, removes)
                        dismiss()
                    }
                    .disabled(changes == 0)
                    .accessibilityIdentifier("labelsheet-save")
                }
            }
        }
        .task { await groups.load() }
    }
}

/// Simple wrapping layout for chips (iOS 16 Layout).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
