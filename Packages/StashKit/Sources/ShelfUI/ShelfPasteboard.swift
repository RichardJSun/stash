#if canImport(AppKit)
import AppKit
import StashCore

/// Pasteboard writers for dragging or copying shelf items out (F1, C7).
@MainActor
public enum ShelfPasteboard {
    /// File URL for every item; text snippets also carry their text and links their URL, so
    /// they can be dropped into text fields and browsers as well as Finder.
    public static func writer(for item: ShelfItem) -> NSPasteboardWriting {
        let pbItem = NSPasteboardItem()
        pbItem.setString(item.url.absoluteString, forType: .fileURL)
        switch item.kind {
        case .text:
            if let text = try? String(contentsOf: item.url, encoding: .utf8) { pbItem.setString(text, forType: .string) }
        case .link:
            if let target = item.linkTarget {
                pbItem.setString(target.absoluteString, forType: .URL)
                pbItem.setString(target.absoluteString, forType: .string)
            }
        case .file, .received:
            break
        }
        return pbItem
    }

    public static func write(_ items: [ShelfItem], to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map(writer(for:)))
    }
}
#endif
