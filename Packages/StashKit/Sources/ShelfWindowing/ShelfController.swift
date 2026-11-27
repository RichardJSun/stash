#if canImport(AppKit)
import AppKit
import DropIntake
import ShelfUI
import StashCore

/// Owns every open shelf (D8) and app-wide shelf behaviour.
@MainActor
public final class ShelfController {
    private(set) var windows: [ShelfWindowController] = []
    public var dragOutPolicy = DragOutPolicy()
    /// Builds the shelf action menu; set by the app once the Actions module exists.
    public var menuProvider: ((ShelfWindowController) -> NSMenu)?
    /// Reads the general pasteboard for ⌘V and "Add From Clipboard" (user-initiated paste only).
    public var pasteboardReader: GeneralPasteboardReading?
    /// Called whenever a shelf's contents change (persistence, menus, widgets).
    public var onChange: ((ShelfWindowController) -> Void)?
    public var onClose: ((ShelfWindowController) -> Void)?

    public init() {}

    public var openShelfCount: Int { windows.count }
    public var openShelves: [ShelfWindowController] { windows }

    /// Shows a shelf centred near `point` (screen coordinates), clamped to that screen.
    @discardableResult
    public func showShelf(_ shelf: Shelf = Shelf(), near point: NSPoint) -> ShelfWindowController {
        let size = ShelfMetrics.collapsedSize
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        let window = ShelfWindowController(shelf: shelf, origin: origin, owner: self)
        windows.append(window)
        window.show()
        return window
    }

    public func close(_ window: ShelfWindowController) {
        windows.removeAll { $0 === window }
        onClose?(window)
        window.panel.close()
        pruneCache()
    }

    public func closeAll() {
        for window in windows { close(window) }
    }

    func shelfDidChange(_ window: ShelfWindowController) {
        onChange?(window)
    }

    func paste(into window: ShelfWindowController) {
        guard let items = pasteboardReader?.readItems(reason: .userPaste), !items.isEmpty else {
            window.model.flash("Nothing to paste")
            return
        }
        window.add(items, at: nil)
    }

    /// Removes cached text/link/image files that no open shelf references.
    func pruneCache(extraReferenced: Set<URL> = []) {
        let referenced = Set(windows.flatMap { $0.model.shelf.items.filter(\.isOwnedByStash).map(\.url) })
        StashCache.prune(keeping: referenced.union(extraReferenced))
    }
}
#endif
