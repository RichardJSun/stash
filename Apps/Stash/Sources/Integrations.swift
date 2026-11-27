#if canImport(AppKit)
import AppIntents
import AppKit
import DropIntake
import ShelfWindowing
import StashCore

// MARK: - stash:// URLs (N1, N4, N5, N7)

extension AppController {
    func handle(_ command: StashURL) {
        switch command {
        case .newShelf: newShelf()
        case .clipboardShelf: newClipboardShelf()
        case .reopenLastShelf: reopenLastShelf()
        case .closeAllShelves: shelves.closeAll()
        case .toggleDocking: shelves.toggleDockingForAll()
        case .selectShelf: shelves.beginShelfSelection()
        case .add(let files): openURLs(files)
        case .addText(let text): if let item = try? DropReader.writeText(text) { shelves.addFromIntegration([item]) }
        case .addLink(let link, let title): if let item = try? DropReader.writeWebloc(link, title: title) { shelves.addFromIntegration([item]) }
        case .openShelf(let id):
            if let entry = library.library.entries.first(where: { $0.id == id }) { reopen(entry.shelf) }
            else if let open = shelves.window(for: id) { shelves.focus(open) }
        case .settings(let section): menuBar.openSettings?(); settingsSectionRequest?(section)
        }
    }
}

// MARK: - Services menu (N2)

/// "Add to Stash" in every app's Services menu (files and text).
@MainActor
final class ServicesProvider: NSObject {
    weak var app: AppController?

    @objc func addToStash(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let app else { return }
        let items = DropReader().read(pasteboard) { _ in }.items
        if items.isEmpty { error.pointee = "Nothing Stash can hold was selected" as NSString; return }
        app.shelves.addFromIntegration(items)
    }
}

// MARK: - Widget snapshot (N5)

/// Writes the recent/pinned shelves the desktop widget shows into the shared App Group container.
@MainActor
enum WidgetSnapshot {
    static let appGroup = "group.io.github.richardjsun.stash"

    struct Entry: Codable {
        var id: UUID
        var title: String
        var count: Int
        var pinned: Bool
        var date: Date
        var thumbnail: String?
    }

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Group Containers/\(appGroup)", directoryHint: .isDirectory)
    }

    static func write(_ library: ShelfLibrary) {
        let fm = FileManager.default
        let thumbs = directory.appending(path: "Thumbnails", directoryHint: .isDirectory)
        try? fm.createDirectory(at: thumbs, withIntermediateDirectories: true)
        var entries: [Entry] = []
        for entry in (library.pinned + library.recent).prefix(6) {
            var thumbnail: String?
            if let first = entry.shelf.items.first {
                let icon = NSWorkspace.shared.icon(forFile: first.url.path)
                icon.size = NSSize(width: 128, height: 128)
                if let tiff = icon.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    let name = "\(entry.id.uuidString).png"
                    try? png.write(to: thumbs.appending(path: name))
                    thumbnail = name
                }
            }
            entries.append(Entry(id: entry.id, title: entry.shelf.title, count: entry.shelf.items.count, pinned: entry.shelf.isPinned,
                                 date: entry.closedAt ?? entry.shelf.createdAt, thumbnail: thumbnail))
        }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: directory.appending(path: "recent-shelves.json"), options: .atomic)
        }
        // Ask WidgetKit to refresh (the widget's timeline also reloads every 15 minutes).
        reloadWidgets?()
    }

    static var reloadWidgets: (() -> Void)?
}

// MARK: - App Intents: Shortcuts and Spotlight (N3)

/// The running app, for intents executed in-process.
@MainActor
enum IntentHost {
    static weak var app: AppController?
}

struct NewShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "New Empty Shelf"
    static let description = IntentDescription("Opens a new empty Stash shelf.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHost.app?.newShelf()
        return .result()
    }
}

struct NewClipboardShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "New Clipboard Shelf"
    static let description = IntentDescription("Opens a shelf with the clipboard's contents.")

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHost.app?.newClipboardShelf()
        return .result()
    }
}

struct AddFilesToShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Files to Shelf"
    static let description = IntentDescription("Shows files in a Stash shelf, by reference (they are not copied).")

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult {
        // Files with a real location are kept by reference; data-only files are written to Stash's cache.
        var items: [ShelfItem] = []
        for file in files {
            if let url = file.fileURL, FileManager.default.fileExists(atPath: url.path) {
                items.append(DropReader.fileItem(for: url))
            } else {
                let folder = try StashCache.newFolder()
                let url = folder.appending(path: file.filename)
                try file.data.write(to: url)
                items.append(ShelfItem(kind: .received, url: url))
            }
        }
        IntentHost.app?.shelves.addFromIntegration(items)
        return .result()
    }
}

struct GetFilesFromShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Files from Visible Shelf"
    static let description = IntentDescription("Returns the files in the most recently used open shelf.")

    @MainActor
    func perform() async throws -> some ReturnsValue<[IntentFile]> {
        let shelf = IntentHost.app?.shelves.lastActiveShelf ?? IntentHost.app?.shelves.openShelves.last
        let files = (shelf?.model.shelf.items ?? []).map { IntentFile(fileURL: $0.url, filename: $0.name) }
        return .result(value: files)
    }
}

struct ReopenLastShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Last Shelf"
    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHost.app?.reopenLastShelf()
        return .result()
    }
}

struct CloseAllShelvesIntent: AppIntent {
    static let title: LocalizedStringResource = "Close All Shelves"
    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHost.app?.shelves.closeAll()
        return .result()
    }
}

/// Spotlight and Shortcuts suggestions (Dropover 5.1 "actions in Spotlight").
struct StashShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewShelfIntent(), phrases: ["New shelf in \(.applicationName)"], shortTitle: "New Shelf", systemImageName: "tray")
        AppShortcut(intent: NewClipboardShelfIntent(), phrases: ["New clipboard shelf in \(.applicationName)"],
                    shortTitle: "Clipboard Shelf", systemImageName: "doc.on.clipboard")
        AppShortcut(intent: AddFilesToShelfIntent(), phrases: ["Add files to \(.applicationName)"],
                    shortTitle: "Add Files to Shelf", systemImageName: "tray.and.arrow.down")
        AppShortcut(intent: GetFilesFromShelfIntent(), phrases: ["Get files from \(.applicationName)"],
                    shortTitle: "Get Files from Shelf", systemImageName: "tray.and.arrow.up")
        AppShortcut(intent: ReopenLastShelfIntent(), phrases: ["Open last shelf in \(.applicationName)"],
                    shortTitle: "Open Last Shelf", systemImageName: "clock.arrow.circlepath")
    }
}
#endif
