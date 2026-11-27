#if canImport(AppKit)
import AppKit
import StashCore
import SwiftUI

/// Grid or list of the shelf's items, backed by NSCollectionView for native multi-selection,
/// multi-item drag out, reordering and drops (E6, E7, E10, E14, F1).
///
/// It is an AppKit view owned by the window controller, not an NSViewRepresentable: SwiftUI inserting
/// a key-view-capable view during the window's frame-change layout throws on macOS 27.
@MainActor
public enum ShelfCollectionView {
    static var externalTypes: [NSPasteboard.PasteboardType] {
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) } + [.fileURL, .URL, .string, .png, .tiff]
    }

    public static func make(model: ShelfViewModel) -> ShelfCollectionController { ShelfCollectionController(model: model) }

}

@MainActor
public final class ShelfCollectionController: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSMenuDelegate {
        let model: ShelfViewModel
        public let scrollView = NSScrollView()
        weak var collection: NSCollectionView?
        public var collectionView: NSCollectionView? { collection }
        private var shownIDs: [UUID] = []
        private var shownLayout: ShelfViewModel.DetailLayout?
        private var draggedIDs: [UUID] = []
        public let contextMenu = NSMenu()

        init(model: ShelfViewModel) {
            self.model = model
            super.init()
            contextMenu.delegate = self
            let collection = KeyCollectionView()
            // A layout must be set before registering items: an NSCollectionView without one runs in
            // legacy mode, and switching modes later drops registrations ("could not dequeue").
            collection.collectionViewLayout = NSCollectionViewFlowLayout()
            collection.coordinator = self
            collection.isSelectable = true
            collection.allowsMultipleSelection = true
            collection.backgroundColors = [.clear]
            collection.register(ShelfItemCell.self, forItemWithIdentifier: ShelfItemCell.identifier)
            collection.dataSource = self
            collection.delegate = self
            collection.registerForDraggedTypes([.stashItemIDs] + ShelfCollectionView.externalTypes)
            collection.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
            collection.setDraggingSourceOperationMask(.move, forLocal: true)
            collection.menu = contextMenu
            self.collection = collection
            scrollView.documentView = collection
            scrollView.drawsBackground = false
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            apply(layout: model.detailLayout)
            observe()
        }

        public func makeFirstResponder() {
            collection?.window?.makeFirstResponder(collection)
        }

