#if canImport(AppKit)
import AppKit
import DragDetection
import DropIntake
import ShelfWindowing
import StashCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let shelves = ShelfController()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        shelves.pasteboardReader = GeneralPasteboard()
        installStatusItem()
        HotKeyCenter.shared.register(.newShelf) { [weak self] in self?.newShelf() }
        if ProcessInfo.processInfo.environment["STASH_SMOKE_SHOW_SHELF"] == "1" {
            newShelf()  // CI smoke test: prove a panel can be shown
        }
        let args = CommandLine.arguments
        if args.contains("--self-test") {
            let capture = args.firstIndex(of: "--capture-dir").map { URL(fileURLWithPath: args[$0 + 1]) }
            Task { @MainActor in
                let failures = await SelfTest(shelves: shelves, captureDir: capture).run()
                exit(failures)
            }
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: "Stash")
        let menu = NSMenu()
        let newShelf = NSMenuItem(title: "New Shelf", action: #selector(newShelfFromMenu), keyEquivalent: " ")
        newShelf.keyEquivalentModifierMask = [.option, .shift]
        newShelf.target = self
        menu.addItem(newShelf)
        let closeAll = NSMenuItem(title: "Close All Shelves", action: #selector(closeAllShelves), keyEquivalent: "")
        closeAll.target = self
        menu.addItem(closeAll)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Stash", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    private func newShelf() {
        shelves.showShelf(near: NSEvent.mouseLocation)
    }

    @objc private func newShelfFromMenu() { newShelf() }
    @objc private func closeAllShelves() { shelves.closeAll() }
}
#endif
