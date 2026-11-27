#if canImport(AppKit)
import AppKit
import ShelfUI
import StashCore
import SwiftUI

/// A floating, non-activating shelf window (checklist D1, D2, D4): it never takes focus from the
/// frontmost app, floats above normal windows, follows the user across Spaces and over
/// full-screen apps, and can be dragged by its background.
@MainActor
public final class ShelfPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    // Key status lets shelf shortcuts work once the user clicks the shelf; main status would
    // steal the menu bar from the frontmost app, so never.
    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { false }
}

/// Owns the open shelves and their windows.
@MainActor
public final class ShelfController {
    private var panels: [UUID: ShelfPanel] = [:]

    public init() {}

    public var openShelfCount: Int { panels.count }

    /// Shows a new empty shelf centred near `point` (screen coordinates, e.g. the cursor),
    /// clamped to the visible frame of the screen containing that point.
    @discardableResult
    public func showNewShelf(near point: NSPoint) -> UUID {
        let model = ShelfViewModel()
        let id = model.shelf.id
        let size = ShelfMetrics.collapsedSize
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }

        let panel = ShelfPanel(contentRect: NSRect(origin: origin, size: size))
        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        // TODO(Q2): take the radius from the system's concentric corner metrics instead.
        glass.cornerRadius = 28
        glass.contentView = NSHostingView(rootView: ShelfContentView(model: model))
        panel.contentView = glass

        model.onClose = { [weak self] in self?.close(id) }
        panels[id] = panel
        panel.orderFrontRegardless()
        return id
    }

    public func close(_ id: UUID) {
        panels.removeValue(forKey: id)?.close()
    }

    public func closeAll() {
        for id in Array(panels.keys) { close(id) }
    }
}
#endif
