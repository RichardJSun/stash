import Foundation

/// Sort orders for shelf contents (checklist E10). Sorting reorders the shelf only, never files.
public enum ShelfSortOrder: String, CaseIterable, Sendable, Codable {
    case dateAdded, name, kind, size

    public var title: String {
        switch self {
        case .dateAdded: "Date Added"
        case .name: "Name"
        case .kind: "Kind"
        case .size: "Size"
        }
    }
}

extension Shelf {
    /// Appends items, skipping URLs already on the shelf. Returns the items actually added.
    @discardableResult
    public mutating func add(_ newItems: [ShelfItem]) -> [ShelfItem] {
        var known = Set(items.map { $0.url.standardizedFileURL })
        var added: [ShelfItem] = []
        for item in newItems where known.insert(item.url.standardizedFileURL).inserted {
            added.append(item)
        }
        items.append(contentsOf: added)
        return added
    }

    public mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
    }

    /// Moves the items with `ids` (keeping their relative order) so they start at `index`,
    /// where `index` is a position in the current array (as NSCollectionView reports drops).
    public mutating func move(_ ids: Set<UUID>, to index: Int) {
        let moving = items.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return }
        let before = items.prefix(max(0, min(index, items.count))).filter { ids.contains($0.id) }.count
        items.removeAll { ids.contains($0.id) }
        let target = max(0, min(index - before, items.count))
        items.insert(contentsOf: moving, at: target)
    }

    /// Updates an item's location after a rename or an external move (E3, E9).
    public mutating func updateURL(of id: UUID, to url: URL, bookmark: Data? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].url = url
        if let bookmark { items[i].bookmark = bookmark }
    }

    /// Sorts items. `sizeOf` and `kindOf` are injected so the logic stays testable on Linux.
    public mutating func sort(
        by order: ShelfSortOrder,
        sizeOf: (ShelfItem) -> Int64 = { _ in 0 },
        kindOf: (ShelfItem) -> String = { $0.url.pathExtension.lowercased() }
    ) {
        switch order {
        case .dateAdded:
            items.sort { $0.addedAt < $1.addedAt }
        case .name:
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .kind:
            items.sort {
                let a = kindOf($0), b = kindOf($1)
                return a == b ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : a < b
            }
        case .size:
            items.sort { sizeOf($0) > sizeOf($1) }
        }
    }
}
