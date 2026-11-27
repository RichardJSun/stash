#if canImport(AppKit)
import AppKit
import Preferences
import ServiceManagement
import ShelfUI
import StashCore
import SwiftUI

/// Observable mirror of the settings store for the Settings window; every change writes through.
@MainActor
@Observable
final class SettingsModel {
    let store: SettingsStore
    var settings: StashSettings {
        didSet { if settings != oldValue { store.settings = settings } }
    }
    var section: SettingsSection = .activation
    /// L4: the "Hide the menu bar icon?" confirmation is showing.
    var confirmHideMenuBarIcon = false
    @ObservationIgnored private var observer: Any?

    init(store: SettingsStore) {
        self.store = store
        settings = store.settings
        observer = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings != store.settings else { return }
                self.settings = store.settings
            }
        }
    }

    // MARK: Shortcut bindings

    func binding(_ shortcut: GlobalShortcut) -> Binding<ShortcutBinding> {
        Binding(get: { self.settings.globalShortcuts[shortcut] ?? GlobalShortcut.defaults[shortcut]! },
                set: { self.settings.globalShortcuts[shortcut] = $0 })
    }

    func binding(_ shortcut: ShelfShortcut) -> Binding<ShortcutBinding> {
        Binding(get: { self.settings.shelfShortcuts[shortcut] ?? ShelfShortcut.defaults[shortcut]! },
                set: { self.settings.shelfShortcuts[shortcut] = $0 })
    }

    // MARK: Launch at login (P2)

    var launchAtLoginStatus: SMAppService.Status { SMAppService.mainApp.status }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Stash: launch at login: \(error)")
        }
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case activation, interaction, general, cloud, screenshots, customActions, instantActions, folders, about
    var id: String { rawValue }

    var title: String { localized(englishTitle) }

    var englishTitle: String {
        switch self {
        case .activation: "Shelf Activation"
        case .interaction: "Shelf Interaction"
        case .general: "General"
        case .cloud: "Cloud Sharing"
        case .screenshots: "Screenshots"
        case .customActions: "Custom Actions"
        case .instantActions: "Instant Actions"
        case .folders: "Folder Monitoring"
        case .about: "About Stash"
        }
    }

    var symbol: String {
        switch self {
        case .activation: "cursorarrow.motionlines"
        case .interaction: "slider.horizontal.3"
        case .general: "gearshape"
        case .cloud: "icloud"
        case .screenshots: "camera.viewfinder"
        case .customActions: "wand.and.stars"
        case .instantActions: "bolt"
        case .folders: "folder.badge.gearshape"
        case .about: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .activation: .blue
        case .interaction: .purple
        case .general: .gray
        case .cloud: .cyan
        case .screenshots: .indigo
        case .customActions: .orange
        case .instantActions: .yellow
        case .folders: .teal
        case .about: .secondary
        }
    }

    /// stash://settings?section=… names.
    init?(urlName: String?) {
        guard let urlName else { return nil }
        let key = urlName.lowercased().replacingOccurrences(of: "-", with: "")
        guard let match = SettingsSection.allCases.first(where: {
            $0.rawValue.lowercased() == key || $0.englishTitle.lowercased().replacingOccurrences(of: " ", with: "") == key
        }) else { return nil }
        self = match
    }
}

/// Opens and owns the Settings window.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    let model: SettingsModel
    unowned let app: AppController

    init(app: AppController) {
        self.app = app
        model = SettingsModel(store: app.settingsStore)
    }

    func show(section: SettingsSection? = nil) {
        if let section { model.section = section }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Stash Settings"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsRootView(model: model, app: app))
            w.setContentSize(NSSize(width: 760, height: 560))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    var isVisible: Bool { window?.isVisible == true }
    /// A sheet or alert is attached to the window.
    var hasSheet: Bool { window?.attachedSheet != nil }
    func close() { window?.close() }
}
#endif
