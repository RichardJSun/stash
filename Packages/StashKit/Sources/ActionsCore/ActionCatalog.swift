import Foundation
import StashCore

/// Identifies every built-in action (G1–G8). Raw values are stable: they are stored in settings,
/// custom actions, Instant Actions and the recent-actions list.
public enum ActionID: String, Codable, CaseIterable, Sendable {
    // Open / show
    case openWith, showInFinder, quickLook
    // Share (system sharing services)
    case airDrop, mail, messages, addToPhotos, shareMore, shortcuts
    // Cloud (milestone 8): one per provider
    case uploadStashS3, uploadICloud, uploadDropbox, uploadGoogleDrive, uploadOneDrive, uploadImgur
    // Clipboard / paths
    case addFromClipboard, copyItems, copyPath
    // Image
    case resizeImages, convertImages, compressImages, removeMetadata, stitchImages, extractText, createPDF,
         redactText, setDesktopPicture
    // PDF
    case stitchPDFs, protectPDF
    // Text
    case copyTextContent
    // General
    case createZIP, copyTo, moveTo, rename, batchRename, moveToTrash, getInfo
    // Shelf
    case clearShelf, dockToEdge, shelfSettings, pinShelf

    public enum Category: String, CaseIterable, Sendable {
        case open, share, cloud, clipboard, image, pdf, text, general, shelf
        public var title: String {
            switch self {
            case .open: "Open"
            case .share: "Share"
            case .cloud: "Cloud"
            case .clipboard: "Clipboard"
            case .image: "Image Actions"
            case .pdf: "PDF Actions"
            case .text: "Text Actions"
            case .general: "General Actions"
            case .shelf: "Shelf"
            }
        }
    }

    public var category: Category {
        switch self {
        case .openWith, .showInFinder, .quickLook: .open
        case .airDrop, .mail, .messages, .addToPhotos, .shareMore, .shortcuts: .share
        case .uploadStashS3, .uploadICloud, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive, .uploadImgur: .cloud
        case .addFromClipboard, .copyItems, .copyPath: .clipboard
        case .resizeImages, .convertImages, .compressImages, .removeMetadata, .stitchImages, .extractText,
             .createPDF, .redactText, .setDesktopPicture: .image
        case .stitchPDFs, .protectPDF: .pdf
        case .copyTextContent: .text
        case .createZIP, .copyTo, .moveTo, .rename, .batchRename, .moveToTrash, .getInfo: .general
        case .clearShelf, .dockToEdge, .shelfSettings, .pinShelf: .shelf
        }
    }

    public var title: String {
        switch self {
        case .openWith: "Open With"
        case .showInFinder: "Show in Finder"
        case .quickLook: "Quick Look"
        case .airDrop: "AirDrop"
        case .mail: "Mail"
        case .messages: "Messages"
        case .addToPhotos: "Add to Photos"
        case .shareMore: "More"
        case .shortcuts: "Shortcuts"
        case .uploadStashS3: "Copy S3 Link…"
        case .uploadICloud: "Copy iCloud Link"
        case .uploadDropbox: "Copy Dropbox Link…"
        case .uploadGoogleDrive: "Copy Google Drive Link…"
        case .uploadOneDrive: "Copy OneDrive Link…"
        case .uploadImgur: "Copy Imgur Link"
        case .addFromClipboard: "Add From Clipboard"
        case .copyItems: "Copy"
        case .copyPath: "Copy Path"
        case .resizeImages: "Resize…"
        case .convertImages: "Convert Format…"
        case .compressImages: "Compress…"
        case .removeMetadata: "Remove Metadata"
        case .stitchImages: "Stitch…"
        case .extractText: "Extract Text"
        case .createPDF: "Create PDF…"
        case .redactText: "Redact Text…"
        case .setDesktopPicture: "Set Desktop Picture"
        case .stitchPDFs: "Stitch PDFs…"
        case .protectPDF: "Protect with Password…"
        case .copyTextContent: "Copy Text Content"
        case .createZIP: "Create ZIP Archive…"
        case .copyTo: "Copy to…"
        case .moveTo: "Move to…"
        case .rename: "Rename…"
        case .batchRename: "Batch Rename…"
        case .moveToTrash: "Move to Trash"
        case .getInfo: "Get Info"
        case .clearShelf: "Clear Shelf"
        case .dockToEdge: "Dock to Edge"
        case .shelfSettings: "Customize"
        case .pinShelf: "Pin Shelf"
        }
    }

