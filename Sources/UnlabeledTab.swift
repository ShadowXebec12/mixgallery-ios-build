import SwiftUI

struct UnlabeledGroup: Decodable, Identifiable, Hashable {
    let pose: String
    let count: Int
    let sample: String?
    var id: String { pose }
}

struct UnlabeledResponse: Decodable {
    let groups: [UnlabeledGroup]
    let total: Int?
    let sources: [String]?
}

/// Images that have no label yet, grouped by the pose the classifier gave them. Label one and it leaves.
struct UnlabeledTab: View {
    @State private var groups: [UnlabeledGroup] = []
    @State private var total = 0
    @State private var sources: [String] = []
    @State private var query = ""
    @State private var err = ""
    @State private var loading = false
    @State private var path: [Source] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Text("\(total.formatted()) unlabeled images in \(groups.count) classifier groups")
                        .font(.footnote).foregroundColor(.secondary)
                        .accessibilityIdentifier("unlabeled-total")
                    if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.red) }
                } footer: {
                    Text("Grouped by the pose the classifier gave each image. Add a label to an image and it leaves this list."
                         + (sources.isEmpty ? "" : " Source: " + sources.joined(separator: ", ") + "."))
                }
                Section("Classifier groups") {
                    if loading && groups.isEmpty { ProgressView() }
                    ForEach(groups.filter { query.isEmpty || $0.pose.localizedCaseInsensitiveContains(query) }) { g in
                        NavigationLink(value: Source(kind: .unlabeled, name: g.pose)) {
                            HStack(spacing: 12) {
                                PathThumb(path: g.sample)
                                    .frame(width: 46, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                Text(g.pose)
                                Spacer()
                                Text(g.count.formatted()).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .accessibilityIdentifier("unlabeled-group-" + g.pose)
                    }
                }
            }
            .searchable(text: $query, prompt: "Filter groups")
            .navigationTitle("Unlabeled")
            .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
            .refreshable { await load() }
        }
        // counts change as images get labeled: reload whenever the list comes back on screen
        .task(id: path.isEmpty) { if path.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let r = try await API.get(UnlabeledResponse.self, "/unlabeled")
            groups = r.groups.sorted { $0.count != $1.count ? $0.count > $1.count : $0.pose < $1.pose }
            total = r.total ?? groups.reduce(0) { $0 + $1.count }
            sources = r.sources ?? []
            err = ""
        } catch {
            err = error.localizedDescription
        }
    }
}
