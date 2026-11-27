import Foundation

/// Recent and pinned shelves (checklist M1–M3, L2): pure model, persisted as JSON by the app.
public struct ShelfLibrary: Codable, Equatable, Sendable {
    public static let maxRecent = 10

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var shelf: Shelf
        public var closedAt: Date?
        public var id: UUID { shelf.id }
    }

    /// Newest first. Pinned shelves live here too and are listed separately.
    public private(set) var entries: [Entry] = []

    public init() {}

    public var pinned: [Entry] { entries.filter(\.shelf.isPinned) }
    public var recent: [Entry] { entries.filter { !$0.shelf.isPinned } }

    /// Records a shelf's latest state (called on every change and when it closes).
    public mutating func record(_ shelf: Shelf, closed: Bool, now: Date = Date()) {
        guard !shelf.items.isEmpty || shelf.isPinned else {
            // Empty unpinned shelves are not worth reopening; a cleared pinned shelf is unpinned (M2).
            entries.removeAll { $0.id == shelf.id }
            return
        }
        let previous = entries.first { $0.id == shelf.id }
        entries.removeAll { $0.id == shelf.id }
        let entry = Entry(shelf: shelf, closedAt: closed ? now : previous?.closedAt)
        entries.insert(entry, at: 0)
        trim()
    }

    public mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].shelf.isPinned = pinned
        trim()
    }

    /// The most recently closed shelf (B4, Control Center "Open last shelf").
    public func lastClosed(excluding open: Set<UUID>) -> Entry? {
        entries.filter { $0.closedAt != nil && !open.contains($0.id) }.max { $0.closedAt! < $1.closedAt! }
    }

    /// Drops items whose files no longer exist; unpinned shelves left empty disappear (M2).
    public mutating func pruneMissing(exists: (URL) -> Bool) {
        for i in entries.indices { entries[i].shelf.items.removeAll { !exists($0.url) } }
        entries.removeAll { $0.shelf.items.isEmpty }
    }

    private mutating func trim() {
        var unpinnedSeen = 0
        entries = entries.filter { entry in
            if entry.shelf.isPinned { return true }
            unpinnedSeen += 1
            return unpinnedSeen <= Self.maxRecent
        }
    }
}
