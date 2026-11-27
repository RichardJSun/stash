#if canImport(AppKit)
import AppKit
import DropIntake
import Preferences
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
    private var hosting: NSView? { glass.contentView }
    private let reader = DropReader()
    private lazy var collection = ShelfCollectionView.make(model: model)
    /// Where the draggable stack is on screen (collapsed shelf).
    public var stackScreenRect: NSRect { panel.convertToScreen(host.stackDragView.convert(host.stackDragView.bounds, to: nil)) }
    /// The detail view's item grid (selection, Reveal tile, cells).
    public var detailCollection: ShelfCollectionController { collection }
    /// Free space below which adding files shows "Your disk is almost full" (D17).
    public static var lowDiskThreshold: Int64 = 1_000_000_000
    private var collapsedFrame: NSRect?
    private var watchTimer: Timer?
    public internal(set) weak var owner: ShelfController?
    var settings: StashSettings { owner?.settings ?? StashSettings() }
    var dragOutPolicy: DragOutPolicy { settings.dragOutPolicy }
    private var dockedFromFrame: NSRect?

    init(shelf: Shelf, origin: NSPoint, owner: ShelfController) {
        self.owner = owner
        model = ShelfViewModel(shelf: shelf)
        let frame = NSRect(origin: origin, size: ShelfMetrics.collapsedSize)
        panel = ShelfPanel(contentRect: frame)
        host = ShelfHostView(frame: NSRect(origin: .zero, size: frame.size))
        glass = ShelfGlassView(frame: host.bounds)
        super.init()
        panel.title = "Shelf"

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
        panel.onKeyDown = { [weak self] event in
            self?.optionHoldTask?.cancel()
            return self?.handleKey(event) ?? false
        }
        panel.onFlagsChanged = { [weak self] event in self?.flagsChanged(event) }
        model.actions = self
        startWatchingFiles()
        applySettings()
    }

    /// Re-applies app settings and per-shelf settings to the window (D2, M6, G15).
    func applySettings() {
        let ownSpace = model.shelf.keepInOwnSpace || settings.keepInOwnSpace
        panel.collectionBehavior = ownSpace
            ? [.managed, .fullScreenAuxiliary, .ignoresCycle]
            : [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if settings.distinguishByColor, model.shelf.colorIndex == nil {
            model.shelf.colorIndex = ShelfPalette.nextIndex(inUse: owner?.openShelves.map(\.model.shelf.colorIndex) ?? [])
        }
        // Colour tints the glass backdrop as well as the indicator (Dropover 5.4).
        glass.tintColor = ShelfPalette.color(model.shelf.colorIndex)?.withAlphaComponent(0.18)
    }

    public func setColor(_ index: Int?) {
        model.shelf.colorIndex = index
        applySettings()
        owner?.shelfDidChange(self)
    }

    public func setPinned(_ pinned: Bool) {
        model.shelf.isPinned = pinned
        owner?.shelfDidChange(self)
        model.flash(pinned ? "Shelf pinned" : "Shelf unpinned")
    }

    public func setName(_ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        model.shelf.customName = (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(120))
        owner?.shelfDidChange(self)
    }

    /// Intelligent Shelf Naming result; ignored once the user has named the shelf.
    public func setGeneratedName(_ name: String?) {
        guard model.shelf.customName == nil, model.shelf.generatedName != name else { return }
        model.shelf.generatedName = name
        owner?.shelfDidChange(self)
    }

    /// Puts the keyboard in the form's first editable text field (Q4).
    @discardableResult
    public func focusFirstField() -> Bool {
        let fields = formFields
        linkKeyViews(fields)
        guard let field = fields.first else { return false }
        return panel.makeFirstResponder(field)
    }

    /// The form's first editable text field.
    public var firstFormField: NSTextField? { formFields.first }

    /// The form's editable text fields in reading order (top to bottom, then left to right).
    var formFields: [NSTextField] {
        guard model.activeForm != nil, let root = panel.contentView else { return [] }
        var fields: [NSTextField] = []
        func collect(_ view: NSView) {
            if let field = view as? NSTextField, field.isEditable, !field.isHiddenOrHasHiddenAncestor { fields.append(field) }
            view.subviews.forEach(collect)
        }
        collect(root)
        func origin(_ f: NSTextField) -> NSPoint { f.convert(NSPoint(x: 0, y: f.bounds.maxY), to: nil) }
        return fields.sorted { a, b in
            let pa = origin(a), pb = origin(b)
            return abs(pa.y - pb.y) > 4 ? pa.y > pb.y : pa.x < pb.x
        }
    }

    /// SwiftUI's fields in a panel aren't in a key-view loop, so Tab and ⇧Tab would go nowhere (Q4).
    private func linkKeyViews(_ fields: [NSTextField]) {
        guard fields.count > 1 else { return }
        for (i, field) in fields.enumerated() { field.nextKeyView = fields[(i + 1) % fields.count] }
    }

    public func setKeepInOwnSpace(_ value: Bool) {
        model.shelf.keepInOwnSpace = value
        applySettings()
        owner?.shelfDidChange(self)
    }

    // MARK: In-shelf forms and progress (G9, D14)

    private var frameBeforeForm: NSRect?

    /// Shows an action's options inside the shelf, growing it to fit; the shelf stays open while
    /// the user switches apps.
    public func presentForm(_ form: ActionForm) {
        if isDocked { undock() }
        collection.scrollView.isHidden = true
        if model.activeForm == nil { frameBeforeForm = panel.frame }
        // A form takes typing, so the shelf becomes key (without activating Stash: it's a panel) and
        // the SwiftUI content becomes first responder, which lets the form focus its first field.
        panel.makeKey()
        if let hosting { panel.makeFirstResponder(hosting) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.focusFirstField() }
        model.activeForm = form
        host.layoutStackOverlay(collapsed: false)
        let size = form.preferredSize
        let target = ShelfGeometry.clamp(
            NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height),
            to: panel.screen?.visibleFrame ?? panel.frame
        )
        setPanelFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        panel.makeKey()
    }

    public func dismissForm() {
        guard model.activeForm != nil else { return }
        model.activeForm = nil
        collection.scrollView.isHidden = model.mode != .detail
        restoreFrameAfterOverlay()
    }

    /// Shows progress inside a collapsed shelf; returns the object to update.
    @discardableResult
    public func beginProgress(_ title: String, cancel: (() -> Void)? = nil) -> ActionProgress {
        let progress = ActionProgress(title: title, onCancel: cancel)
        model.progress = progress
        host.layoutStackOverlay(collapsed: false)
        return progress
    }

    public func endProgress(message: String? = nil) {
        model.progress = nil
        host.layoutStackOverlay(collapsed: model.mode == .collapsed && model.activeForm == nil)
        if let message { model.flash(message) }
    }

    private func restoreFrameAfterOverlay() {
        let target: NSRect
        switch model.mode {
        case .detail: target = NSRect(x: panel.frame.minX, y: panel.frame.maxY - ShelfMetrics.detailSize.height,
                                      width: ShelfMetrics.detailSize.width, height: ShelfMetrics.detailSize.height)
        default: target = frameBeforeForm.map { NSRect(origin: $0.origin, size: ShelfMetrics.collapsedSize) }
            ?? NSRect(origin: panel.frame.origin, size: ShelfMetrics.collapsedSize)
        }
        frameBeforeForm = nil
        host.layoutStackOverlay(collapsed: model.mode == .collapsed && model.progress == nil)
        setPanelFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    // MARK: Docking (D7)

    public var isDocked: Bool { model.mode == .docked }

    public func dock(_ edge: ShelfGeometry.Edge? = nil) {
        guard let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        if model.mode == .detail { showDetail(false) }
        guard model.mode == .collapsed else { return }
        let edge = edge ?? ShelfGeometry.nearestEdge(of: panel.frame, in: visible)
        dockedFromFrame = panel.frame
        model.dockedEdge = edge
        model.mode = .docked
        host.layoutStackOverlay(collapsed: false)
        host.isDockedTab = true
        let target = ShelfGeometry.dockedFrame(for: panel.frame, edge: edge, in: visible)
        setPanelFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        host.toolTip = model.shelf.title
        panel.title = "Shelf: \(model.displayTitle)"  // the window's name for VoiceOver (Q4)
    }

    public func undock() {
        guard model.mode == .docked, let edge = model.dockedEdge,
              let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let target = ShelfGeometry.undockedFrame(
            fromDocked: panel.frame, size: ShelfMetrics.collapsedSize, edge: edge, in: visible
        )
        model.mode = .collapsed
        model.dockedEdge = nil
        host.isDockedTab = false
        host.layoutStackOverlay(collapsed: true)
        setPanelFrame(target, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// Called after the user finishes moving the shelf by its background.
    public func didFinishMoving(commandHeld: Bool) {
        guard let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        if model.mode == .docked {
            // Dragging a docked tab away from the edge undocks it.
            let edgeDistance = model.dockedEdge == .left ? panel.frame.minX - visible.minX : visible.maxX - panel.frame.maxX
            if edgeDistance > 40 { undock() } else { dock(model.dockedEdge) }
            return
        }
        if model.mode == .collapsed, let edge = ShelfGeometry.dockEdge(forDraggedFrame: panel.frame, in: visible) {
            dock(edge)
            return
        }
        if settings.snapIntoPlace, !commandHeld {
            setPanelFrame(ShelfGeometry.snapped(panel.frame, in: visible), display: true, animate: true)
        } else if !visible.contains(panel.frame) {
            setPanelFrame(ShelfGeometry.clamp(panel.frame, to: visible), display: true, animate: true)
        }
    }

    /// Retraction (D6): after the first drop on an empty shelf, tuck it into the nearest corner.
    private func retractIfNeeded(wasEmpty: Bool) {
        guard wasEmpty, settings.retractOnFirstDrop, model.mode == .collapsed,
              let visible = panel.screen?.visibleFrame else { return }
        let corner = ShelfGeometry.nearestCorner(of: panel.frame, in: visible)
        let origin = ShelfGeometry.origin(for: panel.frame.size, corner: corner, in: visible)
        setPanelFrame(NSRect(origin: origin, size: panel.frame.size), display: true, animate: true)
    }

    private var optionHoldTask: Task<Void, Never>?

    /// Hold ⌥ (alone) on an active shelf to show Recent Actions (C10).
    private func flagsChanged(_ event: NSEvent) {
        optionHoldTask?.cancel()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .option, model.activeForm == nil else { return }
        optionHoldTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self,
                  NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option,
                  NSEvent.pressedMouseButtons == 0 else { return }
            self.owner?.recentActionsProvider?(self)
        }
    }

    private var adjustingFrame = false
    private var moveCheck: Task<Void, Never>?

    /// Frame changes made by Stash itself (not by the user dragging the shelf).
    func setPanelFrame(_ frame: NSRect, display: Bool, animate: Bool) {
        Self.debug("frame request \(frame) from \(panel.frame)")
        adjustingFrame = true
        panel.setFrame(frame, display: display, animate: animate)
        adjustingFrame = false
        Self.debug("frame applied \(frame) -> \(panel.frame)")
    }

    /// Frame diagnostics for the self-test (STASH_DEBUG_FRAMES=1).
    static let debugFrames = ProcessInfo.processInfo.environment["STASH_DEBUG_FRAMES"] == "1"
    static func debug(_ message: @autoclosure () -> String) {
        if debugFrames { print("FRAME \(message())") }
    }

    /// Moves the shelf as if Stash did it (tests, restored positions): no dock/snap handling.
    public func move(to frame: NSRect) {
        adjustingFrame = true
        panel.setFrame(frame, display: true)
        adjustingFrame = false
    }

    public func windowDidMove(_ notification: Notification) {
        guard !adjustingFrame else { return }
        Self.debug("user move to \(panel.frame)")
        // The user is dragging the shelf: act once the mouse is released (dock, snap, D5, D7).
        moveCheck?.cancel()
        moveCheck = Task { @MainActor [weak self] in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
            }
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            Self.debug("move finished at \(self?.panel.frame ?? .zero)")
            self?.didFinishMoving(commandHeld: NSEvent.modifierFlags.contains(.command))
        }
    }

    func show() {
        panel.orderFrontRegardless()
        // D1: by default shelves don't take focus; the old behaviour is a setting.
        if settings.takeFocusWhenShown { panel.makeKey() }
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
            installCollection()
            model.mode = .detail
        } else {
            target = collapsedFrame ?? NSRect(origin: panel.frame.origin, size: ShelfMetrics.collapsedSize)
            model.mode = .collapsed
            model.browseStack = []
            model.selection = []
        }
        host.layoutStackOverlay(collapsed: !show)
        collection.scrollView.isHidden = !show
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setPanelFrame(target, display: true, animate: !reduceMotion)
        if show {
            panel.makeKey()
            collection.makeFirstResponder()
        }
    }

    /// Adds the detail view's item grid as a plain AppKit subview, outside any layout pass.
    private func installCollection() {
        let scroll = collection.scrollView
        guard scroll.superview == nil else { return }
        let header = ShelfMetrics.detailHeaderHeight
        scroll.frame = NSRect(x: 4, y: 4, width: host.bounds.width - 8, height: max(0, host.bounds.height - header - 4))
        scroll.autoresizingMask = [.width, .height]
        scroll.isHidden = true
        host.addSubview(scroll, positioned: .above, relativeTo: glass)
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
        let done: @Sendable ([URL: URL], (any Error)?) -> Void = { [weak self] _, error in
            let message = error?.localizedDescription
            Task { @MainActor in
                if let message { self?.model.flash(message) } else { self?.remove(ids) }
            }
        }
        NSWorkspace.shared.recycle(items.map(\.url), completionHandler: done)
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
        let wasEmpty = model.shelf.items.isEmpty
        let added = model.shelf.add(items)
        defer { retractIfNeeded(wasEmpty: wasEmpty && !added.isEmpty); warnIfDiskIsLow() }
        if let index, !added.isEmpty {
            model.shelf.move(Set(added.map(\.id)), to: index)
        }
        owner?.shelfDidChange(self)
    }

    public func dragOutEnded(_ ids: [UUID], operation: NSDragOperation) {
        let performed: DragOutPolicy.Operation? =
            operation.contains(.move) ? .move : (operation.isEmpty ? nil : .copy)
        let shiftHeld = currentModifierFlags().contains(.shift) || model.showKeepOpenIndicator
        let draggedAll = Set(ids) == Set(model.shelf.items.map(\.id))
        let outcome = dragOutPolicy.outcome(performed: performed, shiftHeld: shiftHeld, draggedAll: draggedAll)
        if outcome.removeDraggedItems {
            // F7: Finder reports a move before it has moved the files, and a move whose files stay put
            // didn't happen (e.g. a failed copy to an external disk). So remove items once their files
            // have left, waiting up to 3 s, and keep the rest. Stash never deletes the originals itself.
            let paths = Dictionary(uniqueKeysWithValues: ids.compactMap { id in model.item(id).map { (id, $0.url.path) } })
            let closeWhenDone = outcome.closeShelf
            Task { @MainActor [weak self] in
                let fm = FileManager.default
                var pending = Set(paths.keys)
                for _ in 0..<15 {
                    let gone = pending.filter { !fm.fileExists(atPath: paths[$0]!) }
                    if !gone.isEmpty { self?.remove(gone); pending.subtract(gone) }
                    if pending.isEmpty { break }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                if closeWhenDone, pending.isEmpty, let self, self.model.shelf.items.isEmpty { self.closeShelf() }
            }
            return
        }
        if outcome.closeShelf { closeShelf() }
        // When a move kept the items (Keep Open), their files now live elsewhere: re-resolve them.
        if performed == .move, !outcome.removeDraggedItems { refreshMovedFiles() }
    }

    // MARK: Keyboard (C1–C9): bindings come from Settings → Keyboard Shortcuts

    public func handleKey(_ event: NSEvent) -> Bool {
        let shortcut = ShelfShortcut.match(
            keyCode: UInt32(event.keyCode), modifiers: Self.modifiers(event.modifierFlags), in: settings.shelfShortcuts
        )
        guard let shortcut else { return false }
        // In the detail view, plain keys belong to the item grid (space, delete, return).
        if model.mode == .detail, [.quickLook, .clear, .actionMenu, .openDetail].contains(shortcut) { return false }
        return perform(shortcut)
    }

    @discardableResult
    public func perform(_ shortcut: ShelfShortcut) -> Bool {
        let ids = model.shelf.items.map(\.id)
        switch shortcut {
        case .close: closeShelf()
        case .quickLook: quickLook(ids)
        case .dockNearestEdge: isDocked ? undock() : dock()
        case .dockLeft: dock(.left)
        case .dockRight: dock(.right)
        case .commandBar: owner?.commandBarProvider?(self)
        case .clear: clearShelf()
        case .copy: copyToPasteboard(ids)
        case .paste: owner?.paste(into: self)
        case .actionMenu: showActionMenu(from: host.stackDragView)
        case .openDetail: if !ids.isEmpty { showDetail(model.mode != .detail) }
        }
        return true
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var m: KeyModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.shift) { m.insert(.shift) }
        return m
    }

    private func warnIfDiskIsLow() {
        let values = try? StashCache.receivedDirectory.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free < Self.lowDiskThreshold {
            model.flash("Your disk is almost full")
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

    public func windowDidBecomeKey(_ notification: Notification) {
        model.isActive = true
    }

    public func windowDidResignKey(_ notification: Notification) {
        model.isActive = false
        // Optional: close the detail view when clicking elsewhere (E5).
        if settings.autoCloseDetailView, model.mode == .detail, QLPreviewPanel.sharedPreviewPanelExists() == false
            || QLPreviewPanel.shared()?.isVisible != true {
            showDetail(false)
        }
    }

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
