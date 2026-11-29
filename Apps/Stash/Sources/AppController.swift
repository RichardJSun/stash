#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import CloudSharing
import DragDetection
import DropIntake
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// Wires settings, triggers, shelves and persistence together. One per app.
@MainActor
final class AppController {
    let settingsStore = SettingsStore()
    let shelves = ShelfController()
    let library = LibraryStore()
    let dragMonitor = GlobalDragMonitor()
    let clipboard = GeneralPasteboard()
    private(set) var menuBar: MenuBarController!
    private(set) lazy var actions = ActionRunner(settingsStore: settingsStore)
    private(set) lazy var instantActions = InstantActionsController(runner: actions)
    private(set) lazy var monitoring = MonitoringController(app: self)
    private(set) lazy var cloud = CloudCoordinator(settingsStore: settingsStore)
    private(set) lazy var settingsWindow = SettingsWindowController(app: self)
    private(set) lazy var onboarding = OnboardingController(app: self)
    let namer = IntelligentNamer()
    private var notchWindows: [NotchDropWindow] = []
    private var settingsObserver: Any?
    private var screenObserver: Any?

    var settings: StashSettings { settingsStore.settings }

    func start() {
        shelves.pasteboardReader = clipboard
        shelves.referencedCacheURLs = { [weak self] in self?.library.referencedCacheURLs ?? [] }
        shelves.onChange = { [weak self] window in
            guard let self else { return }
            library.update { $0.record(window.model.shelf, closed: false) }
            namer.consider(window, enabled: settings.intelligentNaming)
        }
        shelves.onClose = { [weak self] window in
            self?.namer.forget(window.model.shelf.id)
            self?.library.update { $0.record(window.model.shelf, closed: true) }
        }
        menuBar = MenuBarController(app: self)
        menuBar.openSettings = { [unowned self] in settingsWindow.show() }
        menuBar.openQuickStart = { [unowned self] in onboarding.show() }
        menuBar.openWhatsNew = { [unowned self] in onboarding.showWhatsNew() }
        settingsSectionRequest = { [unowned self] name in settingsWindow.show(section: SettingsSection(urlName: name)) }
        shelves.menuProvider = { [unowned self] shelf in ActionMenu.build(for: shelf, runner: actions) }
        shelves.commandBarProvider = { [unowned self] shelf in CommandBar.show(for: shelf, runner: actions) }
        shelves.recentActionsProvider = { [unowned self] shelf in
            guard let menu = ActionMenu.recentActionsMenu(for: shelf, runner: actions), let view = shelf.panel.contentView else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: 20, y: view.bounds.height - 40), in: view)
        }
        actions.openSettings = { [weak self] name in self?.settingsWindow.show(section: SettingsSection(urlName: name)) }
        actions.extraActions = { [unowned self] items in userActions(for: items) }
        instantActions.shelves = { [unowned self] in shelves.openShelves }
        screenshotHandler = { [unowned self] shortcut in
            switch shortcut {
            case .captureScreen: monitoring.capture(.screen)
            case .captureWindow: monitoring.capture(.window)
            case .captureArea: monitoring.capture(.area)
            default: break
            }
        }
        menuBar.extraSections.append { [unowned self] menu in monitoring.menuSection(menu) }
        actions.cloudHandler = { [unowned self] id, shelf, items in cloud.upload(id, shelf: shelf, items: items) }
        actions.isCloudConfigured = { [unowned self] id in cloud.isConfigured(id) }
        menuBar.uploadsItem = { [unowned self] in cloud.recentUploadsMenuItem() }
        library.onChange = { [weak self] in
            guard let self else { return }
            menuBar.libraryDidChange()
            WidgetSnapshot.write(library.library)
        }
        IntentHost.app = self
        services.app = self
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        dragMonitor.onTrigger = { [weak self] point, _ in self?.dragTriggered(at: point) }
        dragMonitor.onDragStateChange = { [weak self] dragging in
            self?.notchWindows.forEach { $0.setDragging(dragging) }
            self?.instantActions.dragStateChanged(dragging)
        }
        dragMonitor.isSuppressed = { [weak self] in
            // No new shelf while the pointer is over an existing one (it can take the drop).
            let point = NSEvent.mouseLocation
            return self?.shelves.openShelves.contains { $0.panel.isVisible && $0.panel.frame.insetBy(dx: -20, dy: -20).contains(point) } ?? false
        }
        dragMonitor.menuBarIconFrame = { [weak self] in self?.menuBar.statusButton?.window?.frame }
        dragMonitor.onMenuBarIconApproach = { [weak self] icon in
            // Top edge right under the icon, so the moved pointer is over the shelf and nothing at the top of
            // the screen is left without a drop target (that is what opens Mission Control).
            let size = ShelfMetrics.collapsedSize
            self?.shelves.showShelf(Shelf(), placement: .frame(NSRect(x: icon.midX - size.width / 2, y: icon.minY - size.height,
                                                                      width: size.width, height: size.height)))
        }
        // A4 on macOS 27: the same guard for the notch, which also sits at the top of the screen.
        dragMonitor.notchFrames = { [weak self] in
            guard let self, settings.dropToNotchEnabled else { return [] }
            return notchFramesOverride ?? NSScreen.screens.compactMap(NotchDropWindow.notchRect(on:))
        }
        dragMonitor.onNotchApproach = { [weak self] notch in
            let size = ShelfMetrics.collapsedSize
            self?.shelves.showShelf(Shelf(), placement: .frame(NSRect(x: notch.midX - size.width / 2, y: notch.minY - size.height,
                                                                      width: size.width, height: size.height)))
        }
        dragMonitor.start()

        settingsObserver = NotificationCenter.default.addObserver(forName: SettingsStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySettings() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Rebuild notch targets after displays change or the Mac wakes (5.2.5 fix).
            MainActor.assumeIsolated { self?.rebuildNotchWindows() }
        }
        applySettings()
    }

    func applySettings() {
        let s = settings
        shelves.settings = s
        var config = GlobalDragMonitor.Configuration()
        config.shakeEnabled = s.shakeEnabled
        config.sensitivity = s.shakeSensitivity
        config.modifierEnabled = s.modifierActivationEnabled
        config.modifier = s.activationModifier.modifiers
        config.ignoredBundleIDs = Set(s.ignoredApplications)
        dragMonitor.configuration = config
        registerHotKeys()
        rebuildNotchWindows()
        monitoring.apply(s)
        menuBar.apply(settings: s)
    }

    // MARK: Global shortcuts (B1–B7)

    /// Global shortcuts currently registered with the system.
    private(set) var registeredShortcuts: Set<GlobalShortcut> = []

    private func registerHotKeys() {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        registeredShortcuts = []
        let captureShortcuts: Set<GlobalShortcut> = [.captureScreen, .captureWindow, .captureArea]
        for (shortcut, binding) in settings.globalShortcuts where binding.enabled {
            if captureShortcuts.contains(shortcut), !settings.screenshots.enabled { continue }
            if center.register(binding.combo, handler: { [weak self] in self?.perform(shortcut) }) { registeredShortcuts.insert(shortcut) }
        }
    }

    func perform(_ shortcut: GlobalShortcut) {
        switch shortcut {
        case .newShelf: newShelf()
        case .newClipboardShelf: newClipboardShelf()
        case .selectShelf: shelves.beginShelfSelection()
        case .reopenLastShelf: reopenLastShelf()
        case .closeAllShelves: shelves.closeAll()
        case .toggleDocking: shelves.toggleDockingForAll()
        case .captureScreen, .captureWindow, .captureArea: screenshotHandler?(shortcut)
        }
    }

    /// Set by the Settings window: jump to a section (stash://settings?section=…).
    var settingsSectionRequest: ((String?) -> Void)?
    let services = ServicesProvider()

    /// Set by the Screenshots module (milestone 7).
    var screenshotHandler: ((GlobalShortcut) -> Void)?

    // MARK: Shelf creation

    @discardableResult
    func newShelf(_ shelf: Shelf = Shelf()) -> ShelfWindowController {
        shelves.showShelf(shelf, placement: .defaultLocation)
    }

    /// B2 / J1: a new shelf with the clipboard's contents. This is an explicit user command, so
    /// macOS may ask once whether Stash may read the clipboard.
    func newClipboardShelf() {
        let items = clipboard.readItems(reason: .userCommand)
        let window = newShelf()
        if items.isEmpty { window.model.flash("The clipboard is empty") } else { window.add(items, at: nil) }
    }

    func reopenLastShelf() {
        let open = Set(shelves.openShelves.map(\.model.shelf.id))
        guard let entry = library.library.lastClosed(excluding: open) else { return }
        reopen(entry.shelf)
    }

    /// Reopens a recent or pinned shelf, or focuses it if it is already open (M1, M3).
    func reopen(_ shelf: Shelf) {
        if let open = shelves.window(for: shelf.id) {
            shelves.focus(open)
            return
        }
        var restored = shelf
        restored.items.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        guard !restored.items.isEmpty || restored.isPinned else {
            library.update { $0.remove(shelf.id) }
            return
        }
        shelves.showShelf(restored, placement: .defaultLocation)
    }

    private func dragTriggered(at point: NSPoint) {
        shelves.showShelf(Shelf(), placement: .besideCursor(point))
    }

    // MARK: Notch (A4)

    var notchWindowCount: Int { notchWindows.count }
    /// Stands in for the screens' notches in the self-test (CI Macs have none).
    var notchFramesOverride: [NSRect]?

    func rebuildNotchWindows() {
        notchWindows.forEach { $0.orderOut(nil) }
        notchWindows = []
        guard settings.dropToNotchEnabled else { return }
        for screen in NSScreen.screens {
            guard let window = NotchDropWindow(screen: screen) else { continue }
            window.highlight = switch settings.notchHighlight {
            case .whileDragging: .always
            case .whenHovering: .hover
            case .never: .never
            }
            window.onDrop = { [weak self] info, screen in self?.dropped(info, below: screen) ?? false }
            notchWindows.append(window)
        }
    }

    private func dropped(_ info: NSDraggingInfo, below screen: NSScreen) -> Bool {
        guard let notch = NotchDropWindow.notchRect(on: screen) else { return false }
        return dropped(info, belowNotch: notch)
    }

    /// A drop on the notch opens a shelf just below it.
    func dropped(_ info: NSDraggingInfo, belowNotch notch: NSRect) -> Bool {
        let point = NSPoint(x: notch.midX, y: notch.minY - ShelfMetrics.collapsedSize.height / 2 - 16)
        let window = shelves.showShelf(Shelf(), placement: .centred(point))
        return window.receiveDrop(info, at: nil)
    }

    /// A5: drop on the menu bar icon.
    func droppedOnMenuBar(_ info: NSDraggingInfo, near point: NSPoint) -> Bool {
        let window = shelves.showShelf(Shelf(), placement: .centred(NSPoint(x: point.x, y: point.y - 140)))
        return window.receiveDrop(info, at: nil)
    }
}
#endif