    /// SF Symbol for menus, the Command Bar and Instant Actions.
    public var symbol: String {
        switch self {
        case .openWith: "arrow.up.forward.app"
        case .showInFinder: "folder"
        case .quickLook: "eye"
        case .airDrop: "airplayaudio"
        case .mail: "envelope"
        case .messages: "message"
        case .addToPhotos: "photo.on.rectangle"
        case .shareMore: "ellipsis"
        case .shortcuts: "square.2.layers.3d"
        case .uploadStashS3: "externaldrive.badge.icloud"
        case .uploadICloud: "icloud.and.arrow.up"
        case .uploadDropbox: "shippingbox"
        case .uploadGoogleDrive: "triangle"
        case .uploadOneDrive: "cloud"
        case .uploadImgur: "photo.badge.arrow.down"
        case .addFromClipboard: "doc.on.clipboard"
        case .copyItems: "doc.on.doc"
        case .copyPath: "link"
        case .resizeImages: "arrow.down.right.and.arrow.up.left"
        case .convertImages: "arrow.triangle.2.circlepath"
        case .compressImages: "arrow.down.to.line.compact"
        case .removeMetadata: "eye.slash"
        case .stitchImages: "rectangle.split.3x1"
        case .extractText: "text.viewfinder"
        case .createPDF: "doc.richtext"
        case .redactText: "rectangle.dashed.and.paperclip"
        case .setDesktopPicture: "menubar.dock.rectangle"
        case .stitchPDFs: "doc.on.doc.fill"
        case .protectPDF: "lock.doc"
        case .copyTextContent: "text.quote"
        case .createZIP: "doc.zipper"
        case .copyTo: "folder.badge.plus"
        case .moveTo: "folder.badge.gearshape"
        case .rename: "pencil"
        case .batchRename: "character.cursor.ibeam"
        case .moveToTrash: "trash"
        case .getInfo: "info.circle"
        case .clearShelf: "delete.left"
        case .dockToEdge: "sidebar.right"
        case .shelfSettings: "slider.horizontal.3"
        case .pinShelf: "pin"
        }
    }

    /// Which content an action applies to (G2: only relevant actions are shown).
    public func isAvailable(for items: [ShelfItem]) -> Bool {
        let hasItems = !items.isEmpty
        switch self {
        case .addFromClipboard, .shelfSettings, .pinShelf, .dockToEdge: return true
        case .clearShelf, .copyItems, .copyPath, .showInFinder, .quickLook, .createZIP, .copyTo, .moveTo,
             .moveToTrash, .getInfo, .airDrop, .mail, .messages, .shareMore, .shortcuts, .openWith,
             .uploadStashS3, .uploadICloud, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive:
            return hasItems
        case .rename: return items.count == 1
        case .batchRename: return items.count > 1
        case .addToPhotos: return hasItems && items.allSatisfy { $0.isImage || Self.isMovie($0) }
        case .uploadImgur, .resizeImages, .convertImages, .compressImages, .removeMetadata, .extractText,
             .createPDF: return hasItems && items.allSatisfy(\.isImage)
        case .stitchImages: return items.count >= 2 && items.allSatisfy(\.isImage)
        case .redactText, .setDesktopPicture: return items.count == 1 && items[0].isImage
        case .stitchPDFs: return items.count >= 2 && items.allSatisfy(\.isPDF)
        case .protectPDF: return hasItems && items.allSatisfy(\.isPDF)
        case .copyTextContent: return items.contains(where: Self.isText)
        }
    }

    /// Actions that need options first show a form inside the shelf (G9).
    public var needsInput: Bool {
        [.resizeImages, .convertImages, .compressImages, .stitchImages, .createPDF, .stitchPDFs, .protectPDF,
         .createZIP, .batchRename, .uploadStashS3, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive].contains(self)
    }

    /// Actions that create new files, whose output follows the "Show output in" setting (G10).
    public var producesFiles: Bool {
        [.resizeImages, .convertImages, .compressImages, .removeMetadata, .stitchImages, .createPDF, .redactText,
         .stitchPDFs, .protectPDF, .createZIP].contains(self)
    }

    static let textExtensions: Set<String> = ["txt", "md", "markdown", "rtf", "csv", "json", "xml", "yaml", "yml", "log",
                                               "swift", "py", "js", "ts", "html", "css", "sh", "c", "h", "m"]
    static func isText(_ item: ShelfItem) -> Bool { item.kind == .text || textExtensions.contains(item.url.pathExtension.lowercased()) }
    static func isMovie(_ item: ShelfItem) -> Bool { ["mov", "mp4", "m4v"].contains(item.url.pathExtension.lowercased()) }
}

/// Where files created by an action go (G10).
public enum OutputDestination: String, Codable, CaseIterable, Sendable {
    case revealInFinder, currentShelf, newShelf
    public var title: String {
        switch self {
        case .revealInFinder: "Reveal in Finder"
        case .currentShelf: "Show in Current Shelf"
        case .newShelf: "Show in New Shelf"
        }
    }
}
