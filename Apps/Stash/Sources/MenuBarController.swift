#if canImport(AppKit)
import AppKit
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// The status item (L1–L4): drop target, and a menu of shelves and app commands.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private unowned let app: AppController
    private var statusItem: NSStatusItem?
    var statusButton: NSStatusBarButton? { statusItem?.button }
    private let menu = NSMenu()
    /// Extra entries contributed by other modules (screenshots, uploads, settings).
    var extraSections: [(NSMenu) -> Void] = []
    var openSettings: (() -> Void)?
    var openQuickStart: (() -> Void)?
    var openWhatsNew: (() -> Void)?
    /// "Recent Uploads" submenu (milestone 8).
    var uploadsItem: (() -> NSMenuItem?)?

    init(app: AppController) {
        self.app = app
        super.init()
        menu.delegate = self
    }

    func apply(settings: StashSettings) {
        if settings.showMenuBarIcon {
            if statusItem == nil { install() }
            statusItem?.button?.image = NSImage(systemSymbolName: settings.menuBarIcon.symbolName, accessibilityDescription: "Stash")
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        if let button = item.button {
            let drop = DropTargetView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onPerform = { [weak self, weak button] info in
                guard let self, let button, let window = button.window else { return false }
                let point = window.convertPoint(toScreen: NSPoint(x: window.frame.width / 2, y: 0))
                return self.app.droppedOnMenuBar(info, near: point)
            }
            button.addSubview(drop)
            button.setAccessibilityLabel("Stash")
        }
        statusItem = item
    }

    func libraryDidChange() {}

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = app.settings
        add(menu, "New Shelf", binding: s.globalShortcuts[.newShelf]) { [weak self] in self?.app.newShelf() }
        add(menu, "New Shelf From Clipboard", binding: s.globalShortcuts[.newClipboardShelf]) { [weak self] in
            self?.app.newClipboardShelf()
        }
        for section in extraSections { section(menu) }

        let lib = app.library.library
        let openIDs = Set(app.shelves.openShelves.map(\.model.shelf.id))
        // Open shelves that are not in the library yet still appear (4.15).
        let openOnly = app.shelves.openShelves.map(\.model.shelf).filter { shelf in !lib.entries.contains { $0.id == shelf.id } && !shelf.items.isEmpty }
        let pinned = lib.pinned.map(\.shelf)
        let recent = openOnly + lib.recent.map(\.shelf)

        if !pinned.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Pinned Shelves"))
            for shelf in pinned.prefix(6) { addShelf(menu, shelf, open: openIDs.contains(shelf.id)) }
        }
        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Recent Shelves"))
            for shelf in recent.prefix(3) { addShelf(menu, shelf, open: openIDs.contains(shelf.id)) }
            let all = NSMenuItem(title: "All Shelves", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for shelf in pinned + recent { addShelf(sub, shelf, open: openIDs.contains(shelf.id)) }
            sub.addItem(.separator())
            sub.addItem(ClosureMenuItem(title: "Clear Recent Shelves") { [weak self] in
                self?.app.library.update { lib in for entry in lib.recent { lib.remove(entry.id) } }
            })
            all.submenu = sub
            menu.addItem(all)
        }

        if let uploads = uploadsItem?() {
            menu.addItem(.separator())
            menu.addItem(uploads)
        }
        menu.addItem(.separator())
        let closeAll = add(menu, "Close All Shelves", binding: s.globalShortcuts[.closeAllShelves]) { [weak self] in
            self?.app.shelves.closeAll()
        }
        closeAll.isEnabled = app.shelves.openShelfCount > 0
        let dock = add(menu, "Toggle Docking for All Shelves", binding: s.globalShortcuts[.toggleDocking]) { [weak self] in
            self?.app.shelves.toggleDockingForAll()
        }
        dock.isEnabled = app.shelves.openShelfCount > 0

        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        menu.addItem(.sectionHeader(title: "Stash \(version)"))
        add(menu, "New in This Version…") { [weak self] in self?.openWhatsNew?() }
        add(menu, "Quick Start Guide…") { [weak self] in self?.openQuickStart?() }
        let settings = add(menu, "Settings…") { [weak self] in self?.openSettings?() }
        settings.keyEquivalent = ","
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Stash", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.autoenablesItems = false
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, binding: ShortcutBinding? = nil, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: localized(title), action: action)
        if let binding, binding.enabled { Self.apply(binding, to: item) }
        menu.addItem(item)
        return item
    }

    /// Shows a shelf with a thumbnail and "Today, 17:12" subtitle; ⌥ turns it into "Delete" (4.12).
    private func addShelf(_ menu: NSMenu, _ shelf: Shelf, open: Bool) {
        let item = ClosureMenuItem(title: shelf.title) { [weak self] in self?.app.reopen(shelf) }
        let date = app.library.library.entries.first { $0.id == shelf.id }?.closedAt ?? shelf.createdAt
        item.subtitle = (open ? "Open · " : "") + date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
        if let first = shelf.items.first {
            let icon = NSWorkspace.shared.icon(forFile: first.url.path)
            icon.size = NSSize(width: 20, height: 20)
            item.image = icon
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        }
        if shelf.isPinned { item.state = .on; item.onStateImage = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned") }
        menu.addItem(item)
        let delete = ClosureMenuItem(title: "Delete “\(shelf.title)”") { [weak self] in
            self?.app.library.update { $0.remove(shelf.id) }
        }
        delete.isAlternate = true
        delete.keyEquivalentModifierMask = .option
        menu.addItem(delete)
    }

    static func apply(_ binding: ShortcutBinding, to item: NSMenuItem) {
        let m = KeyModifiers(rawValue: binding.modifiers)
        var mask: NSEvent.ModifierFlags = []
        if m.contains(.command) { mask.insert(.command) }
        if m.contains(.option) { mask.insert(.option) }
        if m.contains(.control) { mask.insert(.control) }
        if m.contains(.shift) { mask.insert(.shift) }
        let key = binding.keyCode == KeyCode.space ? " " : binding.displayString.last.map { String($0).lowercased() } ?? ""
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = mask
    }
}
#endif
