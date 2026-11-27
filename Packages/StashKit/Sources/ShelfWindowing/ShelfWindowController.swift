#if canImport(AppKit)
import AppKit
import DropIntake
import Quartz
import ShelfUI
import StashCore
import SwiftUI

/// Owns one shelf window: layout transitions, drops, drags out and per-item commands.
@MainActor
public final class ShelfWindowController: NSObject, ShelfActions, NSWindowDelegate {
    public let model: ShelfViewModel
    public let panel: ShelfPanel
    let host: ShelfHostView
    private let glass: NSGlassEffectView
    private let reader = DropReader()
    private var collapsedFrame: NSRect?
    private var watchTimer: Timer?
    weak var owner: ShelfController?
    var dragOutPolicy: DragOutPolicy { owner?.dragOutPolicy ?? DragOutPolicy() }

    init(shelf: Shelf, origin: NSPoint, owner: ShelfController) {
        self.owner = owner
        model = ShelfViewModel(shelf: shelf)
        let frame = NSRect(origin: origin, size: ShelfMetrics.collapsedSize)
        panel = ShelfPanel(contentRect: frame)
        host = ShelfHostView(frame: NSRect(origin: .zero, size: frame.size))
        glass = NSGlassEffectView(frame: host.bounds)
        super.init()

        // TODO(Q2): take the radius from the system's concentric corner metrics instead.
        glass.cornerRadius = 28
        glass.autoresizingMask = [.width, .height]
        let hosting = NSHostingView(rootView: ShelfContentView(model: model))
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        glass.contentView = hosting
        host.addSubview(glass, positioned: .below, relativeTo: host.stackDragView)
        host.controller = self
        host.stackDragView.controller = self
        host.layoutStackOverlay(collapsed: true)
        panel.contentView = host
        panel.delegate = self
        panel.onKeyDown = { [weak self] event in self?.handleKey(event) ?? false }
        model.actions = self
        startWatchingFiles()
    }

    func show() {
        panel.orderFrontRegardless()
    }

    // MARK: ShelfActions

    public func closeShelf() {
        owner?.close(self)
    }

    public func clearShelf() {
        model.shelf.items.removeAll()
        model.selection = []
        if model.mode == .detail { showDetail(false) }
    }