        /// Re-render when the observable model changes.
        private func observe() {
            withObservationTracking {
                _ = model.visibleItems.map(\.id)
                _ = model.detailLayout
                _ = model.thumbnails
                _ = model.selection
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.reloadIfNeeded()
                    self?.observe()
                }
            }
        }

        var items: [ShelfItem] { model.visibleItems }

        func reloadIfNeeded() {
            guard let collection else { return }
            if shownLayout != model.detailLayout { apply(layout: model.detailLayout) }
            let ids = items.map(\.id)
            if ids != shownIDs {
                shownIDs = ids
                collection.reloadData()
            } else {
                for case let cell as ShelfItemCell in collection.visibleItems() { cell.refresh(model: model) }
            }
            let wanted = Set(ids.enumerated().filter { model.selection.contains($0.element) }.map { IndexPath(item: $0.offset, section: 0) })
            if collection.selectionIndexPaths != wanted { collection.selectionIndexPaths = wanted }
        }

        func apply(layout: ShelfViewModel.DetailLayout) {
            shownLayout = layout
            let flow = NSCollectionViewFlowLayout()
            switch layout {
            case .grid:
                flow.itemSize = NSSize(width: 104, height: 124)
                flow.minimumInteritemSpacing = 8
                flow.minimumLineSpacing = 10
                flow.sectionInset = NSEdgeInsets(top: 4, left: 12, bottom: 12, right: 12)
            case .list:
                let width = max(200, (collection?.enclosingScrollView?.contentSize.width ?? 500) - 24)
                flow.itemSize = NSSize(width: width, height: 44)
                flow.minimumLineSpacing = 2
                flow.sectionInset = NSEdgeInsets(top: 4, left: 12, bottom: 12, right: 12)
            }
            collection?.collectionViewLayout = flow
            collection?.register(ShelfItemCell.self, forItemWithIdentifier: ShelfItemCell.identifier)
            collection?.reloadData()
        }

        // MARK: Data source

        /// Section 0 holds the items; section 1 the "Reveal in Finder" tile at the end of the grid (E13).
        static let revealSection = 1
        var showsRevealTile: Bool { !model.isBrowsingFolder && !items.isEmpty }

        public func numberOfSections(in collectionView: NSCollectionView) -> Int { 2 }

        public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            section == Self.revealSection ? (showsRevealTile ? 1 : 0) : items.count
        }

        public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            guard let cell = collectionView.makeItem(withIdentifier: ShelfItemCell.identifier, for: indexPath) as? ShelfItemCell else {
                return NSCollectionViewItem()
            }
            if indexPath.section == Self.revealSection {
                cell.configureRevealTile(layout: model.detailLayout)
                cell.onDoubleClick = nil
                return cell
            }
            let list = items
            if indexPath.item < list.count {
                cell.configure(item: list[indexPath.item], layout: model.detailLayout, model: model)
            }
            cell.onDoubleClick = { [weak self] in self?.activate(indexPath.item) }
            return cell
        }

        // MARK: Selection

        /// Clicking the Reveal tile reveals every item instead of selecting it.
        public func collectionView(_ collectionView: NSCollectionView, shouldSelectItemsAt indexPaths: Set<IndexPath>) -> Set<IndexPath> {
            if indexPaths.count == 1, indexPaths.first?.section == Self.revealSection { revealAll() }
            return indexPaths.filter { $0.section != Self.revealSection }
        }

        public func revealAll() {
            model.actions?.reveal(model.shelf.items.map(\.id))
        }

        public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { syncSelection() }
        public func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { syncSelection() }

        private func syncSelection() {
            guard let collection else { return }
            let list = items
            model.selection = Set(collection.selectionIndexPaths.compactMap { $0.section == 0 && $0.item < list.count ? list[$0.item].id : nil })
        }

        /// Double-click: open folders inside the shelf (E8), Quick Look everything else.
        func activate(_ index: Int) {
            let list = items
            guard index < list.count else { return }
            let item = list[index]
            if (try? item.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, item.kind == .file {
                model.selection = []
                model.browseStack.append(item.url)
            } else {
                model.actions?.quickLook([item.id])
            }
        }

        var selectedOrClickedIDs: [UUID] {
            let list = items
            if let collection, let clicked = (collection as? KeyCollectionView)?.lastRightClickedIndex,
               clicked < list.count, !model.selection.contains(list[clicked].id) {
                return [list[clicked].id]
            }
            return list.filter { model.selection.contains($0.id) }.map(\.id)
        }

        // MARK: Drag out

        public func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
            !indexPaths.contains { $0.section == Self.revealSection }
        }

        public func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            let list = items
            guard indexPath.section == 0, indexPath.item < list.count else { return nil }
            let writer = ShelfPasteboard.writer(for: list[indexPath.item])
            (writer as? NSPasteboardItem)?.setString(list[indexPath.item].id.uuidString, forType: .stashItemIDs)
            return writer
        }

        public func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                            willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
            let list = items
            draggedIDs = indexPaths.sorted().compactMap { $0.item < list.count ? list[$0.item].id : nil }
            model.isDraggingOut = true
        }

        public func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                            endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
            model.isDraggingOut = false
            defer { model.showKeepOpenIndicator = false }  // dragOutEnded reads it first
            // Internal reorders are handled in acceptDrop; only report drags that left the shelf.
            if collectionView.window?.frame.contains(screenPoint) == true, operation == .move { return }
            if !model.isBrowsingFolder { model.actions?.dragOutEnded(draggedIDs, operation: operation) }
            draggedIDs = []
        }

        // MARK: Drops into the detail view (reorder and add)

        public func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo,
                            proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            guard !model.isBrowsingFolder else { return [] }
            if dropOperation.pointee == .on { dropOperation.pointee = .before }
            if proposedIndexPath.pointee.section == Self.revealSection {
                proposedIndexPath.pointee = NSIndexPath(forItem: items.count, inSection: 0)
            }
            return (draggingInfo.draggingSource as? NSCollectionView) === collectionView ? .move : .copy
        }

        public func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo,
                            indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
            if (draggingInfo.draggingSource as? NSCollectionView) === collectionView {
                let ids = Set(draggingInfo.draggingPasteboard.pasteboardItems?.compactMap {
                    $0.string(forType: .stashItemIDs).flatMap(UUID.init(uuidString:))
                } ?? [])
                model.shelf.move(ids, to: indexPath.item)
                return true
            }
            return model.actions?.receiveDrop(draggingInfo, at: indexPath.item) ?? false
        }

        // MARK: Context menu (E9, E11, E12)

        public func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let ids = selectedOrClickedIDs
            guard !ids.isEmpty else { return }
            func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
                let item = ClosureMenuItem(title: title, action: action)
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
                menu.addItem(item)
            }
            add("Quick Look", "eye") { [weak self] in self?.model.actions?.quickLook(ids) }
            add("Open", "arrow.up.forward.app") { [weak self] in self?.model.actions?.open(ids) }
            add("Show in Finder", "folder") { [weak self] in self?.model.actions?.reveal(ids) }
            add("Copy", "doc.on.doc") { [weak self] in self?.model.actions?.copyToPasteboard(ids) }
            if !model.isBrowsingFolder {
                menu.addItem(.separator())
                if ids.count == 1 { add("Rename…", "pencil") { [weak self] in self?.model.actions?.rename(ids[0]) } }
                let sort = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for order in ShelfSortOrder.allCases {
                    sub.addItem(ClosureMenuItem(title: order.title) { [weak self] in self?.model.sort(by: order) })
                }
                sort.submenu = sub
                menu.addItem(sort)
                menu.addItem(.separator())
                add("Remove from Shelf", "minus.circle") { [weak self] in self?.model.actions?.remove(Set(ids)) }
                add("Move to Trash", "trash") { [weak self] in self?.model.actions?.moveToTrash(Set(ids)) }
            }
        }

        // MARK: Keyboard (C2, C6, C7)

        func handleKey(_ event: NSEvent) -> Bool {
            let ids = selectedOrClickedIDs
            switch event.keyCode {
            case 49:  // space
                model.actions?.quickLook(ids.isEmpty ? items.map(\.id) : ids)
                return true
            case 51, 117:  // delete, forward delete
                guard !ids.isEmpty, !model.isBrowsingFolder else { return false }
                model.actions?.remove(Set(ids))
                return true
            case 36:  // return
                if ids.count == 1, let index = items.firstIndex(where: { $0.id == ids[0] }) { activate(index); return true }
                return false
            default:
                if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c", !ids.isEmpty {
                    model.actions?.copyToPasteboard(ids)
                    return true
                }
                return false
            }
        }
}

