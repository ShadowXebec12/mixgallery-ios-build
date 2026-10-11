import SwiftUI

struct SettingsView: View {
    @AppStorage("server") private var server = API.defaultServer
    @AppStorage("sendToPC") private var sendToPC = true
    @AppStorage("thumbShape") private var shapeRaw = ThumbShape.tall.rawValue
    @AppStorage("columns") private var columns = 3
    @AppStorage("tileButtons") private var tileButtons = false
    @AppStorage("showCount") private var showCount = true
    @AppStorage("showFilmstrip") private var showFilmstrip = true
    @AppStorage("showViewerStars") private var showViewerStars = true
    @AppStorage("slideshowSecs") private var slideshowSecs = 3.0
    @AppStorage("i2iStrength") private var i2iStrength = 0.78
    @AppStorage("crefMode") private var crefMode = "character"
    @AppStorage("crefStrength") private var crefStrength = 1.0
    @AppStorage("crefFidelity") private var crefFidelity = 1.0
    @AppStorage("chargenAccount") private var account = "default"
    @AppStorage("pinFilters") private var pinFilters = false
    @AppStorage("queueJobCmd") private var queueJobCmd = "genfilelist"
    @AppStorage("queueJobMode") private var queueJobMode = "full"
    @AppStorage("queueJobChar") private var queueJobChar = ""
    @State private var status = ""
    @State private var cacheNote = ""
    @ObservedObject private var sync = LaptopSync.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Gallery server") {
                    TextField(API.defaultServer, text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityIdentifier("settings-server")
                    Button("Test connection") { Task { await test() } }
                        .accessibilityIdentifier("settings-test")
                    if !status.isEmpty {
                        Text(status).font(.footnote).foregroundColor(.secondary)
                            .accessibilityIdentifier("settings-status")
                    }
                    Button("Reset to " + API.defaultServer) { server = API.defaultServer }
                }

                Section("Grid") {
                    Picker("Thumbnail shape", selection: $shapeRaw) {
                        ForEach(ThumbShape.allCases) { s in Text(s.title).tag(s.rawValue) }
                    }
                    Stepper("Columns: \(columns)", value: $columns, in: 1...8)
                    Toggle("Buttons over images", isOn: $tileButtons)
                        .accessibilityIdentifier("settings-tilebuttons")
                    Toggle("Show image count", isOn: $showCount)
                    Toggle("Keep filters when switching albums", isOn: $pinFilters)
                }

                Section {
                    ForEach(ViewerGesture.allCases) { g in GesturePicker(gesture: g) }
                } header: {
                    Text("Viewer gestures")
                } footer: {
                    Text("Each gesture runs the action you pick. Swipe down always closes the viewer. A triple tap action makes double tap wait a moment to see if a third tap follows.")
                }

                Section("Viewer") {
                    Toggle("Filmstrip", isOn: $showFilmstrip)
                    Toggle("Rating stars", isOn: $showViewerStars)
                    Stepper("Slideshow: \(Int(slideshowSecs)) s", value: $slideshowSecs, in: 1...60, step: 1)
                }

                Section {
                    ForEach(OrderList.allCases) { l in
                        NavigationLink(l.title) { OrderEditor(list: l) }
                            .accessibilityIdentifier("settings-order-" + l.rawValue)
                    }
                } header: {
                    Text("Order (what shows first)")
                } footer: {
                    Text("Drag to reorder the prompt sections, the viewer menu, the selection bar and the tag groups.")
                }

