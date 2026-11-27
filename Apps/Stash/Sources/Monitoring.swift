#if canImport(AppKit)
import AppKit
import DropIntake
import FolderWatch
import Preferences
import ShelfWindowing
import StashCore

/// Folder Monitoring, Screenshots Observation and built-in capture (K1–K5).
@MainActor
final class MonitoringController {
    unowned let app: AppController
    let monitor = FolderMonitor()
    /// Shelves reused by "Existing shelf" / "Same shelf" options, per folder and for captures.
    private var reuseShelves: [UUID: UUID] = [:]
    private var captureShelf: UUID?
    private static let captureKey = UUID(uuidString: "00000000-0000-0000-0000-00000000CA97")!

    init(app: AppController) {
        self.app = app
        monitor.onFiles = { [weak self] folder, urls in self?.detected(urls, in: folder) }
    }

    func apply(_ settings: StashSettings) {
        monitor.update(settings.watchedFolders)
    }

    private func detected(_ urls: [URL], in folder: WatchedFolder) {
        let items = urls.map(DropReader.fileItem(for:))
        if folder.copyToClipboard, let last = urls.last {
            NSPasteboard.general.clearContents()
            if let image = NSImage(contentsOf: last) { NSPasteboard.general.writeObjects([image]) } else { NSPasteboard.general.writeObjects([last as NSURL]) }
        }
        let message = folder.purpose == .screenshots ? (items.count == 1 ? "Screenshot added" : "\(items.count) screenshots added")
            : (items.count == 1 ? "New file in \(URL(fileURLWithPath: folder.path).lastPathComponent)" : "\(items.count) new files")
        if folder.newShelfPerFile {
            for item in items { show([item], reuseKey: nil, message: folder.showConfirmation ? message : nil) }
        } else {
            show(items, reuseKey: folder.showIn == .existingShelf ? folder.id : nil, message: folder.showConfirmation ? message : nil)
        }
    }

    /// Adds to the remembered shelf for `reuseKey` while it is still open, else opens a new one.
    private func show(_ items: [ShelfItem], reuseKey: UUID?, message: String?) {
        if let key = reuseKey, let id = reuseShelves[key], let shelf = app.shelves.window(for: id) {
            shelf.add(items, at: nil)
            if shelf.isDocked { shelf.undock() }
            if let message { shelf.model.flash(message) }
            return
        }
        let shelf = app.shelves.showShelf(Shelf(items: items), placement: .defaultLocation)
        if let key = reuseKey { reuseShelves[key] = shelf.model.shelf.id }
        if let message { shelf.model.flash(message) }
    }

    // MARK: Built-in capture (K5)

    func capture(_ mode: ScreenshotSettings.Mode, requestAccess: Bool = true) {
        let settings = app.settings.screenshots
        guard settings.enabled else { return }
        if requestAccess, !ScreenshotCapture.hasScreenRecordingAccess { ScreenshotCapture.requestScreenRecordingAccess() }
        Task { @MainActor in
            do {
                guard let url = try await ScreenshotCapture.capture(mode, settings: settings) else { return }
                show([DropReader.fileItem(for: url)], reuseKey: settings.showIn == .existingShelf ? Self.captureKey : nil, message: nil)
            } catch {
                NSLog("Stash: screenshot failed: \(error)")
            }
        }
    }

    /// Menu bar commands for capture modes the user added to the menu (K5).
    func menuSection(_ menu: NSMenu) {
        let s = app.settings.screenshots
        guard s.enabled, !s.menuBarModes.isEmpty else { return }
        menu.addItem(.separator())
        for mode in ScreenshotSettings.Mode.allCases where s.menuBarModes.contains(mode) {
            let item = NSMenuItem(title: mode.title, action: nil, keyEquivalent: "")
            let closure = ClosureTarget { [weak self] in self?.capture(mode) }
            item.target = closure
            item.action = #selector(ClosureTarget.run)
            item.representedObject = closure
            menu.addItem(item)
        }
    }
}

/// Keeps a closure alive as a menu item's target.
final class ClosureTarget: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func run() { body() }
}
#endif
