#if canImport(AppKit)
import AppKit
import StashCore

/// Everything the window layer can do for a shelf. Implemented by the shelf's window controller.
@MainActor
public protocol ShelfActions: AnyObject {
    func closeShelf()
    func clearShelf()
    func showDetail(_ show: Bool)
    func quickLook(_ ids: [UUID])
    func reveal(_ ids: [UUID])
    func open(_ ids: [UUID])
    func rename(_ id: UUID)
    func remove(_ ids: Set<UUID>)
    func moveToTrash(_ ids: Set<UUID>)
    func copyToPasteboard(_ ids: [UUID])
    func showActionMenu(from view: NSView)
    /// Files dropped onto the detail view (call inside a drag callback).
    func receiveDrop(_ info: NSDraggingInfo, at index: Int?) -> Bool
    /// A drag out of the shelf finished with the given operation (empty set = cancelled).
    func dragOutEnded(_ ids: [UUID], operation: NSDragOperation)
    func dismissForm()
}

/// Observable state for one shelf window.
@MainActor
@Observable
public final class ShelfViewModel {
    public enum Mode: Sendable { case collapsed, detail, docked }
    public enum DetailLayout: String, Sendable { case grid, list }

    /// D9: the × button closes the shelf; ⌥-click clears it instead.
    public func closeButtonClicked(optionHeld: Bool) {
        if optionHeld { actions?.clearShelf() } else { actions?.closeShelf() }
    }

    /// The title shown on the shelf, in the user's language where it is a fixed phrase.
    public var displayTitle: String { localized(shelf.title) }

    public var shelf: Shelf
    public var mode: Mode = .collapsed
    public var detailLayout: DetailLayout = .grid
    public var isDropTargeted = false
    /// The shelf is the key window and receives shelf shortcuts (pulsing grabber, 5.2).
    public var isActive = false
    /// The pointer is over the shelf: the grabber shows that it can be moved (D4).
    public var isHovered = false
    /// Number shown while "Select Shelf" (⌥⇧S) is choosing a shelf (B3).
    public var selectionNumber: Int?
    public var dockedEdge: ShelfGeometry.Edge?
    /// An action's options form shown inside the shelf (G9).
    public var activeForm: ActionForm?
    /// The Instant Action the drag is hovering, previewed inside the shelf (H2).
    public var instantPreview: InstantPreview?
    public struct InstantPreview: Equatable, Sendable {
        public var title: String
        public var symbol: String
        public init(title: String, symbol: String) { self.title = title; self.symbol = symbol }
    }
    /// A running action's progress (uploads, ZIP, image processing).
    public var progress: ActionProgress?
    public var isDraggingOut = false
    public var showKeepOpenIndicator = false
    public var pendingItems = 0
    public var statusMessage: String?
    public var selection: Set<UUID> = []
    /// Folder being browsed inside the detail view (E8); empty = the shelf itself.
    public var browseStack: [URL] = []
    public weak var actions: ShelfActions?

    public let thumbnails = ThumbnailStore()
    public let metadata = MetadataStore()

    public init(shelf: Shelf = Shelf()) {
        self.shelf = shelf
    }

    /// Items currently listed in the detail view: the shelf, or the folder being browsed.
    public var visibleItems: [ShelfItem] {
        guard let folder = browseStack.last else { return shelf.items }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { ShelfItem(id: Self.stableID(for: $0), kind: .file, url: $0) }
    }

    public var isBrowsingFolder: Bool { !browseStack.isEmpty }

    /// Items in a folder get IDs derived from their path so selection survives reloads.
    static func stableID(for url: URL) -> UUID {
        var hasher = Hasher()
        hasher.combine(url.standardizedFileURL.path)
        let h = UInt64(bitPattern: Int64(hasher.finalize()))
        let bytes = withUnsafeBytes(of: h.bigEndian) { Array($0) } + withUnsafeBytes(of: (~h).bigEndian) { Array($0) }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    public func item(_ id: UUID) -> ShelfItem? {
        shelf.items.first { $0.id == id } ?? visibleItems.first { $0.id == id }
    }

    /// Shows a transient message below the shelf (D14).
    public func flash(_ message: String) {
        statusMessage = message
        let current = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.statusMessage == current { self?.statusMessage = nil }
        }
    }

    public var totalSizeDescription: String {
        let bytes = shelf.items.reduce(Int64(0)) { $0 + (metadata.size(of: $1.url) ?? 0) }
        return bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : ""
    }
}
#endif
