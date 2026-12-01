import SwiftUI

/// The editable parts of a prompt as the server sends them: {base, boxes, neg}.
struct EditablePrompt: Equatable {
    var base = ""
    var boxes: [String] = []
    var neg = ""

    init(_ any: Any?) {
        guard let d = any as? [String: Any] else { return }
        base = (d["base"] as? String) ?? ""
        boxes = (d["boxes"] as? [String]) ?? []
        neg = (d["neg"] as? String) ?? ""
    }
}

/// Prompt info > Edit: an edited copy of this image's prompt, kept in the gallery on the PC only (the image
/// file is never changed). Imports and char gen use it. Saving the original text removes the edit.
struct PromptEditSheet: View {
    let path: String
    @State var text: EditablePrompt
    let original: EditablePrompt
    let onSaved: () -> Void
    @State private var saving = false
    @State private var err = ""
    @State private var start = EditablePrompt(nil)
    @State private var confirmCancel = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
                Section("Full prompt") { box($text.base, 260).accessibilityIdentifier("prompt-edit-base") }
                ForEach(text.boxes.indices, id: \.self) { i in
                    Section("Character box \(i + 1)") {
                        box(Binding(get: { i < text.boxes.count ? text.boxes[i] : "" },
                                    set: { if i < text.boxes.count { text.boxes[i] = $0 } }), 110)
                    }
                }
                Section("Negative") { box($text.neg, 110) }
                Section {
                    Button("Put the original text back") { text = original }.disabled(text == original)
                } footer: {
                    Text("Saved in the gallery only. The image file is not changed.")
                }
            }
            .navigationTitle("Edit prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if text == start { dismiss() } else { confirmCancel = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving..." : "Save") { save() }
                        .disabled(saving || text == start || text.base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("prompt-edit-save")
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
        }
        .interactiveDismissDisabled(text != start)
        .onAppear { start = text }
    }

    private func box(_ t: Binding<String>, _ h: CGFloat) -> some View {
        TextEditor(text: t)
            .font(.footnote)
            .frame(minHeight: h)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
    }

    private func save() {
        saving = true
        Task { @MainActor in
            do {
                try await API.postJSON("/prompt_edit", ["p": path, "base": text.base, "boxes": text.boxes, "neg": text.neg])
                onSaved()
                dismiss()
            } catch {
                err = "Save failed: " + error.localizedDescription
                saving = false
            }
        }
    }
}

// MARK: - #106 Hide after labeling, by label type

/// Which label_groups.txt tabs hide an image after labeling. Saved as the tabs switched OFF, so a new tab
/// hides by default (what Hide after labeling did for every label before this setting).
@MainActor
enum HideTypes {
    nonisolated private static let key = "hideAfterLabelOff"
    nonisolated static var off: Set<String> {
        get { Set(Prefs.splitList(UserDefaults.standard.string(forKey: key) ?? "", "\n")) }
        set { UserDefaults.standard.set(newValue.sorted().joined(separator: "\n"), forKey: key) }
    }

    static func tab(of label: String) -> String {
        let g = LabelGroups.shared
        if let t = g.tabs.first(where: { $0.1.contains(label) })?.0 { return t }
        return g.group(of: label)?.components(separatedBy: " / ").first ?? "Other"
    }

    /// Does adding these labels take the image off the grid? (no labels added = no)
    static func hides(_ adds: [String]) -> Bool {
        let o = off
        return adds.contains { !o.contains(tab(of: $0)) }
    }
}

struct HideTypesView: View {
    @AppStorage("hideAfterLabel") private var hideAfterLabel = false
    @State private var off = HideTypes.off
    @ObservedObject private var groups = LabelGroups.shared

    var body: some View {
        List {
            Section { Toggle("Hide after labeling", isOn: $hideAfterLabel) }
            Section {
                ForEach(groups.tabs.map { $0.0 }, id: \.self) { t in
                    Toggle(t, isOn: Binding(get: { !off.contains(t) }, set: { on in
                        if on { off.remove(t) } else { off.insert(t) }
                        HideTypes.off = off
                    }))
                    .accessibilityIdentifier("hidetype-" + t)
                }
            } header: {
                Text("Label types that hide the image")
            } footer: {
                Text("A label of a switched off type is saved and the image stays in the grid.")
            }
            .disabled(!hideAfterLabel)
        }
        .navigationTitle("Hide after labeling")
        .navigationBarTitleDisplayMode(.inline)
        .task { await groups.load() }
    }
}
