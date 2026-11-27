#if canImport(AppKit)
import ActionsCore
import AppKit
import DropIntake
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore
import SwiftUI

/// Instant Actions (H1–H6, Dropover 5.2 design): while something is being dragged, a lightning bolt
/// appears below each empty shelf. Hovering it reveals the configured actions; dropping onto one runs
/// it on the dragged items without adding them to the shelf. Dragging away cancels.
@MainActor
public final class InstantActionsController {
    private let runner: ActionRunner
    private var bars: [ObjectIdentifier: InstantActionsBar] = [:]
    public var shelves: () -> [ShelfWindowController] = { [] }

    public init(runner: ActionRunner) {
        self.runner = runner
    }

    var config: InstantActionsConfig { runner.settingsStore.settings.instantActions }

    /// Called when a content drag starts or ends anywhere.
    public func dragStateChanged(_ dragging: Bool) {
        guard dragging, config.enabled else {
            bars.values.forEach { $0.close() }
            bars.removeAll()
            return
        }
        for shelf in shelves() where shelf.model.shelf.items.isEmpty && shelf.model.mode == .collapsed && shelf.panel.isVisible {
            let key = ObjectIdentifier(shelf)
            guard bars[key] == nil else { continue }
            let bar = InstantActionsBar(shelf: shelf, slots: config.slots, controller: self)
            bars[key] = bar
            bar.show()
        }
    }

    func entry(for slot: InstantActionSlot) -> (title: String, symbol: String, color: NSColor?)? {
        let settings = runner.settingsStore.settings
        switch slot.target {
        case .builtIn(let id):
            if id.category == .cloud, !runner.isCloudConfigured(id) { return nil }
            return (id.title.replacingOccurrences(of: "…", with: ""), slot.symbol ?? id.symbol, ShelfPalette.color(slot.colorIndex))
        case .custom(let uuid):
            guard let custom = settings.customActions.first(where: { $0.id == uuid }) else { return nil }
            return (custom.name, slot.symbol ?? custom.action.symbol, ShelfPalette.color(slot.colorIndex))
        case .script(let uuid):
            guard let script = settings.customScripts.first(where: { $0.id == uuid }) else { return nil }
            return (script.name, slot.symbol ?? "terminal", ShelfPalette.color(slot.colorIndex))
        }
    }

    /// Runs a slot on dropped items (called inside the drop callback, H6).
    func perform(_ slot: InstantActionSlot, info: NSDraggingInfo, shelf: ShelfWindowController) -> Bool {
        let reader = DropReader()
        let result = PromiseReceptionGuard.perform {
            reader.read(info.draggingPasteboard) { [weak self, weak shelf] item in
                guard let self, let shelf, let item else { return }
                self.run(slot, items: [item], on: shelf)  // each promised file as it arrives
            }
        }
        if !result.items.isEmpty { run(slot, items: result.items, on: shelf) }
        dragStateChanged(false)
        return !result.items.isEmpty || result.pendingPromises > 0
    }

    public func run(_ slot: InstantActionSlot, items: [ShelfItem], on shelf: ShelfWindowController) {
        let settings = runner.settingsStore.settings
        switch slot.target {
        case .builtIn(let id):
            guard id.isAvailable(for: items) else { shelf.model.flash("“\(id.title)” doesn't apply to these items"); return }
            runner.run(id, on: shelf, items: items)
        case .custom(let uuid):
            if let custom = settings.customActions.first(where: { $0.id == uuid }) { runner.run(custom, on: shelf, items: items) }
        case .script(let uuid):
            if let script = settings.customScripts.first(where: { $0.id == uuid }) { ScriptRunner.run(script, on: shelf, items: items) }
        }
    }

    /// For tests and integrations: the bar shown under a shelf, if any.
    public func isBarVisible(for shelf: ShelfWindowController) -> Bool { bars[ObjectIdentifier(shelf)] != nil }

    /// Hovering slot `slot` of the bar under `shelf` (nil = none), as the drop view does during a drag.
    public func hover(slot: Int?, under shelf: ShelfWindowController) { bars[ObjectIdentifier(shelf)]?.hover(slot) }
}

