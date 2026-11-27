import Foundation

/// One thing held on a shelf. Shelves keep references (bookmarks), never copies (checklist E2).
public struct ShelfItem: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case file(URL)
        case text(String)
        case link(URL)
    }

    public let id: UUID
    public var kind: Kind
    public var addedAt: Date

    public init(id: UUID = UUID(), kind: Kind, addedAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.addedAt = addedAt
    }
}

/// A shelf: an ordered collection of items plus per-shelf settings (checklist G15, M5).
public struct Shelf: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var items: [ShelfItem]
    public var customName: String?
    public var isPinned: Bool

    public init(id: UUID = UUID(), items: [ShelfItem] = [], customName: String? = nil, isPinned: Bool = false) {
        self.id = id
        self.items = items
        self.customName = customName
        self.isPinned = isPinned
    }

    /// Title shown under the stack: the custom name, else "N Items" / "N Files" / "N Images" (M5).
    public var title: String {
        if let customName, !customName.isEmpty { return customName }
        if items.isEmpty { return "Drop files here" }
        let files = items.compactMap { item -> URL? in
            if case .file(let url) = item.kind { return url }
            return nil
        }
        let noun: String
        if files.count == items.count {
            let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "webp", "bmp"]
            let allImages = files.allSatisfy { imageExts.contains($0.pathExtension.lowercased()) }
            noun = allImages ? (items.count == 1 ? "Image" : "Images") : (items.count == 1 ? "File" : "Files")
        } else {
            noun = items.count == 1 ? "Item" : "Items"
        }
        return "\(items.count) \(noun)"
    }
}
