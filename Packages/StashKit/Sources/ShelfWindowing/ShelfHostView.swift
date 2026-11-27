#if canImport(AppKit)
import AppKit
import DropIntake
import ShelfUI
import StashCore

/// The shelf window's content: glass, the SwiftUI shelf, and the AppKit drag destination.
/// A transparent overlay over the stack starts drags out of the collapsed shelf (F1).
@MainActor
final class ShelfHostView: NSView {
    weak var controller: ShelfWindowController?
    let stackDragView = StackDragView()
    /// When docked, the whole tab is a click-to-undock / drag-to-move target.
    var isDockedTab = false { didSet { layoutStackOverlay(collapsed: !isDockedTab && controller?.model.mode == .collapsed) } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(DropReader.acceptedTypes)
        addSubview(stackDragView)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    // D4: show the grabber while the pointer is over the shelf.
    override func mouseEntered(with event: NSEvent) { controller?.model.isHovered = true }
    override func mouseExited(with event: NSEvent) { controller?.model.isHovered = false }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func layoutStackOverlay(collapsed: Bool) {
        if isDockedTab {
            stackDragView.isHidden = false
            stackDragView.frame = bounds
            stackDragView.autoresizingMask = [.width, .height]
        } else {
            stackDragView.isHidden = !collapsed
            stackDragView.autoresizingMask = []
            stackDragView.frame = ShelfMetrics.stackDragRect
        }
    }

    // MARK: NSDraggingDestination (drops onto the collapsed shelf)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource as? StackDragView !== stackDragView else { return [] }
        controller?.model.isDropTargeted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource as? StackDragView === stackDragView ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        controller?.model.isDropTargeted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        controller?.model.isDropTargeted = false
        return PromiseReceptionGuard.perform { controller?.receiveDrop(sender, at: nil) ?? false }
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        controller?.model.isDropTargeted = false
    }
}

/// Starts a drag of every item on the shelf from the collapsed stack; double-click opens Quick Look.
@MainActor
final class StackDragView: NSView, NSDraggingSource {
    weak var controller: ShelfWindowController?
    private var mouseDownEvent: NSEvent?
    private var draggedIDs: [UUID] = []

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if let controller, controller.isDocked, let window {
            // Docked tab: a click undocks, a drag moves the tab (and may undock it, D7).
            let before = window.frame
            window.performDrag(with: event)
            if window.frame.origin == before.origin { controller.undock() }
            return
        }
        mouseDownEvent = event
        if event.clickCount == 2, let controller, !controller.model.shelf.items.isEmpty {
            controller.quickLook(controller.model.shelf.items.map(\.id))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.showActionMenu(at: event, in: self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent, let controller, !controller.model.shelf.items.isEmpty else {
            // Empty shelf: let the user move the window from here too.
            window?.performDrag(with: event)
            return
        }
        let distance = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
        guard distance > 3 else { return }
        mouseDownEvent = nil
        let items = controller.model.shelf.items
        draggedIDs = items.map(\.id)
        let origin = convert(start.locationInWindow, from: nil)
        let draggingItems = items.enumerated().map { index, item -> NSDraggingItem in
            let dragItem = NSDraggingItem(pasteboardWriter: ShelfPasteboard.writer(for: item))
            let image = controller.model.thumbnails.image(for: item.url)
            let offset = CGFloat(min(index, 4)) * 4
            dragItem.setDraggingFrame(NSRect(x: origin.x - 32 + offset, y: origin.y - 32 - offset, width: 64, height: 64), contents: image)
            return dragItem
        }
        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        guard context == .outsideApplication else { return .copy }  // other shelves copy (D8)
        return controller?.dragOutPolicy.alwaysCopy == true ? .copy : [.copy, .move, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        controller?.model.isDraggingOut = true
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        controller?.model.showKeepOpenIndicator = currentModifierFlags().contains(.shift)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        controller?.model.isDraggingOut = false
        controller?.dragOutEnded(draggedIDs, operation: operation)  // reads the Keep Open state first
        controller?.model.showKeepOpenIndicator = false
        draggedIDs = []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { false }
}
#endif
