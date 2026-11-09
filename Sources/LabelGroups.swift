import UIKit

/// The canonical label grouping (`gallery_fable_build\label_groups.txt`, GET /label_groups on the PC):
/// group name -> its labels in order. "Parent / Sub" names are subgroups. Every label UI reads this
/// instead of guessing groups from label names.
@MainActor
final class LabelGroupFile: ObservableObject {
    static let shared = LabelGroupFile()
    /// group names in file order, and each group's labels in file order
    @Published private(set) var order: [String] = []
    @Published private(set) var groups: [String: [String]] = [:]
    private var groupOf: [String: String] = [:]      // lowercased label -> group name
    private var loading = false

    /// Viewer chip groups in display order (each with its own color)
    private static let chipGroups: [(prefix: String, color: UIColor)] = [
        ("Pose", UIColor(red: 0.05, green: 0.27, blue: 0.49, alpha: 0.95)),             // blue
        ("Secondary pose", UIColor(red: 0.24, green: 0.20, blue: 0.54, alpha: 0.95)),   // purple (+ subgroups)
        ("Framing", UIColor(red: 0.03, green: 0.31, blue: 0.25, alpha: 0.95)),          // teal
        ("Model / Request type", UIColor(red: 0.39, green: 0.22, blue: 0.02, alpha: 0.95)),   // amber
        ("Model / Cross model gen", UIColor(red: 0.44, green: 0.17, blue: 0.07, alpha: 0.95)), // coral
        ("Model", UIColor(red: 0.27, green: 0.27, blue: 0.25, alpha: 0.95)),            // gray
    ]

    func load() async {
        if !groups.isEmpty || loading { return }
        loading = true
        defer { loading = false }
        struct G: Decodable { let name: String; let labels: [String] }
        guard let list = try? await API.get([G].self, "/label_groups") else { return }
        order = list.map { $0.name }
        groups = Dictionary(list.map { ($0.name, $0.labels) }, uniquingKeysWith: { a, _ in a })
        var m: [String: String] = [:]
        for g in list { for l in g.labels where m[l.lowercased()] == nil { m[l.lowercased()] = g.name } }
        groupOf = m
    }

    func group(of label: String) -> String? { groupOf[label.lowercased()] }

    /// the chip group a label belongs to (most specific match: "Model / Request type" before "Model")
    private func chipIndex(_ label: String) -> Int? {
        guard let g = group(of: label) else { return nil }
        if let i = Self.chipGroups.firstIndex(where: { $0.prefix == g }) { return i }
        return Self.chipGroups.firstIndex(where: { g.hasPrefix($0.prefix + " / ") })
    }

    /// sort key for viewer chips: group order, then the label's order inside its group
    func chipRank(_ label: String) -> Int? {
        guard let i = chipIndex(label), let g = group(of: label) else { return nil }
        let pos = groups[g]?.firstIndex(where: { $0.lowercased() == label.lowercased() }) ?? 0
        return i * 1000 + min(pos, 999)
    }

    func chipColor(_ label: String) -> UIColor? {
        chipIndex(label).map { Self.chipGroups[$0].color }
    }
}