                Section("Generation defaults") {
                    VStack(alignment: .leading) {
                        Text("i2i strength " + String(format: "%.2f", i2iStrength)).font(.footnote)
                        Slider(value: $i2iStrength, in: 0.05...0.99, step: 0.01)
                    }
                    Picker("Char ref mode", selection: $crefMode) {
                        ForEach(GenDefaults.crefModes, id: \.self) { Text($0).tag($0) }
                    }
                    VStack(alignment: .leading) {
                        Text("Char ref strength " + String(format: "%.2f", crefStrength)).font(.footnote)
                        Slider(value: $crefStrength, in: 0...1, step: 0.05)
                    }
                    VStack(alignment: .leading) {
                        Text("Char ref fidelity " + String(format: "%.2f", crefFidelity)).font(.footnote)
                        Slider(value: $crefFidelity, in: 0...1, step: 0.05)
                    }
                    Picker("Char-gen account", selection: $account) {
                        Text("Main").tag("default")
                        Text("Alt").tag("alt")
                        Text("V5").tag("v5")
                    }
                }

                Section {
                    Picker("Send queued images as", selection: $queueJobCmd) {
                        Text("Filelist gen").tag("genfilelist")
                        Text("Regen each").tag("regen")
                        Text("i2i each").tag("i2i")
                    }
                    if queueJobCmd == "genfilelist" {
                        Picker("Filelist mode", selection: $queueJobMode) {
                            Text("full").tag("full")
                            Text("actual").tag("actual")
                            Text("i2i").tag("i2i")
                            Text("vibe+i2i").tag("vibe+i2i")
                        }
                        TextField("Character (blank = keep source)", text: $queueJobChar)
                            .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    }
                } header: {
                    Text("Queue for job")
                } footer: {
                    Text("What the Jobs tab does with images you queued (gesture, viewer menu or selection bar).")
                }

                Section {
                    Text(sync.status.isEmpty ? "Not synced yet" : sync.status)
                        .font(.footnote).foregroundColor(.secondary)
                        .accessibilityIdentifier("settings-sync-status")
                    Button("Back up to the laptop now") { Task { await sync.push() } }
                    Button("Restore from the laptop") { Task { await sync.pull(force: true) } }
                } header: {
                    Text("Backup on the laptop")
                } footer: {
                    Text("Bookmarks, recent searches, saved jobs, queued images, gestures, order and the other settings are saved on the PC through the gallery server, so they come back after deleting or downgrading the app.")
                }

                Section("Other") {
                    Toggle("Copies also go to the PC clipboard", isOn: $sendToPC)
                    Button("Clear image cache") {
                        ImageLoader.shared.clearCache()
                        cacheNote = "Cache cleared"
                    }
                    if !cacheNote.isEmpty { Text(cacheNote).font(.footnote).foregroundColor(.secondary) }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func test() async {
        status = "Testing..."
        do {
            let p = try await API.get([Pose].self, "/poses")
            status = "Connected. \(p.count) albums."
        } catch {
            status = "Failed: " + error.localizedDescription
        }
    }
}

/// One gesture's action picker.
struct GesturePicker: View {
    let gesture: ViewerGesture
    @State private var value: String

    init(gesture: ViewerGesture) {
        self.gesture = gesture
        _value = State(initialValue: gesture.action.rawValue)
    }

    var body: some View {
        Picker(gesture.title, selection: $value) {
            ForEach(GestureAction.allCases) { a in Text(a.title).tag(a.rawValue) }
        }
        .onChange(of: value) { v in UserDefaults.standard.set(v, forKey: gesture.key) }
        .accessibilityIdentifier("settings-gesture-" + gesture.rawValue)
    }
}

/// Drag-to-reorder editor for one ordered list.
struct OrderEditor: View {
    let list: OrderList
    @State private var ids: [String]

    init(list: OrderList) {
        self.list = list
        _ids = State(initialValue: list.current)
    }

    var body: some View {
        List {
            Section {
                ForEach(ids, id: \.self) { id in
                    Text(list.name(id))
                }
                .onMove { from, to in
                    ids.move(fromOffsets: from, toOffset: to)
                    list.save(ids)
                }
            } footer: {
                Text("Drag the handles. The top item shows first.")
            }
            Section {
                Button("Reset to the default order") {
                    list.reset()
                    ids = list.current
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
