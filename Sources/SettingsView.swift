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
    @AppStorage("viewerEdgeTap") private var viewerEdgeTap = true
    @AppStorage("viewerAutoHideSecs") private var viewerAutoHideSecs = 3.0
    @AppStorage("viewerChipPose") private var chipPose = true
    @AppStorage("viewerChipMix") private var chipMix = true
    @AppStorage("viewerChipChar") private var chipChar = true
    @AppStorage("chipScope_label") private var scopeLabel = false
    @AppStorage("chipScope_mix") private var scopeMix = false
    @AppStorage("chipScope_char") private var scopeChar = false
    @AppStorage("chipScope_prompt") private var scopePrompt = false
    @AppStorage("viewerChipStyle") private var chipStyle = true
    @AppStorage("viewerQuickTags") private var viewerQuickTags = true
    @AppStorage("viewerQuickTagKeys") private var quickTagKeys = Prefs.defaultQuickTagKeys
    @AppStorage("viewerLabelButtons") private var labelButtons = ""
    @AppStorage("gridMenuLabels") private var gridMenuLabels = ""
    @AppStorage("permaExcludeLabels") private var permaExclude = ""
    @AppStorage("viewerAdvanceRate") private var advanceRate = false
    @AppStorage("viewerAdvanceFav") private var advanceFav = false
    @AppStorage("viewerAdvanceLabel") private var advanceLabel = false
    @AppStorage("i2iStrength") private var i2iStrength = 0.78
    @AppStorage("crefMode") private var crefMode = "character"
    @AppStorage("crefStrength") private var crefStrength = 1.0
    @AppStorage("crefFidelity") private var crefFidelity = 1.0
    @AppStorage("chargenAccount") private var account = "default"
    @AppStorage("pinFilters") private var pinFilters = false
    @AppStorage("clearSelAfterLabel") private var clearSelAfterLabel = true
    @AppStorage("selectionBarStyle") private var selectionBarStyle = "pill"
    @AppStorage("queueJobCmd") private var queueJobCmd = "genfilelist"
    @AppStorage("queueJobMode") private var queueJobMode = "full"
    @AppStorage("queueJobChar") private var queueJobChar = ""
    @State private var status = ""
    @State private var cacheNote = ""
    @ObservedObject private var sync = LaptopSync.shared
    @Environment(\.dismiss) private var dismiss

    /// "0.9 (43de9d0)" = version + the commit CI built (GitCommit, set by build-ios.yml), so it matches
    /// the IPA file name; "0.6 (build 1)" for a local build without it. Read from the bundle.
    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        if let c = info["GitCommit"] as? String, !c.isEmpty { return "\(short) (\(c))" }
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(short) (build \(build))"
    }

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
                    NavigationLink("Grid borders") { BorderSettingsView() }
                        .accessibilityIdentifier("settings-borders")
                    NavigationLink("Label badges (\(Prefs.labelBadges.count))") { BadgeSettingsView() }
                        .accessibilityIdentifier("settings-badges")
                    NavigationLink("Long press labels (\(Prefs.splitList(gridMenuLabels, "\n").count) of 8)") {
                        LabelButtonChooser(saved: $gridMenuLabels, title: "Long press labels",
                                           pickedHeader: "Shown when you hold an image (max 8)")
                    }
                    .accessibilityIdentifier("settings-gridmenulabels")
                    Picker("Selection bar", selection: $selectionBarStyle) {
                        Text("Icon pill (HashPhotos)").tag("pill")
                        Text("Classic buttons").tag("classic")
                    }
                        .accessibilityIdentifier("settings-tilebuttons")
                    Toggle("Show image count", isOn: $showCount)
                    Toggle("Keep filters when switching albums", isOn: $pinFilters)
                    NavigationLink("Hide after labeling: label types") { HideTypesView() }
                        .accessibilityIdentifier("settings-hidetypes")
                    Toggle("Clear selection after labeling", isOn: $clearSelAfterLabel)
                        .accessibilityIdentifier("settings-clearselafterlabel")
                    NavigationLink("Always excluded labels (\(Prefs.splitList(permaExclude, "\n").count))") {
                        LabelButtonChooser(saved: $permaExclude, title: "Always excluded", pickedHeader: "Excluded from every grid")
                    }
                    .accessibilityIdentifier("settings-permaexclude")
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
                    Toggle("Tap the left or right edge to change image", isOn: $viewerEdgeTap)
                        .accessibilityIdentifier("settings-edgetap")
                    Stepper(viewerAutoHideSecs > 0 ? "Hide controls after \(Int(viewerAutoHideSecs)) s" : "Hide controls: never",
                            value: $viewerAutoHideSecs, in: 0...30, step: 1)
                        .accessibilityIdentifier("settings-autohide")
                }

                Section {
                    Toggle("Pose labels", isOn: $chipPose)
                    Toggle("Mix id", isOn: $chipMix)
                    Toggle("Character", isOn: $chipChar)
                    Toggle("Style labels", isOn: $chipStyle)
                    Toggle("Label chip opens every album", isOn: $scopeLabel)
                    Toggle("Mix chip opens every album", isOn: $scopeMix)
                    Toggle("Character chip opens every album", isOn: $scopeChar)
                    Toggle("Prompt id chip opens every album", isOn: $scopePrompt)
                } header: {
                    Text("Viewer chips")
                } footer: {
                    Text("Shown at the top of the viewer. Tap a chip to filter the grid to it (this view, or every album when switched on above). Hold a chip for This view / Everywhere / Copy.")
                }

                Section {
                    Toggle("Show buttons near the bottom", isOn: $viewerQuickTags)
                        .accessibilityIdentifier("settings-viewerquicktags")
                    NavigationLink("Quick tags (\(Prefs.splitList(quickTagKeys, ",").count) of \(Prefs.maxQuickTagButtons))") {
                        QuickTagChooser(saved: $quickTagKeys)
                    }
                    .accessibilityIdentifier("settings-quicktagkeys")
                    NavigationLink("Labels (\(Prefs.splitList(labelButtons, "\n").count))") {
                        LabelButtonChooser(saved: $labelButtons)
                    }
                    .accessibilityIdentifier("settings-labelbuttons")
                } header: {
                    Text("Viewer buttons")
                } footer: {
                    Text("Up to five quick tags, plus any labels you pick. Tap a button to add it to the image, tap again to remove it.")
                }

                Section {
                    Toggle("After a rating", isOn: $advanceRate)
                        .accessibilityIdentifier("settings-advance-rate")
                    Toggle("After a favorite", isOn: $advanceFav)
                        .accessibilityIdentifier("settings-advance-fav")
                    Toggle("After a quick tag or label", isOn: $advanceLabel)
                        .accessibilityIdentifier("settings-advance-label")
                } header: {
                    Text("Go to the next image by itself")
                } footer: {
                    Text("Only when something is added in the viewer (stars, heart, the buttons near the bottom). Clearing a rating, unfavoriting or removing a tag stays on the image.")
                }

                Section {
                    ForEach(OrderList.allCases) { l in
                        NavigationLink(l.title) { OrderEditor(list: l) }
                            .accessibilityIdentifier("settings-order-" + l.rawValue)
                    }
                    // #106: the labels inside the selection bar's Fix and Body menus
                    ForEach(MenuOrder.allCases) { m in
                        NavigationLink(m.title + " labels") { MenuOrderSettings(menu: m) }
                            .accessibilityIdentifier("settings-menuorder-" + m.rawValue)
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

                Section("Slideshows") {
                    NavigationLink("Saved slideshows") { SlideshowsView() }
                        .accessibilityIdentifier("settings-slideshows")
                }

                Section("Other") {
                    Toggle("Copies also go to the PC clipboard", isOn: $sendToPC)
                    Button("Clear image cache") {
                        ImageLoader.shared.clearCache()
                        cacheNote = "Cache cleared"
                    }
                    if !cacheNote.isEmpty { Text(cacheNote).font(.footnote).foregroundColor(.secondary) }
                }

                // So "which build is actually on the phone?" is answerable without unzipping an IPA.
                Section("About") {
                    HStack {
                        Text("Version").foregroundColor(.secondary)
                        Spacer()
                        Text(Self.versionText).textSelection(.enabled)
                            .accessibilityIdentifier("settings-version")
                    }
                    .font(.footnote)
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

/// Which quick tags show as buttons in the viewer (at most five).
struct QuickTagChooser: View {
    @Binding var saved: String

    private var picked: Set<String> { Set(Prefs.splitList(saved, ",")) }

    var body: some View {
        List {
            Section {
                ForEach(QuickTags.all, id: \.key) { q in
                    let on = picked.contains(q.key)
                    Button { toggle(q.key) } label: {
                        HStack {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(on ? .green : .secondary)
                            Text(q.title).foregroundColor(.primary)
                            Spacer()
                        }
                    }
                    .disabled(!on && picked.count >= Prefs.maxQuickTagButtons)
                    .accessibilityIdentifier("pick-quicktag-" + q.key)
                }
            } footer: {
                Text("\(picked.count) of \(Prefs.maxQuickTagButtons) picked. Remove one to pick another.")
            }
        }
        .navigationTitle("Quick tag buttons")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toggle(_ key: String) {
        var p = picked
        if p.contains(key) { p.remove(key) } else if p.count < Prefs.maxQuickTagButtons { p.insert(key) }
        saved = QuickTags.all.map { $0.key }.filter { p.contains($0) }.joined(separator: ",")
    }
}

/// Which labels show as add / remove buttons in the viewer.
struct LabelButtonChooser: View {
    @Binding var saved: String
    var title = "Label buttons"
    var pickedHeader = "Shown in the viewer"
    @StateObject private var catalog = LabelCatalog.shared
    @State private var query = ""

    private var picked: [String] { Prefs.splitList(saved, "\n") }

    private var others: [String] {
        let p = Set(picked)
        return catalog.names.filter { !p.contains($0) && LabelMatch.matches($0, query) }
    }

    var body: some View {
        List {
            if !picked.isEmpty {
                Section(pickedHeader) {
                    ForEach(picked, id: \.self) { n in
                        Button { toggle(n) } label: {
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                                Text(n).foregroundColor(.primary)
                                Spacer()
                            }
                        }
                    }
                }
            }
            Section("All labels") {
                ForEach(others, id: \.self) { n in
                    Button { toggle(n) } label: {
                        HStack {
                            Image(systemName: "circle").foregroundColor(.secondary)
                            Text(n).foregroundColor(.primary)
                            Spacer()
                        }
                    }
                    .accessibilityIdentifier("pick-labelbutton-" + n)
                }
            }
        }
        .searchable(text: $query, prompt: "Find a label")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await catalog.load(v3: false) }
    }

    private func toggle(_ name: String) {
        var p = picked
        if let i = p.firstIndex(of: name) { p.remove(at: i) } else { p.append(name) }
        saved = p.joined(separator: "\n")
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

/// Drag-to-reorder editor for one ordered list, with a switch per entry so single items can be
/// turned off without losing their place in the order.
struct OrderEditor: View {
    let list: OrderList
    @State private var ids: [String]
    @State private var hidden: Set<String>

    init(list: OrderList) {
        self.list = list
        _ids = State(initialValue: list.current)
        _hidden = State(initialValue: list.hidden)
    }

    var body: some View {
        List {
            Section {
                ForEach(ids, id: \.self) { id in
                    HStack {
                        Text(list.name(id))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { !hidden.contains(id) },
                            set: { on in
                                if on { hidden.remove(id) } else { hidden.insert(id) }
                                list.setHidden(hidden)
                            }))
                            .labelsHidden()
                            .accessibilityIdentifier("order-show-" + id)
                    }
                }
                .onMove { from, to in
                    ids.move(fromOffsets: from, toOffset: to)
                    list.save(ids)
                }
            } footer: {
                Text("Drag the handles to reorder. The top item shows first. Switch one off to hide it.")
            }
            Section {
                Button("Reset to the default order") {
                    list.reset()
                    list.resetHidden()
                    ids = list.current
                    hidden = list.hidden
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
