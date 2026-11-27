#if canImport(AppKit)
import Foundation
import StashCore

/// Persists recent and pinned shelves to Application Support (M1–M3).
@MainActor
final class LibraryStore {
    private(set) var library = ShelfLibrary()
    let url: URL
    var onChange: (() -> Void)?

    init(directory: URL = LibraryStore.defaultDirectory) {
        url = directory.appending(path: "library.json")
        if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(ShelfLibrary.self, from: data) {
            library = decoded
        }
        library.pruneMissing { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Stash", directoryHint: .isDirectory)
    }

    func update(_ change: (inout ShelfLibrary) -> Void) {
        change(&library)
        save()
        onChange?()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: url, options: .atomic)
        } catch {
            NSLog("Stash: could not save library: \(error)")
        }
    }

    /// Cached files (text, links, received images) referenced by remembered shelves.
    var referencedCacheURLs: Set<URL> {
        Set(library.entries.flatMap { $0.shelf.items.filter(\.isOwnedByStash).map(\.url) })
    }
}
#endif