    public func showDetail(_ show: Bool) {
        let target: NSRect
        if show {
            collapsedFrame = panel.frame
            let size = ShelfMetrics.detailSize
            var frame = NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height)
            if let visible = panel.screen?.visibleFrame {
                frame.origin.x = min(max(frame.minX, visible.minX + 8), visible.maxX - size.width - 8)
                frame.origin.y = min(max(frame.minY, visible.minY + 8), visible.maxY - size.height - 8)
            }
            target = frame
            model.mode = .detail
        } else {
            target = collapsedFrame ?? NSRect(origin: panel.frame.origin, size: ShelfMetrics.collapsedSize)
            model.mode = .collapsed
            model.browseStack = []
            model.selection = []
        }
        host.layoutStackOverlay(collapsed: !show)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(target, display: true, animate: !reduceMotion)
        if show { panel.makeKey() }
    }

    public func quickLook(_ ids: [UUID]) {
        let urls = ids.compactMap { model.item($0)?.url }
        guard !urls.isEmpty, let preview = QLPreviewPanel.shared() else { return }
        panel.quickLookSource = QuickLookSource(urls: urls)
        panel.makeKey()
        if preview.isVisible { preview.reloadData() } else { preview.makeKeyAndOrderFront(nil) }
    }

    public func reveal(_ ids: [UUID]) {
        NSWorkspace.shared.activateFileViewerSelecting(ids.compactMap { model.item($0)?.url })
    }

    public func open(_ ids: [UUID]) {
        for url in ids.compactMap({ model.item($0)?.url }) { NSWorkspace.shared.open(url) }
    }

    public func rename(_ id: UUID) {
        guard let item = model.shelf.items.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename “\(item.name)”"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: item.name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.performRename(id, to: field.stringValue) }
        }
        // Select the name without the extension, like Finder.
        let stem = (item.name as NSString).deletingPathExtension
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: (stem as NSString).length)
    }

    public func performRename(_ id: UUID, to newName: String) {
        guard let item = model.shelf.items.first(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name, !trimmed.contains("/") else { return }
        let destination = item.url.deletingLastPathComponent().appending(path: trimmed)
        do {
            try FileManager.default.moveItem(at: item.url, to: destination)
            model.thumbnails.forget(item.url)
            model.shelf.updateURL(of: id, to: destination, bookmark: try? destination.bookmarkData())
        } catch {
            model.flash(error.localizedDescription)
        }
    }

    public func remove(_ ids: Set<UUID>) {
        model.shelf.remove(ids)
        model.selection.subtract(ids)
        if model.shelf.items.isEmpty, model.mode == .detail { showDetail(false) }
    }

    public func moveToTrash(_ ids: Set<UUID>) {
        let items = model.shelf.items.filter { ids.contains($0.id) }
        NSWorkspace.shared.recycle(items.map(\.url)) { [weak self] _, error in
            MainActor.assumeIsolated {
                if let error { self?.model.flash(error.localizedDescription) } else { self?.remove(ids) }
            }
        }
    }

    public func copyToPasteboard(_ ids: [UUID]) {
        let items = ids.compactMap { model.item($0) }
        guard !items.isEmpty else { return }
        ShelfPasteboard.write(items)
        model.flash(items.count == 1 ? "Copied “\(items[0].name)”" : "Copied \(items.count) items")
    }

    public func showActionMenu(from view: NSView) {
        let menu = owner?.menuProvider?(self) ?? ShelfMenuBuilder.basicMenu(for: self)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    func showActionMenu(at event: NSEvent, in view: NSView) {
        let menu = owner?.menuProvider?(self) ?? ShelfMenuBuilder.basicMenu(for: self)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    public func receiveDrop(_ info: NSDraggingInfo, at index: Int?) -> Bool {
        // Items dragged from another shelf arrive as file URLs and are added by reference (D8).
        PromiseReceptionGuard.perform { receive(info.draggingPasteboard, at: index) }
    }

    /// Adds whatever `pasteboard` holds. Promised files are only received inside a drag callback.
    @discardableResult
    public func receive(_ pasteboard: NSPasteboard, at index: Int?) -> Bool {
        let result = reader.read(pasteboard) { [weak self] item in
            guard let self else { return }
            self.model.pendingItems = max(0, self.model.pendingItems - 1)
            if let item { self.add([item], at: nil) } else { self.model.flash("A promised file couldn't be received") }
        }
        model.pendingItems += result.pendingPromises
        add(result.items, at: index)
        return !result.items.isEmpty || result.pendingPromises > 0
    }

    public func add(_ items: [ShelfItem], at index: Int?) {
        guard !items.isEmpty else { return }
        let added = model.shelf.add(items)
        if let index, !added.isEmpty {
            model.shelf.move(Set(added.map(\.id)), to: index)
        }
        owner?.shelfDidChange(self)
    }

    public func dragOutEnded(_ ids: [UUID], operation: NSDragOperation) {
        let performed: DragOutPolicy.Operation? =
            operation.contains(.move) ? .move : (operation.isEmpty ? nil : .copy)
        let shiftHeld = NSEvent.modifierFlags.contains(.shift)
        let draggedAll = Set(ids) == Set(model.shelf.items.map(\.id))
        let outcome = dragOutPolicy.outcome(performed: performed, shiftHeld: shiftHeld, draggedAll: draggedAll)
        if outcome.removeDraggedItems { remove(Set(ids)) }
        if outcome.closeShelf { closeShelf() }
        // When a move kept the items (Keep Open), their files now live elsewhere: re-resolve them.
        if performed == .move, !outcome.removeDraggedItems { refreshMovedFiles() }
    }

    // MARK: Keyboard (C1, C2, C6, C7, C9)

    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "w" { closeShelf(); return true }
        if flags == .command, event.charactersIgnoringModifiers == "c" {
            copyToPasteboard(model.shelf.items.map(\.id)); return true
        }
        if flags == .command, event.charactersIgnoringModifiers == "v" {
            owner?.paste(into: self); return true
        }
        guard model.mode == .collapsed else { return false }
        switch event.keyCode {
        case 49: quickLook(model.shelf.items.map(\.id)); return true      // space
        case 51, 117: clearShelf(); return true                             // delete
        case 48: if !model.shelf.items.isEmpty { showDetail(true) }; return true  // tab
        case 36: showActionMenu(from: host.stackDragView); return true      // return
        default: return false
        }
    }

    // MARK: External changes (E3)

    private func startWatchingFiles() {
        watchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMovedFiles() }
        }
    }

    /// Follows files renamed or moved elsewhere (via their bookmark) and drops deleted ones.
    public func refreshMovedFiles() {
        let fm = FileManager.default
        var removed = 0
        for item in model.shelf.items where !fm.fileExists(atPath: item.url.path) {
            var stale = false
            if let bookmark = item.bookmark,
               let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale),
               fm.fileExists(atPath: url.path),
               !(url.path.contains("/.Trash/")) {
                model.shelf.updateURL(of: item.id, to: url, bookmark: stale ? try? url.bookmarkData() : nil)
            } else {
                model.shelf.remove([item.id])
                removed += 1
            }
        }
        if removed > 0 {
            model.flash(removed == 1 ? "1 item was moved or deleted" : "\(removed) items were moved or deleted")
            if model.shelf.items.isEmpty, model.mode == .detail { showDetail(false) }
        }
    }

    // MARK: NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        watchTimer?.invalidate()
        watchTimer = nil
    }
}

/// The minimal shelf action menu until milestone 4 builds the full one (G1).
@MainActor
enum ShelfMenuBuilder {
    static func basicMenu(for shelf: ShelfWindowController) -> NSMenu {
        let menu = NSMenu()
        let ids = shelf.model.shelf.items.map(\.id)
        func add(_ title: String, _ symbol: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, action: action)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        let has = !ids.isEmpty
        add("Show in Finder", "folder", enabled: has) { shelf.reveal(ids) }
        add("Quick Look", "eye", enabled: has) { shelf.quickLook(ids) }
        menu.addItem(.separator())
        add(has ? "Copy \(shelf.model.shelf.title)" : "Copy", "doc.on.doc", enabled: has) { shelf.copyToPasteboard(ids) }
        add("Add From Clipboard", "doc.on.clipboard") { shelf.owner?.paste(into: shelf) }
        menu.addItem(.separator())
        add("Clear Shelf", "delete.left", enabled: has) { shelf.clearShelf() }
        add("Close Shelf", "xmark") { shelf.closeShelf() }
        return menu
    }
}
#endif
