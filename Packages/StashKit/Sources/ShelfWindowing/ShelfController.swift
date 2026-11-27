#if canImport(AppKit)
import AppKit
import DropIntake
import Preferences
import ShelfUI
import StashCore

/// Owns every open shelf (D8) and app-wide shelf behaviour.
@MainActor
public final class ShelfController {
    private(set) var windows: [ShelfWindowController] = []
    public var settings = StashSettings() {
        didSet { windows.forEach { $0.applySettings() } }
    }
    public var dragOutPolicy: DragOutPolicy { settings.dragOutPolicy }
    /// Builds the shelf action menu (Actions module).
    public var menuProvider: ((ShelfWindowController) -> NSMenu)?
    /// Opens the Command Bar for a shelf (⌘K).
    public var commandBarProvider: ((ShelfWindowController) -> Void)?
    /// Shows the Recent Actions menu when ⌥ is held on an active shelf.
    public var recentActionsProvider: ((ShelfWindowController) -> Void)?
    /// Reads the general pasteboard for ⌘V and "Add From Clipboard" (user-initiated paste only).
    public var pasteboardReader: GeneralPasteboardReading?
    /// Called whenever a shelf's contents or settings change (persistence, menus, widgets).
    public var onChange: ((ShelfWindowController) -> Void)?
    public var onClose: ((ShelfWindowController) -> Void)?
    /// Called when a shelf is created (naming, recent list).
    public var onOpen: ((ShelfWindowController) -> Void)?
    /// The most recently shown or used shelf ("Add to Previous Shelf", N8).
    public private(set) weak var lastActiveShelf: ShelfWindowController?

    public init() {}

    public var openShelfCount: Int { windows.count }
    public var openShelves: [ShelfWindowController] { windows }

    public enum Placement {
        /// Shake / modifier trigger: near the pointer but never under it (A2).
        case besideCursor(NSPoint)
        /// Centred on a point (menu bar drop, notch).
        case centred(NSPoint)
        /// The default location from Settings (A6).
        case defaultLocation
        case frame(NSRect)
    }