#if canImport(AppKit)
extension AppController {
    /// Custom actions and scripts as menu / Command Bar entries (G13, G14).
    func userActions(for items: [ShelfItem]) -> [ActionRunner.ExtraAction] {
        let s = settings
        let customs = s.customActions.filter { $0.action.isAvailable(for: items) }.map { custom in
            ActionRunner.ExtraAction(id: custom.id.uuidString, title: custom.name, symbol: custom.action.symbol,
                                     inMainMenu: custom.showInMainMenu) { [unowned self] shelf, items in
                actions.run(custom, on: shelf, items: items)
            }
        }
        let scripts = items.isEmpty ? [] : s.customScripts.map { script in
            ActionRunner.ExtraAction(id: script.id.uuidString, title: script.name, symbol: "terminal",
                                     inMainMenu: script.showInMainMenu) { shelf, items in
                ScriptRunner.run(script, on: shelf, items: items)
            }
        }
        return customs + scripts
    }

    /// Files passed on the command line or dropped on the app icon become a shelf (N6, N8).
    func openURLs(_ urls: [URL]) {
        for command in urls.compactMap(StashURL.init) { handle(command) }
        let files = urls.filter(\.isFileURL).map(DropReaderBridge.fileItem(for:))
        shelves.addFromIntegration(files)
    }
}

/// Small indirection so the app target doesn't depend on DropIntake internals.
@MainActor
enum DropReaderBridge {
    static func fileItem(for url: URL) -> ShelfItem { DropReader.fileItem(for: url) }
}
#endif
