#if canImport(AppKit)
import ActionsCore
import AppKit
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// Builds the shelf action menu (G1–G3), laid out like Dropover's: open, share, cloud, clipboard,
/// "All Actions", then shelf commands. Icons stay visible on macOS 27, which hides them by default.
@MainActor
public enum ActionMenu {
    public static func build(for shelf: ShelfWindowController, runner: ActionRunner) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let items = runner.targetItems(of: shelf)
        let available = Set(runner.available(for: items))
        let main = Set(runner.settingsStore.settings.mainMenuActions)
        var allActions: [ActionID] = []

        func entry(_ id: ActionID) -> NSMenuItem {
            let title = id == .copyItems ? (items.isEmpty ? localized("Copy") : "\(localized("Copy")) \(Shelf.defaultTitle(for: items))") : id.localizedTitle
            let item = ClosureMenuItem(title: title) { [weak shelf] in if let shelf { runner.run(id, on: shelf, items: items) } }
            icon(item, id.symbol)
            return item
        }
        func section(_ ids: [ActionID]) {
            let shown = ids.filter { available.contains($0) }
            var added = false
            for id in shown {
                if main.contains(id.rawValue) {
                    if !added, menu.items.last?.isSeparatorItem == false, !menu.items.isEmpty { menu.addItem(.separator()) }
                    added = true
                    switch id {
                    case .openWith: menu.addItem(openWithItem(items, runner: runner))
                    case .shareMore: menu.addItem(shareMoreItem(items))
                    default: menu.addItem(entry(id))
                    }
                } else {
                    allActions.append(id)
                }
            }
        }

        section([.openWith, .showInFinder, .quickLook])
        section([.airDrop, .mail, .messages, .addToPhotos, .shareMore])
        section([.uploadStashS3, .uploadICloud, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive, .uploadImgur])
        section([.addFromClipboard, .copyItems, .copyPath])
        let rest: [ActionID] = ActionID.allCases.filter {
            [.image, .pdf, .text, .general].contains($0.category) && available.contains($0)
        }
        allActions += rest.filter { !allActions.contains($0) }
        let extras = runner.extraActions?(items) ?? []
        for extra in extras where extra.inMainMenu {
            let item = ClosureMenuItem(title: extra.title) { [weak shelf] in if let shelf { extra.run(shelf, items) } }
            icon(item, extra.symbol)
            menu.addItem(item)
        }

        if !allActions.isEmpty || extras.contains(where: { !$0.inMainMenu }) {
            let all = NSMenuItem(title: "All Actions", action: nil, keyEquivalent: "")
            icon(all, "ellipsis.circle")
            let sub = NSMenu()
            sub.autoenablesItems = false
            for category in ActionID.Category.allCases {
                let ids = allActions.filter { $0.category == category }
                guard !ids.isEmpty else { continue }
                if !sub.items.isEmpty { sub.addItem(.separator()) }
                sub.addItem(.sectionHeader(title: category.localizedTitle))
                for id in ids {
                    switch id {
                    case .copyTo, .moveTo: sub.addItem(transferItem(id, items, shelf: shelf, runner: runner))
                    case .openWith: sub.addItem(openWithItem(items, runner: runner))
                    case .shareMore: sub.addItem(shareMoreItem(items))
                    default: sub.addItem(entry(id))
                    }
                }
            }
            let custom = extras.filter { !$0.inMainMenu }
            if !custom.isEmpty {
                sub.addItem(.separator())
                sub.addItem(.sectionHeader(title: "Custom Actions"))
                for extra in custom {
                    let item = ClosureMenuItem(title: extra.title) { [weak shelf] in if let shelf { extra.run(shelf, items) } }
                    icon(item, extra.symbol)
                    sub.addItem(item)
                }
            }
            all.submenu = sub
            menu.addItem(all)
        }

