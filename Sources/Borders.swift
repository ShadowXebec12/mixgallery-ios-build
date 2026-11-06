import SwiftUI
import UIKit

/// Grid tile border colors (Settings > Grid borders): alternate colors per similar prompt (#48)
/// and/or your own color per label (#37), e.g. green for Impainted.
struct BorderRule: Codable, Hashable, Identifiable {
    var label: String       // a label name, or "impaint needed (all)" for every impaint needed label
    var hex: String
    var id: String { label }
}

enum BorderPrefs {
    static let allInpaintNeeded = "impaint needed (all)"
    private static let rulesKey = "borderRules"

    /// off | prompt | labels | both
    static var mode: String { UserDefaults.standard.string(forKey: "borderMode") ?? "off" }
    static var thickness: CGFloat {
        CGFloat((UserDefaults.standard.object(forKey: "borderThickness") as? NSNumber)?.doubleValue ?? 2.5)
    }
    static var promptA: String { UserDefaults.standard.string(forKey: "borderPromptA") ?? "#378ADD" }
    static var promptB: String { UserDefaults.standard.string(forKey: "borderPromptB") ?? "#EF9F27" }

    static var rules: [BorderRule] {
        get {
            guard let d = UserDefaults.standard.data(forKey: rulesKey),
                  let r = try? JSONDecoder().decode([BorderRule].self, from: d) else {
                return [BorderRule(label: "Impainted", hex: "#639922")]
            }
            return r
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: rulesKey) }
        }
    }

    /// Color for one tile, top rule wins; labels beat the prompt bands.
    static func color(labels: [String], band: Int?, mode: String, rules: [BorderRule]) -> UIColor? {
        if mode == "labels" || mode == "both" {
            let lower = Set(labels.map { $0.lowercased() })
            for r in rules {
                let hit = r.label == allInpaintNeeded
                    ? lower.contains { $0.contains("impaint needed") }
                    : lower.contains(r.label.lowercased())
                if hit { return UIColor(hex: r.hex) }
            }
        }
        if (mode == "prompt" || mode == "both"), let b = band {
            return UIColor(hex: b == 0 ? promptA : promptB)
        }
        return nil
    }
}

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

/// Settings > Grid borders.
struct BorderSettingsView: View {
    @AppStorage("borderMode") private var mode = "off"
    @AppStorage("borderThickness") private var thickness = 2.5
    @AppStorage("borderPromptA") private var promptA = "#378ADD"
    @AppStorage("borderPromptB") private var promptB = "#EF9F27"
    @State private var rules: [BorderRule] = BorderPrefs.rules
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                Picker("Borders", selection: $mode) {
                    Text("Off").tag("off")
                    Text("Similar prompt").tag("prompt")
                    Text("Labels").tag("labels")
                    Text("Both").tag("both")
                }
                .pickerStyle(.segmented)
                Picker("Thickness", selection: $thickness) {
                    Text("Thin").tag(1.5)
                    Text("Medium").tag(2.5)
                    Text("Thick").tag(4.0)
                }
            } footer: {
                Text("Labels win over prompt colors. If an image has several labels with a color, the top rule wins.")
            }
            Section("Label colors (drag to reorder)") {
                ForEach($rules) { $r in
                    ColorPicker(r.label, selection: Binding(
                        get: { Color(UIColor(hex: r.hex) ?? .systemGreen) },
                        set: { r.hex = UIColor($0).hexString }))
                }
                .onMove { rules.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { rules.remove(atOffsets: $0) }
                Button("+ Add label rule") { adding = true }
            }
            Section("Similar prompt colors") {
                ColorPicker("First color", selection: hexBinding($promptA))
                ColorPicker("Second color", selection: hexBinding($promptB))
            }
        }
        .navigationTitle("Grid borders")
        .toolbar { EditButton() }
        .onChange(of: rules) { BorderPrefs.rules = $0; bump() }
        .onChange(of: mode) { _ in bump() }
        .onChange(of: thickness) { _ in bump() }
        .onChange(of: promptA) { _ in bump() }
        .onChange(of: promptB) { _ in bump() }
        .sheet(isPresented: $adding) {
            BorderLabelPicker { l in
                if !rules.contains(where: { $0.label == l }) { rules.append(BorderRule(label: l, hex: "#7F77DD")) }
            }
        }
    }

    private func hexBinding(_ b: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(UIColor(hex: b.wrappedValue) ?? .systemBlue) }, set: { b.wrappedValue = UIColor($0).hexString })
    }

    private func bump() { NotificationCenter.default.post(name: .borderPrefsChanged, object: nil) }
}

private struct BorderLabelPicker: View {
    let onPick: (String) -> Void
    @ObservedObject private var catalog = LabelCatalog.shared
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button(BorderPrefs.allInpaintNeeded) { onPick(BorderPrefs.allInpaintNeeded); dismiss() }
                ForEach(catalog.names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { n in
                    Button(n) { onPick(n); dismiss() }
                }
            }
            .searchable(text: $query, prompt: "Filter labels")
            .navigationTitle("Color a label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await catalog.load(v3: false) }
    }
}

extension Notification.Name {
    static let borderPrefsChanged = Notification.Name("borderPrefsChanged")
}
