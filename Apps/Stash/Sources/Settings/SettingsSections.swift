#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import CloudSharing
import CloudUpload
import FolderWatch
import Preferences
import ShelfUI
import StashCore
import SwiftUI

// MARK: - Cloud Sharing (I2–I10)

struct CloudSettingsView: View {
    @Bindable var model: SettingsModel
    let cloud: CloudCoordinator
    @State private var secret = ""
    @State private var status: String?
    @State private var busy = false
    @State private var historyQuery = ""

    private var c: Binding<CloudSettings> { $model.settings.cloud }

    var body: some View {
        Form {
            SectionHeader(section: .cloud, subtitle: "Upload to your own storage and copy a link. Stash runs no servers; keys stay in your Keychain.")
            if !model.settings.onlineFeaturesEnabled {
                Label("Network features are turned off in General.", systemImage: "wifi.slash").foregroundStyle(.secondary)
            }
            Section("S3 / S3-Compatible (Amazon S3, Cloudflare R2, Backblaze B2, MinIO…)") {
                Toggle("Enable", isOn: enabled(.s3))
                Picker("Provider", selection: c.s3.provider) {
                    ForEach(S3Configuration.Provider.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                TextField("Bucket", text: c.s3.bucket)
                TextField("Region", text: c.s3.region, prompt: Text(model.settings.cloud.s3.provider == .aws ? "us-east-1" : "auto"))
                if model.settings.cloud.s3.provider == .compatible {
                    TextField("Endpoint", text: c.s3.endpoint, prompt: Text(verbatim: "https://<account>.r2.cloudflarestorage.com/<bucket>"))
                }
                TextField("Public URL (optional)", text: c.s3.customDomain, prompt: Text(verbatim: "https://files.example.com"))
                TextField("Path", text: c.s3.pathTemplate)
                    .help("Tokens: {UUID}, {Filename}, {Date}")
                TextField("Access key ID", text: c.s3.accessKeyID)
                SecureField("Secret access key", text: $secret, prompt: Text(Keychain.get("s3.secret") == nil ? "Required" : "Saved in Keychain"))
                    .onSubmit(saveSecret)
                Picker("Access", selection: c.s3.acl) {
                    ForEach(S3Configuration.ACL.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                Toggle("Presigned links", isOn: c.s3.presign)
                if model.settings.cloud.s3.presign {
                    Stepper("Links expire after \(model.settings.cloud.s3.presignExpirySeconds / 86_400) days",
                            value: Binding(get: { model.settings.cloud.s3.presignExpirySeconds / 86_400 },
                                           set: { model.settings.cloud.s3.presignExpirySeconds = $0 * 86_400 }), in: 1...7)
                }
                Toggle("Upload without showing options", isOn: c.s3.skipSheet)
                HStack {
                    Button("Test Credentials") { test() }.disabled(busy)
                    if busy { ProgressView().controlSize(.small) }
                    if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Remove Keys", role: .destructive) { cloud.disconnect(.s3); secret = ""; status = "Keys removed" }
                }
            }
            Section("iCloud Drive") {
                Toggle("Enable", isOn: enabled(.iCloud))
                if !ICloudUploader.isAvailable {
                    Text("Needs a build signed with your Apple ID team and iCloud Drive turned on.").font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach([CloudProvider.dropbox, .googleDrive, .oneDrive], id: \.self) { provider in
                Section(LocalizedStringKey(provider.title)) {
                    TextField("OAuth client ID", text: clientID(provider))
                        .help("Create a free app in the provider's developer console with redirect URI http://127.0.0.1 (any port).")
                    HStack {
                        if Keychain.tokens(for: provider) != nil {
                            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Spacer()
                            Button("Disconnect") { cloud.disconnect(provider); model.settings = model.store.settings }
                        } else {
                            Spacer()
                            Button("Connect…") { connect(provider) }
                                .disabled(model.settings.cloud.clientID(for: provider).isEmpty || busy)
                        }
                    }
                }
            }
            Section("Imgur") {
                Toggle("Enable", isOn: enabled(.imgur))
                TextField("Client ID", text: c.imgurClientID)
            }
            Section("Recent Uploads") {
                TextField("Search", text: $historyQuery)
                let records = model.settings.cloud.history.filtered(historyQuery)
                if records.isEmpty { Text("No uploads yet").foregroundStyle(.secondary) }
                ForEach(records) { record in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(record.title).lineLimit(1)
                            Text("\(record.provider.title) · \(record.date.formatted(date: .abbreviated, time: .shortened))\(record.isExpired() ? " · expired" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { NSWorkspace.shared.open(record.link) } label: { Image(systemName: "safari") }.help("Open Link")
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(record.link.absoluteString, forType: .string)
                        } label: { Image(systemName: "link") }.help("Copy Link")
                        Button(role: .destructive) { delete(record) } label: { Image(systemName: "trash") }.help("Delete & Revoke Link")
                    }
                    .buttonStyle(.borderless)
                }
                if !model.settings.cloud.history.records.isEmpty {
                    Button("Clear History") { model.settings.cloud.history = UploadHistory() }
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear(perform: saveSecret)
    }

    private func enabled(_ p: CloudProvider) -> Binding<Bool> {
        Binding(get: { model.settings.cloud.enabled.contains(p) }, set: { on in
            if on { model.settings.cloud.enabled.insert(p) } else { model.settings.cloud.enabled.remove(p) }
        })
    }

    private func clientID(_ p: CloudProvider) -> Binding<String> {
        switch p {
        case .dropbox: c.dropboxClientID
        case .googleDrive: c.googleClientID
        case .oneDrive: c.oneDriveClientID
        default: c.imgurClientID
        }
    }

    private func saveSecret() {
        let s = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        _ = Keychain.set(s, for: "s3.secret")
        secret = ""
        status = "Secret saved to Keychain"
    }

    private func test() {
        saveSecret()
        busy = true
        status = nil
        Task {
            do { try await cloud.testS3Credentials(); status = "✓ Credentials work" } catch { status = error.localizedDescription }
            busy = false
        }
    }

    private func connect(_ p: CloudProvider) {
        busy = true
        Task {
            do { try await cloud.connect(p) } catch { status = error.localizedDescription }
            model.settings = model.store.settings
            busy = false
        }
    }

    private func delete(_ record: UploadRecord) {
        Task {
            do { try await cloud.delete(record) } catch {
                status = error.localizedDescription
                model.store.update { $0.cloud.history.remove(record.id) }
            }
            model.settings = model.store.settings
        }
    }
}

// MARK: - Screenshots (K5)

struct ScreenshotSettingsView: View {
    @Bindable var model: SettingsModel
    private var s: Binding<ScreenshotSettings> { $model.settings.screenshots }

    var body: some View {
        Form {
            SectionHeader(section: .screenshots, subtitle: "Capture screenshots straight into a shelf with Stash's own shortcuts or from the menu bar.")
            Section {
                Toggle("Enable built-in screenshots", isOn: s.enabled)
                LabeledContent("Save to") {
                    HStack {
                        Text(model.settings.screenshots.saveFolder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Temporary folder")
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button("Choose…") { if let url = AppPicker.chooseFolder() { model.settings.screenshots.saveFolder = url.path } }
                        if model.settings.screenshots.saveFolder != nil {
                            Button("Reset") { model.settings.screenshots.saveFolder = nil }
                        }
                    }
                }
                Picker("Show in", selection: s.showIn) {
                    ForEach(WatchedFolder.ShowIn.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                Picker("Format", selection: s.format) {
                    ForEach(ScreenshotSettings.Format.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                Toggle("Exclude window shadow", isOn: s.excludeWindowShadow)
                Toggle("Copy to clipboard", isOn: s.copyToClipboard)
            }
            .disabled(false)
            Section("Shortcuts") {
                ForEach([GlobalShortcut.captureScreen, .captureWindow, .captureArea], id: \.self) { sc in
                    let b = model.binding(sc)
                    HStack {
                        Toggle(LocalizedStringKey(sc.title), isOn: b.enabled)
                        Spacer()
                        ShortcutRecorder(binding: b).disabled(!b.wrappedValue.enabled)
                    }
                }
            }
            Section("Menu Bar") {
                ForEach(ScreenshotSettings.Mode.allCases, id: \.self) { mode in
                    Toggle(LocalizedStringKey(mode.title), isOn: Binding(get: { model.settings.screenshots.menuBarModes.contains(mode) }, set: { on in
                        if on { model.settings.screenshots.menuBarModes.insert(mode) } else { model.settings.screenshots.menuBarModes.remove(mode) }
                    }))
                }
            }
            Section {
                Text("Capturing needs Screen Recording permission (System Settings → Privacy & Security). To pick up screenshots taken with ⌘⇧3/4/5 instead, add a Screenshots folder in Folder Monitoring.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Custom Actions (G13) and Custom Scripts (G14)

struct CustomActionsSettings: View {
    @Bindable var model: SettingsModel
    @State private var editing: CustomAction?
    @State private var showScripts = false

    var body: some View {
        Form {
            SectionHeader(section: .customActions, subtitle: "Save a built-in action with preset options under its own name. It runs in one click, without asking.")
            Section("Custom Actions") {
                if model.settings.customActions.isEmpty { Text("No custom actions").foregroundStyle(.secondary) }
                ForEach(model.settings.customActions) { custom in
                    HStack {
                        Label(custom.name, systemImage: custom.action.symbol)
                        Spacer()
                        Text(LocalizedStringKey(custom.action.title)).foregroundStyle(.secondary).font(.callout)
                        Button("Edit") { editing = custom }
                        Button(role: .destructive) { model.settings.customActions.removeAll { $0.id == custom.id } } label: { Image(systemName: "trash") }
                    }
                    .buttonStyle(.borderless)
                }
                .onMove { model.settings.customActions.move(fromOffsets: $0, toOffset: $1) }
                Menu("Add Custom Action") {
                    ForEach(CustomAction.supportedActions, id: \.self) { id in
                        Button(LocalizedStringKey(id.title)) { editing = CustomAction(name: id.title.replacingOccurrences(of: "…", with: ""), action: id) }
                    }
                }
                .fixedSize()
            }
            Section("Custom Scripts") {
                LabeledContent("\(model.settings.customScripts.count) scripts") { Button("Edit…") { showScripts = true } }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { custom in
            CustomActionEditor(custom: custom) { saved in
                if let i = model.settings.customActions.firstIndex(where: { $0.id == saved.id }) {
                    model.settings.customActions[i] = saved
                } else {
                    model.settings.customActions.append(saved)
                }
            }
        }
        .sheet(isPresented: $showScripts) { ScriptsSheet(model: model) }
    }
}

struct CustomActionEditor: View {
    @State var custom: CustomAction
    let onSave: (CustomAction) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom Action").font(.headline)
            Form {
                TextField("Name", text: $custom.name)
                LabeledContent("Action") { Label(LocalizedStringKey(custom.action.title), systemImage: custom.action.symbol) }
                Toggle("Show in main menu", isOn: $custom.showInMainMenu)
                if custom.action == .openWith {
                    LabeledContent("Application") {
                        HStack {
                            Text(path("app").map { FileManager.default.displayName(atPath: $0) } ?? "Ask each time").foregroundStyle(.secondary)
                            Button("Choose…") { if let url = AppPicker.choose() { custom.parameters["app"] = PresetValue.folder(url.path).encoded } }
                        }
                    }
                }
                if let fields = ActionRunner.presetFields(for: custom.action) {
                    Section("Options") {
                        ForEach(fields.filter(visible)) { field in fieldEditor(field) }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(custom); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(custom.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460, height: 480)
    }

    private func path(_ key: String) -> String? {
        guard case .folder(let p)? = custom.parameters[key].flatMap(PresetValue.init(encoded:)), !p.isEmpty else { return nil }
        return p
    }

    private func value(_ field: FormField) -> FormValue {
        custom.parameters[field.id].flatMap(PresetValue.init(encoded:)).map(ActionRunner.formValue) ?? field.initial
    }

    private func set(_ field: FormField, _ v: FormValue) { custom.parameters[field.id] = ActionRunner.presetValue(v).encoded }

    private func visible(_ field: FormField) -> Bool {
        guard let cond = field.visibleWhen, let other = ActionRunner.presetFields(for: custom.action)?.first(where: { $0.id == cond.field }) else { return true }
        return value(other) == cond.equals
    }

    @ViewBuilder
    private func fieldEditor(_ field: FormField) -> some View {
        switch field.kind {
        case .text(let placeholder, let secure):
            let b = Binding(get: { value(field).string }, set: { set(field, .text($0)) })
            if secure { SecureField(field.label, text: b, prompt: Text(placeholder)) } else { TextField(field.label, text: b, prompt: Text(placeholder)) }
        case .number(let range, let step, let suffix):
            let b = Binding(get: { value(field).double ?? range.lowerBound }, set: { set(field, .number($0)) })
            Stepper("\(field.label): \(Int(b.wrappedValue))\(suffix)", value: b, in: range, step: step)
        case .choice(let options):
            Picker(field.label, selection: Binding(get: { value(field).string }, set: { set(field, .choice($0)) })) {
                ForEach(options, id: \.id) { Text(LocalizedStringKey($0.title)).tag($0.id) }
            }
        case .toggle:
            Toggle(field.label, isOn: Binding(get: { value(field).bool }, set: { set(field, .bool($0)) }))
        case .folder:
            LabeledContent(field.label) {
                HStack {
                    Text(value(field).url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Ask each time").foregroundStyle(.secondary)
                    Button("Choose…") { if let url = AppPicker.chooseFolder() { set(field, .folder(url)) } }
                }
            }
        }
    }
}

struct ScriptsSheet: View {
    @Bindable var model: SettingsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom scripts").font(.headline)
            Text("Shell scripts receive the shelf's file paths as arguments; Automator workflows receive the files as input.")
                .font(.callout).foregroundStyle(.secondary)
            Form {
                if model.settings.customScripts.isEmpty { Text("No scripts").foregroundStyle(.secondary) }
                ForEach($model.settings.customScripts) { $script in
                    Section {
                        TextField("Name", text: $script.name)
                        LabeledContent(script.kind == .automator ? "Workflow" : "Script") {
                            Text((script.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        }
                        Picker("Output", selection: $script.output) {
                            ForEach(CustomScript.Output.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                        }
                        Toggle("Close shelf on success", isOn: $script.closeShelfOnSuccess)
                        Toggle("Show in main menu", isOn: $script.showInMainMenu)
                        Button("Remove", role: .destructive) { model.settings.customScripts.removeAll { $0.id == script.id } }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Add Script…") { add() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 520)
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Choose shell scripts or Automator workflows"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            model.settings.customScripts.append(CustomScript(name: url.deletingPathExtension().lastPathComponent, path: url.path))
        }
    }
}

// MARK: - Instant Actions (H)

struct InstantActionsSettings: View {
    @Bindable var model: SettingsModel
    private var config: Binding<InstantActionsConfig> { $model.settings.instantActions }

    var body: some View {
        Form {
            SectionHeader(section: .instantActions, subtitle: "Drop files onto a button that appears while you drag — between \(InstantActionsConfig.minimum) and \(InstantActionsConfig.maximum) actions.")
            Section {
                Toggle("Show Instant Actions while dragging", isOn: config.enabled)
            }
            Section("Actions (drag to reorder)") {
                ForEach(config.slots) { $slot in
                    HStack {
                        let e = entry(slot)
                        Image(systemName: e.symbol)
                            .frame(width: 26, height: 26)
                            .foregroundStyle(.white)
                            .background(Color(nsColor: ShelfPalette.color(slot.colorIndex) ?? .controlAccentColor).gradient, in: Circle())
                        Text(e.title)
                        Spacer()
                        if slot.allowsCustomIcon {
                            TextField("Symbol", text: Binding(get: { slot.symbol ?? "" }, set: { slot.symbol = $0.isEmpty ? nil : $0 }), prompt: Text("SF Symbol"))
                                .labelsHidden()
                                .frame(width: 120)
                            Picker("", selection: $slot.colorIndex) {
                                Text("Accent").tag(Int?.none)
                                ForEach(ShelfPalette.names.indices, id: \.self) { Text(ShelfPalette.names[$0]).tag(Int?.some($0)) }
                            }
                            .labelsHidden().frame(width: 90)
                        }
                        Button(role: .destructive) { _ = model.settings.instantActions.remove(slot.id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .disabled(model.settings.instantActions.slots.count <= InstantActionsConfig.minimum)
                    }
                }
                .onMove { model.settings.instantActions.slots.move(fromOffsets: $0, toOffset: $1) }
                Menu("Add Action") {
                    ForEach(ActionID.Category.allCases.filter { $0 != .shelf }, id: \.self) { cat in
                        Menu(LocalizedStringKey(cat.title)) {
                            ForEach(ActionID.allCases.filter { $0.category == cat }, id: \.self) { id in
                                Button(LocalizedStringKey(id.title)) { _ = model.settings.instantActions.add(.builtIn(id)) }
                            }
                        }
                    }
                    if !model.settings.customActions.isEmpty {
                        Menu("Custom Actions") {
                            ForEach(model.settings.customActions) { c in Button(c.name) { _ = model.settings.instantActions.add(.custom(c.id)) } }
                        }
                    }
                    if !model.settings.customScripts.isEmpty {
                        Menu("Custom Scripts") {
                            ForEach(model.settings.customScripts) { s in Button(s.name) { _ = model.settings.instantActions.add(.script(s.id)) } }
                        }
                    }
                }
                .fixedSize()
                .disabled(model.settings.instantActions.slots.count >= InstantActionsConfig.maximum)
            }
            Section {
                Button("Restore Defaults") { model.settings.instantActions = InstantActionsConfig() }
            }
        }
        .formStyle(.grouped)
    }

    private func entry(_ slot: InstantActionSlot) -> (title: String, symbol: String) {
        switch slot.target {
        case .builtIn(let id): (id.title.replacingOccurrences(of: "…", with: ""), slot.symbol ?? id.symbol)
        case .custom(let uuid):
            model.settings.customActions.first { $0.id == uuid }.map { ($0.name, slot.symbol ?? $0.action.symbol) } ?? ("Missing action", "questionmark")
        case .script(let uuid):
            model.settings.customScripts.first { $0.id == uuid }.map { ($0.name, slot.symbol ?? "terminal") } ?? ("Missing script", "questionmark")
        }
    }
}

// MARK: - Folder Monitoring (K1–K4)

struct FolderSettings: View {
    @Bindable var model: SettingsModel
    @State private var editing: WatchedFolder?

    var body: some View {
        Form {
            SectionHeader(section: .folders, subtitle: "Watch folders and open new files in a shelf — Downloads, Desktop, or the folder macOS saves screenshots to.")
            Section("Watched Folders") {
                if model.settings.watchedFolders.isEmpty { Text("No folders").foregroundStyle(.secondary) }
                ForEach($model.settings.watchedFolders) { $folder in
                    HStack {
                        Toggle("", isOn: $folder.enabled).labelsHidden()
                        Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 20, height: 20)
                        VStack(alignment: .leading) {
                            Text(FileManager.default.displayName(atPath: folder.path))
                            Text(summary(folder)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { editing = folder }
                        Button(role: .destructive) { model.settings.watchedFolders.removeAll { $0.id == folder.id } } label: { Image(systemName: "trash") }
                    }
                    .buttonStyle(.borderless)
                }
                HStack {
                    Button("Add Folder…") { add(.files) }
                    Button("Add Screenshots Folder") { addScreenshots() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { folder in
            FolderEditor(folder: folder) { saved in
                if let i = model.settings.watchedFolders.firstIndex(where: { $0.id == saved.id }) { model.settings.watchedFolders[i] = saved }
            }
        }
    }

    private func summary(_ f: WatchedFolder) -> String {
        var parts = [f.purpose == .screenshots ? "Screenshots" : "Files", "in \(f.showIn.title.lowercased())"]
        if !f.rules.isEmpty { parts.append("\(f.rules.count) rule\(f.rules.count == 1 ? "" : "s")") }
        if f.includeSubfolders { parts.append("with subfolders") }
        return parts.joined(separator: " · ")
    }

    private func add(_ purpose: WatchedFolder.Purpose, url: URL? = nil) {
        guard let url = url ?? AppPicker.chooseFolder(prompt: "Watch") else { return }
        var folder = WatchedFolder(path: url.path, purpose: purpose)
        folder.bookmark = try? url.bookmarkData()
        model.settings.watchedFolders.append(folder)
        editing = folder
    }

    /// The system screenshot location (com.apple.screencapture location), else the Desktop.
    private func addScreenshots() {
        let defaults = UserDefaults(suiteName: "com.apple.screencapture")
        let path = (defaults?.string(forKey: "location") as NSString?)?.expandingTildeInPath
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0].path
        add(.screenshots, url: URL(fileURLWithPath: path))
    }
}

struct FolderEditor: View {
    @State var folder: WatchedFolder
    let onSave: (WatchedFolder) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FileManager.default.displayName(atPath: folder.path)).font(.headline)
            Text((folder.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
            Form {
                Section {
                    Picker("Show in", selection: $folder.showIn) {
                        ForEach(WatchedFolder.ShowIn.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                    }
                    Toggle("One shelf per file", isOn: $folder.newShelfPerFile).disabled(folder.showIn == .existingShelf)
                    Toggle("Include subfolders", isOn: $folder.includeSubfolders)
                    Stepper("Wait \(folder.delaySeconds.formatted(.number.precision(.fractionLength(0...1)))) s before showing",
                            value: $folder.delaySeconds, in: 0...30, step: 0.5)
                    Toggle("Copy to clipboard", isOn: $folder.copyToClipboard)
                    Toggle("Show confirmation", isOn: $folder.showConfirmation)
                }
                Section {
                    ForEach($folder.rules) { $rule in
                        HStack {
                            if folder.rules.first?.id != rule.id {
                                Picker("", selection: $rule.join) { Text("and").tag(FolderRule.Join.and); Text("or").tag(FolderRule.Join.or) }
                                    .labelsHidden().frame(width: 64)
                            }
                            Picker("", selection: $rule.field) {
                                Text("Name").tag(FolderRule.Field.name)
                                Text("Extension").tag(FolderRule.Field.fileExtension)
                                Text("Kind").tag(FolderRule.Field.kind)
                                Text("Size").tag(FolderRule.Field.fileSize)
                            }
                            .labelsHidden().frame(width: 100)
                            Picker("", selection: $rule.op) {
                                ForEach(operators(rule.field), id: \.self) { Text(title($0)).tag($0) }
                            }
                            .labelsHidden().frame(width: 130)
                            if rule.field == .kind {
                                Picker("", selection: $rule.value) {
                                    ForEach(FileKind.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0.rawValue) }
                                }
                                .labelsHidden()
                            } else {
                                TextField("", text: $rule.value)
                                if rule.field == .fileSize {
                                    Picker("", selection: $rule.sizeUnit) {
                                        ForEach(FolderRule.SizeUnit.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
                                    }
                                    .labelsHidden().frame(width: 70)
                                }
                            }
                            Button(role: .destructive) { folder.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        Button("Add Rule") { folder.rules.append(FolderRule(field: .fileExtension, op: .is, value: "")) }
                        Spacer()
                        Toggle("Case sensitive", isOn: $folder.caseSensitive)
                    }
                } header: {
                    Text("Rules")
                } footer: {
                    Text(folder.rules.isEmpty ? "Every new file is shown." : "Only files matching these rules are shown.").font(.caption)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(folder); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
    }

    private func operators(_ field: FolderRule.Field) -> [FolderRule.Operator] {
        switch field {
        case .fileSize: [.greaterThan, .lessThan, .is, .isNot]
        case .kind: [.is, .isNot]
        default: [.is, .isNot, .contains, .doesNotContain, .beginsWith, .endsWith]
        }
    }

    private func title(_ op: FolderRule.Operator) -> String {
        switch op {
        case .is: "is"
        case .isNot: "is not"
        case .contains: "contains"
        case .doesNotContain: "does not contain"
        case .beginsWith: "begins with"
        case .endsWith: "ends with"
        case .greaterThan: "is greater than"
        case .lessThan: "is less than"
        }
    }
}
#endif