extension NSPasteboard.PasteboardType {
    /// Marks drags that started inside a shelf's detail view (for reordering).
    static let stashItemIDs = NSPasteboard.PasteboardType("io.github.richardjsun.stash.item-id")
}

/// NSCollectionView that forwards keys and remembers the right-clicked item.
final class KeyCollectionView: NSCollectionView {
    weak var coordinator: ShelfCollectionController?
    var lastRightClickedIndex: Int?

    override func keyDown(with event: NSEvent) {
        if coordinator?.handleKey(event) != true { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        lastRightClickedIndex = indexPathForItem(at: point).flatMap { $0.section == 0 ? $0.item : nil }
        return super.menu(for: event)
    }

    override var mouseDownCanMoveWindow: Bool { false }
}

/// One cell, laid out as a grid tile or a list row.
final class ShelfItemCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ShelfItemCell")
    private let icon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Open folder")!)
    private var item: ShelfItem?
    private var layout: ShelfViewModel.DetailLayout = .grid
    var onDoubleClick: (() -> Void)?

    override func loadView() {
        let root = ClickView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 10
        root.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        icon.imageScaling = .scaleProportionallyUpOrDown
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.font = .systemFont(ofSize: 11, weight: .medium)
        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        chevron.contentTintColor = .tertiaryLabelColor
        for view in [icon, nameLabel, detailLabel, chevron] { root.addSubview(view) }
        view = root
    }