    /// Shows a shelf.
    @discardableResult
    public func showShelf(_ shelf: Shelf = Shelf(), placement: Placement = .defaultLocation) -> ShelfWindowController {
        let size = ShelfMetrics.collapsedSize
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(cursor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin: NSPoint
        switch placement {
        case .besideCursor(let point):
            origin = ShelfGeometry.origin(for: size, near: point, in: visible, avoidingCursor: true)
        case .centred(let point):
            origin = ShelfGeometry.origin(for: size, near: point, in: visible, avoidingCursor: false)
        case .frame(let frame):
            origin = ShelfGeometry.clamp(NSRect(origin: frame.origin, size: size), to: visible).origin
        case .defaultLocation:
            switch settings.defaultLocation {
            case .nearCursor: origin = ShelfGeometry.origin(for: size, near: cursor, in: visible, avoidingCursor: false)
            case .topLeft: origin = ShelfGeometry.origin(for: size, corner: .topLeft, in: visible)
            case .topRight: origin = ShelfGeometry.origin(for: size, corner: .topRight, in: visible)
            case .bottomLeft: origin = ShelfGeometry.origin(for: size, corner: .bottomLeft, in: visible)
            case .bottomRight: origin = ShelfGeometry.origin(for: size, corner: .bottomRight, in: visible)
            }
        }
        // Stagger shelves that would land exactly on top of another one.
        var adjusted = origin
        while windows.contains(where: { $0.panel.frame.origin == adjusted }) { adjusted.x += 24; adjusted.y -= 24 }
        var shelf = shelf
        if shelf.items.isEmpty, shelf.createdAt.timeIntervalSinceNow > -1 {
            shelf.sort(by: settings.defaultSortOrder)
        }
        let window = ShelfWindowController(shelf: shelf, origin: adjusted, owner: self)
        windows.append(window)
        lastActiveShelf = window
        window.show()
        onOpen?(window)
        return window
    }

    /// Backwards-compatible convenience used by M1/M2 call sites.
    @discardableResult
    public func showShelf(_ shelf: Shelf = Shelf(), near point: NSPoint) -> ShelfWindowController {
        showShelf(shelf, placement: .centred(point))
    }

    public func window(for id: UUID) -> ShelfWindowController? { windows.first { $0.model.shelf.id == id } }

    public func close(_ window: ShelfWindowController) {
        windows.removeAll { $0 === window }
        onClose?(window)
        window.panel.close()
        pruneCache()
    }

    public func closeAll() {
        for window in windows { close(window) }
    }

    /// B6 / Control Center "Dock shelves": docks every visible shelf, or undocks them all if docked.
    public func toggleDockingForAll() {
        let allDocked = !windows.isEmpty && windows.allSatisfy(\.isDocked)
        for window in windows { allDocked ? window.undock() : window.dock() }
    }

    func shelfDidChange(_ window: ShelfWindowController) {
        lastActiveShelf = window
        onChange?(window)
    }

    func paste(into window: ShelfWindowController) {
        guard let items = pasteboardReader?.readItems(reason: .userPaste), !items.isEmpty else {
            window.model.flash("Nothing to paste")
            return
        }
        window.add(items, at: nil)
    }

    /// Adds files from an integration (Services, Shortcuts, CLI…) per "Adding Files Behavior" (N8).
    @discardableResult
    public func addFromIntegration(_ items: [ShelfItem]) -> ShelfWindowController? {
        guard !items.isEmpty else { return nil }
        if settings.addingFilesBehavior == .previousShelf, let shelf = lastActiveShelf, windows.contains(where: { $0 === shelf }) {
            shelf.add(items, at: nil)
            if shelf.isDocked { shelf.undock() }
            return shelf
        }
        let window = showShelf(Shelf(items: items), placement: .defaultLocation)
        return window
    }

    /// Removes cached text/link/image files that no shelf references.
    public var referencedCacheURLs: () -> Set<URL> = { [] }
    func pruneCache() {
        let referenced = Set(windows.flatMap { $0.model.shelf.items.filter(\.isOwnedByStash).map(\.url) })
        StashCache.prune(keeping: referenced.union(referencedCacheURLs()))
    }

    // MARK: Select Shelf (B3)

    private var selectionPanel: SelectionKeyPanel?

    /// Numbers the visible shelves; the next number key focuses that shelf, Esc cancels.
    public func beginShelfSelection() {
        let visible = windows.filter { $0.panel.isVisible }
        guard !visible.isEmpty else { return }
        if visible.count == 1 { focus(visible[0]); return }
        for (i, window) in visible.enumerated() { window.model.selectionNumber = i + 1 }
        let keyPanel = SelectionKeyPanel { [weak self] number in
            guard let self else { return }
            for window in self.windows { window.model.selectionNumber = nil }
            if let number, number >= 1, number <= visible.count { self.focus(visible[number - 1]) }
            self.selectionPanel = nil
        }
        selectionPanel = keyPanel
        NSApp.activate()
        keyPanel.makeKeyAndOrderFront(nil)
    }

    public func focus(_ window: ShelfWindowController) {
        if window.isDocked { window.undock() }
        NSApp.activate()
        window.panel.makeKeyAndOrderFront(nil)
        lastActiveShelf = window
    }
}

/// An invisible key window that captures one number key for "Select Shelf".
@MainActor
final class SelectionKeyPanel: NSPanel {
    private let completion: (Int?) -> Void
    private var finished = false

    init(completion: @escaping (Int?) -> Void) {
        self.completion = completion
        super.init(contentRect: NSRect(x: -100, y: -100, width: 1, height: 1),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .floating
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        finish(Int(event.charactersIgnoringModifiers ?? ""))
    }

    override func resignKey() {
        super.resignKey()
        finish(nil)
    }

    private func finish(_ number: Int?) {
        guard !finished else { return }
        finished = true
        orderOut(nil)
        completion(number)
    }
}
#endif
