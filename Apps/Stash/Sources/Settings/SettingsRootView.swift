#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import CloudSharing
import CloudUpload
import DragDetection
import FolderWatch
import Preferences
import ServiceManagement
import ShelfUI
import ShelfWindowing
import StashCore
import SwiftUI

struct SettingsRootView: View {
    @Bindable var model: SettingsModel
    let app: AppController

    var body: some View {
        NavigationSplitView {
            List(selection: $model.section) {
                Section("Settings") {
                    ForEach([SettingsSection.activation, .interaction, .general]) { row($0) }
                }
                Section {
                    ForEach([SettingsSection.cloud, .screenshots, .customActions, .instantActions, .folders]) { row($0) }
                }
                Section { row(.about) }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 210)
        } detail: {
            Group {
                switch model.section {
                case .activation: ActivationSettings(model: model)
                case .interaction: InteractionSettings(model: model)
                case .general: GeneralSettings(model: model)
                case .cloud: CloudSettingsView(model: model, cloud: app.cloud)
                case .screenshots: ScreenshotSettingsView(model: model)
                case .customActions: CustomActionsSettings(model: model)
                case .instantActions: InstantActionsSettings(model: model)
                case .folders: FolderSettings(model: model)
                case .about: AboutView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 700, minHeight: 500)
    }

    private func row(_ s: SettingsSection) -> some View {
        Label {
            Text(LocalizedStringKey(s.title))
        } icon: {
            Image(systemName: s.symbol)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(s.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .tag(s)
    }
}

// MARK: - Shelf Activation (A1–A7, B)

struct ActivationSettings: View {
    @Bindable var model: SettingsModel
    @State private var showShortcuts = false
    @State private var showIgnored = false
    private var hasNotch: Bool { NSScreen.screens.contains { NotchDropWindow.notchRect(on: $0) != nil } }

    var body: some View {
        Form {
            SectionHeader(section: .activation, subtitle: "Choose how to open shelves: shake while dragging, a modifier key, the notch, or keyboard shortcuts.")
            Section {
                Toggle("Activate with shake gesture", isOn: $model.settings.shakeEnabled)
                Picker("Sensitivity", selection: $model.settings.shakeSensitivity) {
                    Text("Default Sensitivity").tag(ShakeDetector.Sensitivity.default)
                    Text("High Sensitivity").tag(ShakeDetector.Sensitivity.high)
                    Text("Highest Sensitivity").tag(ShakeDetector.Sensitivity.highest)
                }
                .disabled(!model.settings.shakeEnabled)
            } footer: { Text("Shake the pointer while dragging files to open a shelf.").font(.caption) }
            Section {
                Toggle("Activate with modifier key", isOn: $model.settings.modifierActivationEnabled)
                Picker("Modifier", selection: $model.settings.activationModifier) {
                    ForEach(ActivationModifier.allCases, id: \.self) { Text("Using \($0.title)").tag($0) }
                }
                .disabled(!model.settings.modifierActivationEnabled)
            } footer: { Text("Hold a modifier key while dragging.").font(.caption) }
            if hasNotch {
                Section {
                    Toggle("Drop to notch", isOn: $model.settings.dropToNotchEnabled)
                    Picker("Highlight", selection: $model.settings.notchHighlight) {
                        ForEach(NotchHighlight.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                    }
                    .disabled(!model.settings.dropToNotchEnabled)
                }
            }
            Section {
                Picker("Default shelf location", selection: $model.settings.defaultLocation) {
                    ForEach(ShelfLocation.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                LabeledContent("Keyboard shortcuts") { Button("Edit…") { showShortcuts = true } }
                LabeledContent("Ignored applications") { Button("Edit…") { showIgnored = true } }
            } footer: { Text("The default location is used for shelves not created by shaking the pointer.").font(.caption) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showShortcuts) { ShortcutsSheet(model: model) }
        .sheet(isPresented: $showIgnored) { IgnoredAppsSheet(model: model) }
    }
}

struct ShortcutsSheet: View {
    @Bindable var model: SettingsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard shortcuts").font(.headline)
            Text("Click a shortcut and press a new combination (Esc to cancel). Uncheck to disable.")
                .font(.callout).foregroundStyle(.secondary)
            Form {
                Section("Global Shortcuts") {
                    ForEach(GlobalShortcut.allCases.filter { ![.captureScreen, .captureWindow, .captureArea].contains($0) }, id: \.self) { s in
                        row(s.title, model.binding(s))
                    }
                }
                Section("Shelf Shortcuts (when a shelf is active)") {
                    ForEach(ShelfShortcut.allCases, id: \.self) { s in
                        row(s.title, model.binding(s))
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Restore Defaults") {
                    model.settings.globalShortcuts = GlobalShortcut.defaults
                    model.settings.shelfShortcuts = ShelfShortcut.defaults
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 600)
    }

    private func row(_ title: String, _ binding: Binding<ShortcutBinding>) -> some View {
        HStack {
            Toggle(title, isOn: binding.enabled)
            Spacer()
            ShortcutRecorder(binding: binding).disabled(!binding.wrappedValue.enabled)
        }
    }
}

struct IgnoredAppsSheet: View {
    @Bindable var model: SettingsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ignored applications").font(.headline)
            Text("Shake and modifier-key activation are turned off while dragging from these apps.")
                .font(.callout).foregroundStyle(.secondary)
            List {
                ForEach(model.settings.ignoredApplications, id: \.self) { id in
                    HStack {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                            Text(FileManager.default.displayName(atPath: url.path))
                        } else {
                            Text(id)
                        }
                        Spacer()
                        Button(role: .destructive) { model.settings.ignoredApplications.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 200)
            HStack {
                Menu("Add Running App") {
                    ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier!) { add(app.bundleIdentifier!) }
                    }
                }
                .fixedSize()
                Button("Add Other…") { if let url = AppPicker.choose(), let id = Bundle(url: url)?.bundleIdentifier { add(id) } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 400)
    }

    private func add(_ id: String) {
        if !model.settings.ignoredApplications.contains(id) { model.settings.ignoredApplications.append(id) }
    }
}

// MARK: - Shelf Interaction

struct InteractionSettings: View {
    @Bindable var model: SettingsModel
    @State private var showMenuEditor = false
    @State private var showScripts = false

    var body: some View {
        Form {
            SectionHeader(section: .interaction, subtitle: "How shelves look and behave while you work with them.")
            Section {
                LabeledContent("Customize Action Menu") { Button("Edit…") { showMenuEditor = true } }
                LabeledContent("Custom scripts") { Button("Edit…") { showScripts = true } }
                Picker("Show output of actions in", selection: $model.settings.outputDestination) {
                    ForEach(OutputDestination.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                Picker("Default sort order", selection: $model.settings.defaultSortOrder) {
                    ForEach(ShelfSortOrder.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                Picker("Adding files behavior", selection: $model.settings.addingFilesBehavior) {
                    ForEach(AddingFilesBehavior.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
            }
            Section("Dragging Out") {
                Toggle("Always copy items when dragging out", isOn: $model.settings.alwaysCopyWhenDraggingOut)
                Toggle("Keep shelves open after dragging items out", isOn: $model.settings.keepShelvesOpenAfterDraggingOut)
            }
            Section("Shelves") {
                Toggle("Automatically close detail view", isOn: $model.settings.autoCloseDetailView)
                Toggle("Make new shelves active (take focus)", isOn: $model.settings.takeFocusWhenShown)
                Toggle("Snap shelves into place after moving (hold ⌘ to skip)", isOn: $model.settings.snapIntoPlace)
                Toggle("Retract shelf to the nearest corner after the first drop", isOn: $model.settings.retractOnFirstDrop)
                Toggle("Keep shelves in their own Space", isOn: $model.settings.keepInOwnSpace)
                Toggle("Distinguish shelves by color", isOn: $model.settings.distinguishByColor)
                Toggle("Double-click to Quick Look", isOn: $model.settings.doubleClickQuickLook)
            }
            Section {
                Toggle("Intelligent Shelf Naming", isOn: $model.settings.intelligentNaming)
            } footer: {
                Text("On supported Macs, an on-device model names shelves from file names, types and locations. File contents are never read, and names you set are never replaced.")
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showMenuEditor) { ActionMenuEditor(model: model) }
        .sheet(isPresented: $showScripts) { ScriptsSheet(model: model) }
    }
}

struct ActionMenuEditor: View {
    @Bindable var model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    private let actions = ActionID.allCases.filter { ![.clearShelf, .dockToEdge, .shelfSettings, .pinShelf].contains($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Customize Action Menu").font(.headline)
            Text("Choose which actions appear directly in the shelf menu; the rest are under All Actions.")
                .font(.callout).foregroundStyle(.secondary)
            List {
                ForEach(ActionID.Category.allCases.filter { $0 != .shelf }, id: \.self) { category in
                    Section(LocalizedStringKey(category.title)) {
                        ForEach(actions.filter { $0.category == category }, id: \.self) { id in
                            Picker(selection: placement(id)) {
                                Text("Show in Main Menu").tag(true)
                                Text("Show in All Actions").tag(false)
                            } label: { Label(LocalizedStringKey(id.title), systemImage: id.symbol) }
                        }
                    }
                }
                Section("Custom Actions") {
                    ForEach($model.settings.customActions) { $custom in
                        Toggle(custom.name, isOn: $custom.showInMainMenu)
                    }
                    ForEach($model.settings.customScripts) { $script in
                        Toggle(script.name, isOn: $script.showInMainMenu)
                    }
                }
            }
            HStack {
                Button("Restore Defaults") { model.settings.mainMenuActions = StashSettings.defaultMainMenuActions }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
    }

    private func placement(_ id: ActionID) -> Binding<Bool> {
        Binding(get: { model.settings.mainMenuActions.contains(id.rawValue) }, set: { main in
            model.settings.mainMenuActions.removeAll { $0 == id.rawValue }
            if main { model.settings.mainMenuActions.append(id.rawValue) }
        })
    }
}

// MARK: - General (P2, P4, L1, L4)

struct GeneralSettings: View {
    @Bindable var model: SettingsModel
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var confirmHideIcon = false

    var body: some View {
        Form {
            SectionHeader(section: .general, subtitle: "Startup, menu bar and network.")
            Section {
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { on in
                    model.setLaunchAtLogin(on)
                    loginStatus = SMAppService.mainApp.status
                }))
                if loginStatus == .requiresApproval {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text("Approve Stash in System Settings → General → Login Items.")
                        Spacer()
                        Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    .font(.callout)
                }
            }
            Section("Menu Bar") {
                Toggle("Show menu bar icon", isOn: Binding(get: { model.settings.showMenuBarIcon }, set: { show in
                    if show { model.settings.showMenuBarIcon = true } else { confirmHideIcon = true }
                }))
                Picker("Icon", selection: $model.settings.menuBarIcon) {
                    ForEach(MenuBarIcon.allCases, id: \.self) { icon in Label(icon.rawValue.capitalized, systemImage: icon.symbolName).tag(icon) }
                }
                .disabled(!model.settings.showMenuBarIcon)
            }
            Section {
                LabeledContent("Alfred") {
                    Button("Install Workflow…") { Integrations.installAlfred() }.disabled(Integrations.alfredWorkflow == nil)
                }
                LabeledContent("Raycast") {
                    Button("Show Script Commands") { Integrations.revealRaycast() }.disabled(Integrations.raycastScripts == nil)
                }
            } header: {
                Text("Launchers")
            } footer: {
                Text("In Raycast, add the folder that opens as a Script Commands directory. Shortcuts actions and Control Center controls are available without setup.").font(.caption)
            }
            Section {
                Toggle("Allow network features (cloud uploads)", isOn: $model.settings.onlineFeaturesEnabled)
            } footer: { Text("Stash has no analytics or crash reporting. Turning this off disables every cloud upload.").font(.caption) }
        }
        .formStyle(.grouped)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .alert("Hide the menu bar icon?", isPresented: $confirmHideIcon) {
            Button("Hide Icon", role: .destructive) { model.settings.showMenuBarIcon = false }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Without it you can't drop onto the menu bar, and shelves are harder to reach in full-screen apps. Open Stash again from Finder to show Settings.")
        }
    }
}

/// Installs the Alfred workflow and Raycast script commands shipped in the app bundle (N7).
@MainActor
enum Integrations {
    static var alfredWorkflow: URL? { Bundle.main.url(forResource: "Stash", withExtension: "alfredworkflow") }
    static var raycastScripts: URL? { Bundle.main.url(forResource: "Raycast", withExtension: nil) }

    /// Alfred imports a workflow when the file is opened.
    static func installAlfred() {
        guard let alfredWorkflow else { return }
        NSWorkspace.shared.open(alfredWorkflow)
    }

    /// Copies the scripts somewhere stable (the app may move) and shows them in Finder.
    static func revealRaycast() {
        guard let raycastScripts else { return }
        let fm = FileManager.default
        let target = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Stash/Raycast")
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: target)
        try? fm.copyItem(at: raycastScripts, to: target)
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Stash").font(.largeTitle.bold())
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .foregroundStyle(.secondary)
            Text("A free, source-available drag-and-drop shelf for macOS.").multilineTextAlignment(.center)
            Link("Source code on GitHub", destination: URL(string: "https://github.com/RichardJSun/stash")!)
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}
#endif