        menu.addItem(.separator())
        let clear = entry(.clearShelf)
        clear.isEnabled = !shelf.model.shelf.items.isEmpty
        menu.addItem(clear)
        menu.addItem(shelf.isDocked ? closure(localized("Undock"), "sidebar.left") { [weak shelf] in shelf?.undock() } : entry(.dockToEdge))
        menu.addItem(customizeItem(shelf, runner: runner))
        menu.addItem(closure(localized("Settings…"), "gearshape") { runner.openSettings?(nil) })
        return menu
    }

    static func icon(_ item: NSMenuItem, _ symbol: String) {
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
    }

    static func closure(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        icon(item, symbol)
        return item
    }

    /// Open With: the default app first, then every app that can open all items (4.9).
    static func openWithItem(_ items: [ShelfItem], runner: ActionRunner) -> NSMenuItem {
        let item = NSMenuItem(title: ActionID.openWith.localizedTitle, action: nil, keyEquivalent: "")
        icon(item, ActionID.openWith.symbol)
        let sub = NSMenu()
        let urls = items.map(\.url)
        let apps = runner.applications(for: urls)
        for (index, app) in apps.enumerated() {
            let name = FileManager.default.displayName(atPath: app.path)
            let entry = ClosureMenuItem(title: index == 0 ? "\(name) (default)" : name) { runner.open(urls, with: app) }
            let appIcon = NSWorkspace.shared.icon(forFile: app.path)
            appIcon.size = NSSize(width: 16, height: 16)
            entry.image = appIcon
            if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
            sub.addItem(entry)
            if index == 0, apps.count > 1 { sub.addItem(.separator()) }
        }
        sub.addItem(.separator())
        sub.addItem(ClosureMenuItem(title: "Other…") {
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
            NSApp.activate()
            if panel.runModal() == .OK, let app = panel.url { runner.open(urls, with: app) }
        })
        item.submenu = sub
        item.isHidden = apps.isEmpty
        return item
    }

    /// Every system sharing service for these items (Share menu "More").
    static func shareMoreItem(_ items: [ShelfItem]) -> NSMenuItem {
        let item = NSMenuItem(title: "More", action: nil, keyEquivalent: "")
        icon(item, "ellipsis")
        let sub = NSMenu()
        let urls = items.map(\.url) as [Any]
        for service in NSSharingService.sharingServices(forItems: urls) {
            let entry = ClosureMenuItem(title: service.menuItemTitle) { service.perform(withItems: urls) }
            entry.image = service.image
            if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    /// Copy to / Move to with recent destinations (4.10).
    static func transferItem(_ id: ActionID, _ items: [ShelfItem], shelf: ShelfWindowController, runner: ActionRunner) -> NSMenuItem {
        let move = id == .moveTo
        let item = NSMenuItem(title: move ? "Move to" : "Copy to", action: nil, keyEquivalent: "")
        icon(item, id.symbol)
        let sub = NSMenu()
        sub.addItem(ClosureMenuItem(title: "Choose Folder…") { [weak shelf] in if let shelf { runner.run(id, on: shelf, items: items) } })
        let recent = runner.settingsStore.settings.recentDestinations.filter { FileManager.default.fileExists(atPath: $0) }
        if !recent.isEmpty {
            sub.addItem(.separator())
            sub.addItem(.sectionHeader(title: "Recent Folders"))
            for path in recent {
                let url = URL(fileURLWithPath: path)
                let entry = ClosureMenuItem(title: FileManager.default.displayName(atPath: path)) { [weak shelf] in
                    if let shelf { runner.transfer(items, to: url, move: move, on: shelf) }
                }
                let folderIcon = NSWorkspace.shared.icon(forFile: path)
                folderIcon.size = NSSize(width: 16, height: 16)
                entry.image = folderIcon
                entry.toolTip = path
                if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
                sub.addItem(entry)
            }
        }
        item.submenu = sub
        return item
    }

    /// Customize › Name, colour, pin, own Space (G15, 4.11).
    static func customizeItem(_ shelf: ShelfWindowController, runner: ActionRunner) -> NSMenuItem {
        let item = NSMenuItem(title: "Customize", action: nil, keyEquivalent: "")
        icon(item, "slider.horizontal.3")
        let sub = NSMenu()
        sub.addItem(closure(localized("Shelf Settings…"), "slider.horizontal.3") { [weak shelf] in if let shelf { runner.run(.shelfSettings, on: shelf) } })
        let colors = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        let colorMenu = NSMenu()
        let none = ClosureMenuItem(title: "None") { [weak shelf] in shelf?.setColor(nil) }
        none.state = shelf.model.shelf.colorIndex == nil ? .on : .off
        colorMenu.addItem(none)
        for (index, name) in ShelfPalette.names.enumerated() {
            let entry = ClosureMenuItem(title: name) { [weak shelf] in shelf?.setColor(index) }
            entry.image = swatch(ShelfPalette.colors[index])
            if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
            entry.state = shelf.model.shelf.colorIndex == index ? .on : .off
            colorMenu.addItem(entry)
        }
        colors.submenu = colorMenu
        sub.addItem(colors)
        let pin = closure(shelf.model.shelf.isPinned ? "Unpin Shelf" : "Pin Shelf", "pin") { [weak shelf] in
            if let shelf { shelf.setPinned(!shelf.model.shelf.isPinned) }
        }
        sub.addItem(pin)
        let space = ClosureMenuItem(title: "Keep Shelf in Own Space") { [weak shelf] in
            if let shelf { shelf.setKeepInOwnSpace(!shelf.model.shelf.keepInOwnSpace) }
        }
        space.state = shelf.model.shelf.keepInOwnSpace ? .on : .off
        sub.addItem(space)
        item.submenu = sub
        return item
    }

    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    /// Hold ⌥ on an active shelf: the five most recently used actions (C10, 5.3).
    public static func recentActionsMenu(for shelf: ShelfWindowController, runner: ActionRunner) -> NSMenu? {
        let items = runner.targetItems(of: shelf)
        let available = Set(runner.available(for: items).map(\.rawValue))
        let ids = runner.settingsStore.settings.recentActions.ids.filter { available.contains($0) }.prefix(5)
        guard !ids.isEmpty else { return nil }
        let menu = NSMenu(title: "Recent Actions")
        menu.addItem(.sectionHeader(title: "Recent Actions"))
        for raw in ids {
            guard let id = ActionID(rawValue: raw) else { continue }
            let item = ClosureMenuItem(title: id.localizedTitle) { [weak shelf] in if let shelf { runner.run(id, on: shelf, items: items) } }
            icon(item, id.symbol)
            menu.addItem(item)
        }
        return menu
    }
}
#endif
