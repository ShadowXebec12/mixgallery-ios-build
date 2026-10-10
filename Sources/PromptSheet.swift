import SwiftUI
import UIKit

struct PromptSheet: View {
    let row: Row
    @State private var info: [String: Any]? = nil
    @State private var err: String? = nil
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if let err = err {
                    Text(err).foregroundColor(.red)
                } else if loading {
                    ProgressView()
                }
                if let info = info {
                    Section("Image") {
                        field("File", row.n)
                        field("Seed", str(info["seed"]))
                        field("Mix id", str(info["mix_id"]))
                        field("Character", str(info["character"]))
                        field("Prompt id", str(info["prompt_id"]))
                        if !row.labels.isEmpty { field("Labels", row.labels.joined(separator: ", ")) }
                    }
                    if let secs = info["sections"] as? [String: Any] {
                        ForEach(secs.keys.sorted(), id: \.self) { k in
                            let text = str(secs[k])
                            if !text.isEmpty {
                                Section(k) { block(k, text) }
                            }
                        }
                    }
                    let full = str(info["prompt"])
                    if !full.isEmpty {
                        Section("Full prompt") { block("Prompt", full) }
                    }
                }
            }
            .navigationTitle("Prompt")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            do { info = try await API.promptJSON(row.p) }
            catch { err = error.localizedDescription }
            loading = false
        }
    }

    @ViewBuilder
    private func field(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack {
                Text(title).foregroundColor(.secondary)
                Spacer()
                Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
                Button("Copy") { Clip.copy(value) }.buttonStyle(.borderless)
            }
            .font(.footnote)
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Spacer()
                Button("Copy") { Clip.copy(text) }.buttonStyle(.borderless)
            }
            Text(text).font(.footnote).textSelection(.enabled)
        }
    }

    private func str(_ v: Any?) -> String {
        guard let v = v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let a = v as? [Any] { return a.map { str($0) }.filter { !$0.isEmpty }.joined(separator: ", ") }
        if JSONSerialization.isValidJSONObject(v),
           let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted]),
           let s = String(data: d, encoding: .utf8) { return s }
        return ""
    }
}