/// The bolt and its action row: one borderless child panel under the shelf.
@MainActor
final class InstantActionsBar {
    let model = InstantBarModel()
    private let panel: NSPanel
    private weak var shelf: ShelfWindowController?
    private let dropView: InstantDropView

    init(shelf: ShelfWindowController, slots: [InstantActionSlot], controller: InstantActionsController) {
        self.shelf = shelf
        model.entries = slots.compactMap { slot in controller.entry(for: slot).map { (slot, $0.title, $0.symbol, $0.color) } }
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        dropView = InstantDropView(model: model)
        dropView.onPerform = { [weak controller, weak shelf] slot, info in
            guard let controller, let shelf else { return false }
            return controller.perform(slot, info: info, shelf: shelf)
        }
        dropView.onHover = { [weak self] slot in self?.hover(slot) }
        let hosting = NSHostingView(rootView: InstantBarView(model: model))
        hosting.autoresizingMask = [.width, .height]
        dropView.addSubview(hosting)
        panel.contentView = dropView
        layout(expanded: false)
    }

    func show() {
        shelf?.panel.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
    }

    func close() {
        shelf?.model.instantPreview = nil
        shelf?.panel.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func hover(_ slot: Int?) {
        if !model.expanded, slot != nil || dropView.isInside {
            model.expanded = true
            layout(expanded: true)
        }
        model.hovered = slot
        if let slot, model.entries.indices.contains(slot) {
            let entry = model.entries[slot]
            shelf?.model.instantPreview = .init(title: entry.title, symbol: entry.symbol)
        } else {
            shelf?.model.instantPreview = nil
        }
        if slot == nil, !dropView.isInside {
            model.expanded = false
            layout(expanded: false)
        }
    }

    private func layout(expanded: Bool) {
        guard let shelfFrame = shelf?.panel.frame else { return }
        let count = CGFloat(max(model.entries.count, 1))
        let size = expanded ? NSSize(width: count * 40 + 16, height: 44) : NSSize(width: 52, height: 30)
        let frame = NSRect(x: shelfFrame.midX - size.width / 2, y: shelfFrame.minY - size.height - 6, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        dropView.frame = NSRect(origin: .zero, size: size)
        dropView.slotWidth = expanded ? 40 : 0
    }
}

@MainActor
@Observable
final class InstantBarModel {
    var entries: [(slot: InstantActionSlot, title: String, symbol: String, color: NSColor?)] = []
    var expanded = false
    var hovered: Int?
}

/// Tracks which action the drag is over; the SwiftUI view only draws.
@MainActor
final class InstantDropView: NSView {
    let model: InstantBarModel
    var slotWidth: CGFloat = 0
    var onPerform: ((InstantActionSlot, NSDraggingInfo) -> Bool)?
    var onHover: ((Int?) -> Void)?
    private(set) var isInside = false

    init(model: InstantBarModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes(DropReader.acceptedTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func slot(at info: NSDraggingInfo) -> Int? {
        guard slotWidth > 0 else { return nil }
        let x = convert(info.draggingLocation, from: nil).x - 8
        let index = Int(x / slotWidth)
        return model.entries.indices.contains(index) ? index : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isInside = true
        onHover?(slot(at: sender))
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let s = slot(at: sender)
        if s != model.hovered || !model.expanded { onHover?(s) }
        return s == nil ? .generic : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isInside = false
        onHover?(nil)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isInside = false
        guard let index = slot(at: sender) else { onHover?(nil); return false }
        return onPerform?(model.entries[index].slot, sender) ?? false
    }
}

struct InstantBarView: View {
    let model: InstantBarModel

    var body: some View {
        Group {
            if model.expanded {
                HStack(spacing: 0) {
                    ForEach(Array(model.entries.enumerated()), id: \.offset) { index, entry in
                        Image(systemName: entry.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(index == model.hovered ? Color.white : Color(nsColor: entry.color ?? .labelColor))
                            .frame(width: 34, height: 34)
                            .background(index == model.hovered ? Color.accentColor : .clear, in: Circle())
                            .frame(width: 40)
                            .accessibilityLabel(entry.title)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular, in: Capsule())
            } else {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.yellow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassEffect(.regular, in: Capsule())
                    .accessibilityLabel("Instant Actions")
            }
        }
        .animation(.spring(duration: 0.25), value: model.expanded)
    }
}
#endif
