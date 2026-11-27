import Foundation

/// One thing held on a shelf. Shelves keep references to files, never copies (checklist E2).
/// Text snippets, web images and file promises are written to Stash's own cache folder first,
/// so every item can be dragged out as a file.
public struct ShelfItem: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable {
        /// A file or folder the user owns (dragged from Finder etc.).
        case file
        /// A text snippet stored as a .txt file in the cache.
        case text
        /// A URL stored as a .webloc file in the cache.
        case link
        /// Image data or a promised file received into the cache.
        case received
    }

    public let id: UUID
    public var kind: Kind
    public var url: URL
    /// Bookmark used to find `url` again if the file is moved or renamed outside Stash (E3).
    public var bookmark: Data?
    public var addedAt: Date
    /// For links: the web address the .webloc points to.
    public var linkTarget: URL?

    public init(
        id: UUID = UUID(), kind: Kind = .file, url: URL, bookmark: Data? = nil,
        addedAt: Date = Date(), linkTarget: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.bookmark = bookmark
        self.addedAt = addedAt
        self.linkTarget = linkTarget
    }

    public var name: String { url.lastPathComponent }
    public var isOwnedByStash: Bool { kind != .file }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp"]
    public var isImage: Bool { Self.imageExtensions.contains(url.pathExtension.lowercased()) }
    public var isPDF: Bool { url.pathExtension.lowercased() == "pdf" }
    public var isDirectory: Bool { url.hasDirectoryPath }
}

/// A shelf: an ordered collection of items plus per-shelf settings (checklist G15, M5).
public struct Shelf: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var items: [ShelfItem]
    public var customName: String?
    /// Name from Intelligent Shelf Naming (M4); never replaces `customName`.
    public var generatedName: String?
    public var isPinned: Bool
    public var colorIndex: Int?
    public var keepInOwnSpace: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(), items: [ShelfItem] = [], customName: String? = nil, isPinned: Bool = false,
        colorIndex: Int? = nil, keepInOwnSpace: Bool = false, createdAt: Date = Date()
    ) {
        self.id = id
        self.items = items
        self.customName = customName
        self.isPinned = isPinned
        self.colorIndex = colorIndex
        self.keepInOwnSpace = keepInOwnSpace
        self.createdAt = createdAt
    }

    /// Title shown under the stack: the custom name, else "N Items" / "N Files" / "N Images" (M5).
    public var title: String {
        if let customName, !customName.isEmpty { return customName }
        if !items.isEmpty, let generatedName, !generatedName.isEmpty { return generatedName }
        return Self.defaultTitle(for: items)
    }

    public static func defaultTitle(for items: [ShelfItem]) -> String {
        if items.isEmpty { return "Drop files here" }
        let n = items.count
        let noun: String
        if items.allSatisfy(\.isImage) {
            noun = n == 1 ? "Image" : "Images"
        } else if items.allSatisfy({ $0.kind == .file || $0.kind == .received }) {
            noun = n == 1 ? "File" : "Files"
        } else {
            noun = n == 1 ? "Item" : "Items"
        }
        return "\(n) \(noun)"
    }
}
