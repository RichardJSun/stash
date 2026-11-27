#if canImport(WidgetKit)
import AppIntents
import SwiftUI
import WidgetKit

// The widget extension: the Recent Shelves desktop widget (N5) and Control Center controls (N4).
// Both talk to the app through stash:// URLs; the widget reads a snapshot the app writes into the
// shared App Group container.

#if !SWIFT_PACKAGE
@main
#endif
struct StashWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecentShelvesWidget()
        NewShelfControl()
        ClipboardShelfControl()
        OpenLastShelfControl()
        CloseShelvesControl()
        DockShelvesControl()
    }
}

// MARK: - Recent Shelves widget

struct ShelfSnapshot: Codable, Identifiable {
    var id: UUID
    var title: String
    var count: Int
    var pinned: Bool
    var date: Date
    var thumbnail: String?
}

enum SnapshotStore {
    static let appGroup = "group.io.github.richardjsun.stash"

    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static func load() -> [ShelfSnapshot] {
        guard let url = directory?.appending(path: "recent-shelves.json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ShelfSnapshot].self, from: data)) ?? []
    }

    static func image(_ name: String?) -> NSImage? {
        guard let name, let url = directory?.appending(path: "Thumbnails/\(name)") else { return nil }
        return NSImage(contentsOf: url)
    }
}

struct ShelvesEntry: TimelineEntry {
    let date: Date
    let shelves: [ShelfSnapshot]
}

struct ShelvesProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShelvesEntry {
        ShelvesEntry(date: Date(), shelves: [ShelfSnapshot(id: UUID(), title: "4 Images", count: 4, pinned: false, date: Date())])
    }

    func getSnapshot(in context: Context, completion: @escaping (ShelvesEntry) -> Void) {
        completion(ShelvesEntry(date: Date(), shelves: SnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShelvesEntry>) -> Void) {
        let entry = ShelvesEntry(date: Date(), shelves: SnapshotStore.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

struct RecentShelvesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RecentShelves", provider: ShelvesProvider()) { entry in
            RecentShelvesView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Recent Shelves")
        .description("Reopen your recent and pinned shelves.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RecentShelvesView: View {
    let entry: ShelvesEntry
    @Environment(\.widgetFamily) private var family

    private var limit: Int { family == .systemSmall ? 1 : family == .systemMedium ? 3 : 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entry.shelves.isEmpty {
                Text("No recent shelves").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if family == .systemSmall, let shelf = entry.shelves.first {
                Link(destination: openURL(shelf)) { ShelfTile(shelf: shelf, large: true) }
            } else {
                Text("Recent Shelves").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                    ForEach(entry.shelves.prefix(limit)) { shelf in
                        Link(destination: openURL(shelf)) { ShelfTile(shelf: shelf, large: false) }
                    }
                }
                Spacer(minLength: 0)
            }
            if family == .systemLarge {
                Link(destination: URL(string: "stash://new-shelf")!) {
                    Label("New Shelf", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func openURL(_ shelf: ShelfSnapshot) -> URL {
        URL(string: "stash://open-shelf?id=\(shelf.id.uuidString)")!
    }
}

struct ShelfTile: View {
    let shelf: ShelfSnapshot
    let large: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let image = SnapshotStore.image(shelf.thumbnail) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "tray.full").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(width: large ? 72 : 44, height: large ? 72 : 44)
            HStack(spacing: 2) {
                if shelf.pinned { Image(systemName: "pin.fill").font(.caption2) }
                Text(shelf.title).font(.caption).lineLimit(1)
            }
            Text(shelf.date, style: .relative).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Control Center controls (N4, Dropover 5.2); each can also sit in the menu bar.

struct NewShelfControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.richardjsun.stash.new-shelf") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "stash://new-shelf")!)) {
                Label("New Shelf", systemImage: "tray")
            }
        }
        .displayName("New Shelf")
    }
}

struct ClipboardShelfControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.richardjsun.stash.clipboard-shelf") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "stash://clipboard-shelf")!)) {
                Label("Clipboard Shelf", systemImage: "doc.on.clipboard")
            }
        }
        .displayName("Clipboard Shelf")
    }
}

struct OpenLastShelfControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.richardjsun.stash.reopen-last") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "stash://reopen-last")!)) {
                Label("Open Last Shelf", systemImage: "clock.arrow.circlepath")
            }
        }
        .displayName("Open Last Shelf")
    }
}

struct CloseShelvesControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.richardjsun.stash.close-all") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "stash://close-all")!)) {
                Label("Close Shelves", systemImage: "xmark.square")
            }
        }
        .displayName("Close Shelves")
    }
}

struct DockShelvesControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.richardjsun.stash.toggle-docking") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "stash://toggle-docking")!)) {
                Label("Dock Shelves", systemImage: "sidebar.right")
            }
        }
        .displayName("Dock Shelves")
    }
}
#endif
