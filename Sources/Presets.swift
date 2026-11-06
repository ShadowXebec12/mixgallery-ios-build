import SwiftUI

/// A Discord bot /phonesettings preset from GET /phone_presets ("" = the current settings).
struct PhonePreset: Decodable, Identifiable, Hashable {
    let name: String
    let label: String
    let summary: String?
    var id: String { name.isEmpty ? "__current" : name }
}

extension GenService {
    /// Gen every path with a Discord preset in ONE request; the PC feeds the gens itself, so a
    /// locked phone can't stall it. Paths only, no image upload.
    static func sendPresetBatch(paths: [String], preset: String) async -> String {
        do {
            let d = try await API.postJSON("/regen_phone_batch", ["preset": preset, "paths": paths], timeout: 120)
            let n = (d["queued"] as? NSNumber)?.intValue ?? paths.count
            return "Queued \(n) with " + (preset.isEmpty ? "current settings" : "preset \"\(preset)\"")
        } catch {
            return "Preset gen failed: " + error.localizedDescription
        }
    }
}

/// Picker of Discord presets; with only one it is used straight away.
struct PresetPickerSheet: View {
    let onPick: (String) -> Void
    @State private var presets: [PhonePreset] = []
    @State private var err = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
                ForEach(presets) { p in
                    Button {
                        onPick(p.name)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.label)
                            if let s = p.summary, !s.isEmpty {
                                Text(s).font(.caption).foregroundColor(.secondary).lineLimit(2)
                            }
                        }
                    }
                    .accessibilityIdentifier("preset-" + p.id)
                }
            }
            .navigationTitle("Generate with preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            do {
                presets = try await API.get([PhonePreset].self, "/phone_presets")
                if presets.isEmpty { err = "No Discord presets. Run /phonesettings in Discord first." }
                if presets.count == 1 { onPick(presets[0].name); dismiss() }
            } catch {
                err = error.localizedDescription
            }
        }
    }
}