    func configure(item: ShelfItem, layout: ShelfViewModel.DetailLayout, model: ShelfViewModel) {
        self.item = item
        isRevealTile = false
        icon.contentTintColor = nil
        self.layout = layout
        nameLabel.stringValue = item.name
        nameLabel.alignment = layout == .grid ? .center : .left
        detailLabel.alignment = nameLabel.alignment
        view.toolTip = item.linkTarget?.absoluteString ?? item.url.path  // E15
        chevron.isHidden = !((try? item.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
        refresh(model: model)
        view.needsLayout = true
    }

    /// The "Reveal in Finder" tile at the end of the grid (E13).
    func configureRevealTile(layout: ShelfViewModel.DetailLayout) {
        item = nil
        self.layout = layout
        icon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 36, weight: .light))
        icon.contentTintColor = .secondaryLabelColor
        nameLabel.stringValue = localized("Reveal in Finder")
        nameLabel.alignment = layout == .grid ? .center : .left
        detailLabel.stringValue = ""
        chevron.isHidden = true
        view.toolTip = localized("Reveal in Finder")
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(localized("Reveal in Finder"))
        isRevealTile = true
        updateSelection()
        view.needsLayout = true
    }

    private(set) var isRevealTile = false

    func refresh(model: ShelfViewModel) {
        guard let item else { return }
        icon.image = model.thumbnails.image(for: item.url)
        detailLabel.stringValue = model.metadata.subtitle(for: item.url)
        // Q4: one VoiceOver element per item: "name, details", with the icon hidden.
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.cell)
        view.setAccessibilityLabel([item.name, detailLabel.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
        icon.setAccessibilityElement(false)
        updateSelection()
    }

    override var isSelected: Bool { didSet { updateSelection(); view.setAccessibilitySelected(isSelected) } }

    private func updateSelection() {
        view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.85).cgColor : nil
        nameLabel.textColor = isSelected ? .white : .labelColor
        detailLabel.textColor = isSelected ? .white.withAlphaComponent(0.8) : .secondaryLabelColor
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let b = view.bounds
        switch layout {
        case .grid:
            icon.frame = NSRect(x: (b.width - 64) / 2, y: 44, width: 64, height: 64)
            nameLabel.frame = NSRect(x: 4, y: 22, width: b.width - 8, height: 16)
            detailLabel.frame = NSRect(x: 4, y: 6, width: b.width - 8, height: 14)
            chevron.frame = NSRect(x: b.width - 18, y: 70, width: 10, height: 12)
        case .list:
            icon.frame = NSRect(x: 8, y: 6, width: 32, height: 32)
            nameLabel.frame = NSRect(x: 48, y: 22, width: b.width - 80, height: 16)
            detailLabel.frame = NSRect(x: 48, y: 6, width: b.width - 80, height: 14)
            chevron.frame = NSRect(x: b.width - 20, y: 16, width: 10, height: 12)
        }
    }
}

/// Reports double-clicks without swallowing single clicks or drags.
final class ClickView: NSView {
    var onDoubleClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() } else { super.mouseDown(with: event) }
    }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// NSMenuItem that runs a closure.
public final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    public init(title: String, keyEquivalent: String = "", action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
#endif
