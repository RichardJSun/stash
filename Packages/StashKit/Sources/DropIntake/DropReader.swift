#if canImport(AppKit)
import AppKit
import StashCore
import UniformTypeIdentifiers

/// macOS 27 terminates the app if `NSFilePromiseReceiver.receivePromisedFiles` runs outside
/// prepare/perform/concludeDragOperation (release notes 176048351). Every drag destination wraps its
/// perform callback in `PromiseReceptionGuard.perform`, and `DropReader` refuses to receive
/// promises anywhere else.
@MainActor
public enum PromiseReceptionGuard {
    public private(set) static var isInsideDragCallback = false

    public static func perform<T>(_ body: () -> T) -> T {
        isInsideDragCallback = true
        defer { isInsideDragCallback = false }
        return body()
    }
}

/// Where Stash keeps files it creates itself: text snippets, links, web images, promised files.
public enum StashCache {
    public static var receivedDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appending(path: "io.github.richardjsun.stash/Received", directoryHint: .isDirectory)
    }

    /// A fresh unique folder, so received files keep their original names without clashes.
    public static func newFolder() throws -> URL {
        let url = receivedDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Deletes received folders no shelf references any more.
    public static func prune(keeping urls: Set<URL>) {
        let fm = FileManager.default
        let keep = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
        guard let folders = try? fm.contentsOfDirectory(at: receivedDirectory, includingPropertiesForKeys: nil) else { return }
        for folder in folders where !keep.contains(folder.standardizedFileURL) {
            try? fm.removeItem(at: folder)
        }
    }
}

/// Carries a main-actor callback through a background queue; it is only ever invoked on the main actor.
struct UncheckedCallback<T>: @unchecked Sendable {
    let callback: @MainActor (T) -> Void
    init(_ callback: @escaping @MainActor (T) -> Void) { self.callback = callback }
}

/// Turns a drag pasteboard into shelf items (checklist E1): files and folders (by reference),
/// file promises (Photos, Mail attachments and messages, browsers), web links, images without a
/// file, and plain text.
@MainActor
public final class DropReader {
    public init() {}

    /// Types a shelf registers for.
    public static var acceptedTypes: [NSPasteboard.PasteboardType] {
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
            + [.fileURL, .URL, .string, .png, .tiff, NSPasteboard.PasteboardType(UTType.image.identifier)]
    }

    public struct Result {
        /// Items available right away.
        public var items: [ShelfItem]
        /// Number of promised files still being written; they arrive through `onPromisedItem`.
        public var pendingPromises: Int
    }

    /// Reads a drop. Call it synchronously from `performDragOperation` inside
    /// `PromiseReceptionGuard.perform`. Promised files are delivered later on the main actor.
    public func read(
        _ pasteboard: NSPasteboard,
        onPromisedItem: @escaping @MainActor (ShelfItem?) -> Void
    ) -> Result {
        // 1. Real files and folders: keep a reference.
        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if !fileURLs.isEmpty {
            return Result(items: fileURLs.map(Self.fileItem(for:)), pendingPromises: 0)
        }

        // 2. File promises (must be received inside the drag callback on macOS 27).
        let receivers = (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver]) ?? []
        if !receivers.isEmpty, PromiseReceptionGuard.isInsideDragCallback, let folder = try? StashCache.newFolder() {
            // The reader runs on `promiseQueue`, so it must be @Sendable (not main-actor isolated).
            let deliver = UncheckedCallback(onPromisedItem)
            let reader: @Sendable (URL, (any Error)?) -> Void = { url, error in
                let item = error == nil ? ShelfItem(kind: .received, url: url) : nil
                Task { @MainActor in deliver.callback(item) }
            }
            for receiver in receivers {
                receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.promiseQueue, reader: reader)
            }
            return Result(items: [], pendingPromises: receivers.count)
        }

        var items: [ShelfItem] = []
        // 3. Web links (Safari address bar, links in pages) become .webloc files.
        let webURLs = ((pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? [])
            .filter { !$0.isFileURL }
        let urlTitle = pasteboard.string(forType: NSPasteboard.PasteboardType("public.url-name"))
        let hasImageData = pasteboard.availableType(from: [.png, .tiff]) != nil
        if !webURLs.isEmpty, !hasImageData {
            for url in webURLs {
                if let item = try? Self.writeWebloc(url, title: urlTitle) { items.append(item) }
            }
            return Result(items: items, pendingPromises: 0)
        }

        // 4. Image data without a file (web images in some browsers, screenshots from apps).
        if let type = pasteboard.availableType(from: [.png, .tiff]), let data = pasteboard.data(forType: type),
           let item = try? Self.writeImage(data, suggestedName: webURLs.first?.lastPathComponent) {
            return Result(items: [item], pendingPromises: 0)
        }

        // 5. Plain text.
        if let text = pasteboard.string(forType: .string), !text.isEmpty, let item = try? Self.writeText(text) {
            items.append(item)
        }
        return Result(items: items, pendingPromises: 0)
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.name = "Stash file promises"
        return queue
    }()

    // MARK: Item factories (also used for paste and integrations)

    public static func fileItem(for url: URL) -> ShelfItem {
        ShelfItem(kind: .file, url: url, bookmark: try? url.bookmarkData())
    }

    public static func writeText(_ text: String) throws -> ShelfItem {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Text"
        let name = sanitizedFileName(String(firstLine.prefix(40)), fallback: "Text") + ".txt"
        let url = try StashCache.newFolder().appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return ShelfItem(kind: .text, url: url)
    }

    public static func writeWebloc(_ link: URL, title: String?) throws -> ShelfItem {
        let base = title.flatMap { $0.isEmpty ? nil : $0 } ?? link.host() ?? "Link"
        let url = try StashCache.newFolder().appending(path: sanitizedFileName(base, fallback: "Link") + ".webloc")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString], format: .xml, options: 0)
        try plist.write(to: url)
        return ShelfItem(kind: .link, url: url, linkTarget: link)
    }

    public static func writeImage(_ data: Data, suggestedName: String?) throws -> ShelfItem {
        guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let stem = suggestedName.map { ($0 as NSString).deletingPathExtension } ?? "Image"
        let url = try StashCache.newFolder().appending(path: sanitizedFileName(stem, fallback: "Image") + ".png")
        try png.write(to: url)
        return ShelfItem(kind: .received, url: url)
    }

    static func sanitizedFileName(_ raw: String, fallback: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }
}
#endif
