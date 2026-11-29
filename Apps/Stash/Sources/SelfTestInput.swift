#if canImport(AppKit)
import AppKit
import DropIntake
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// Checks that need real pointer and keyboard input: scripts/ci/self-test.sh runs an input driver
/// (scripts/ci/drive.swift) that posts the events this file asks for. Skipped without `--input-driver`.
extension SelfTest {
    /// Asks the driver to perform `lines` and waits until it has.
    func drive(_ name: String, _ lines: [String]) async {
        guard let captureDir else { return }
        let file = captureDir.appending(path: "\(name).input")
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        for _ in 0..<400 where fm.fileExists(atPath: file.path) { await pause(0.05) }
    }

    func realInputScenarios() async throws {
        guard inputDriver, let screen = NSScreen.main else {
            print("SELFTEST SKIP real input (no input driver)")
            return
        }
        app.settingsStore.settings = StashSettings()
        let visible = screen.visibleFrame
        await drive("probe", ["move \(Int(visible.midX)) \(Int(visible.midY))"])
        await pause(0.2)
        let probe = NSEvent.mouseLocation
        guard abs(probe.x - visible.midX) < 2, abs(probe.y - visible.midY) < 2 else {
            check("input driver moves the pointer", false, "pointer at \(probe)")
            return
        }
        check("input driver moves the pointer", true)

        let dir = try workDir.appending(path: "real-input").creatingDirectory()
        func file(_ name: String) throws -> URL {
            let url = dir.appending(path: name)
            try Data("real input \(name)".utf8).write(to: url)
            return url
        }
        // Drags start in Finder, as they do for users: the global drag monitor only sees other apps'
        // drags (a drag that starts inside Stash is tracked by its own session).
        let sourceFolder = try dir.appending(path: "Source").creatingDirectory()
        _ = try sourceFolder.appending(path: "Shaken.txt").writing("shake me")
        guard await openFinderWindow(on: sourceFolder) != nil, let icon = await finderIcon("Shaken.txt") else {
            check("Finder icon to drag from", false)
            return
        }
        var grab = icon
        let source = DragSourceWindow(at: NSPoint(x: visible.minX + 40, y: visible.minY + 60))
        defer { source.close() }
        func shakeOpensShelf(_ label: String, flags: String = "none", shake: Int = 5) async -> ShelfWindowController? {
            let before = shelves.openShelfCount
            // Like a person: start dragging, then hold the modifier (a ⇧-click would change Finder's selection).
            await drive("\(label)-start", ["down \(Int(grab.x)) \(Int(grab.y))", "drag \(Int(grab.x + 60)) \(Int(grab.y + 10))", "flags \(flags)",
                                          "drag \(Int(grab.x + 140)) \(Int(grab.y + 20))", "sleep 150", "shake \(shake)", "sleep 400"])
            for _ in 0..<30 where shelves.openShelfCount == before { await pause(0.1) }
            return shelves.openShelfCount > before ? shelves.openShelves.last : nil
        }
        func drop(on window: ShelfWindowController, _ label: String) async {
            let target = window.panel.frame
            await drive(label, ["drag \(Int(target.midX)) \(Int(target.midY))", "sleep 400", "up \(Int(target.midX)) \(Int(target.midY))", "flags none", "sleep 300"])
            await pause(0.5)
        }
        func cancelDrag(_ label: String) async {
            await drive(label, ["key 53", "sleep 300", "up \(Int(grab.x)) \(Int(grab.y))", "flags none", "sleep 300"])
            await pause(0.3)
        }

        // A1 + A2 + E1: shake a real drag, the shelf opens beside the pointer, the drop lands on it
        if let shelf = await shakeOpensShelf("shake") {
            check("real shake opens a shelf", true)
            check("shelf not under the pointer", !shelf.panel.frame.contains(NSEvent.mouseLocation), "\(shelf.panel.frame) vs \(NSEvent.mouseLocation)")
            await capture("70-real-shake")
            await drop(on: shelf, "shake-drop")
            check("real drop adds the file", shelf.model.shelf.items.first?.name == "Shaken.txt", shelf.model.shelf.items.map(\.name).joined(separator: ","))
        } else {
            check("real shake opens a shelf", false)
            await cancelDrag("shake-cancel")
        }
        shelves.closeAll()

        // A5: drag onto the menu bar icon and drop. On macOS 27 Mission Control would take the drop, so
        // a shelf opens below the icon and the pointer is kept out of the menu bar; the drop lands there.
        // There the drag stops 4 pt below the icon: a real pointer moves by small steps and is moved
        // down before it reaches the menu bar, but the driver posts absolute positions and would jump in.
        func dropOnMenuBarIcon(from start: NSPoint, _ label: String, expecting name: String) async {
            guard let bar = app.menuBar.statusButton?.window?.frame else {
                check("menu bar icon on screen", false)
                return
            }
            let before = shelves.openShelfCount
            let guarded = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            var end = NSPoint(x: bar.midX, y: guarded ? bar.minY - 4 : bar.midY)
            await drive("\(label)-drag", ["down \(Int(start.x)) \(Int(start.y))", "drag \(Int(start.x + 40)) \(Int(start.y + 10))",
                                          "drag \(Int(end.x)) \(Int(end.y))", "sleep 600"])
            await capture("73-\(label)-at-menu-bar")
            if guarded {
                let opened = shelves.openShelfCount > before ? shelves.openShelves.last : nil
                check("\(label): a shelf opens below the menu bar icon", opened != nil, "shelves \(before) → \(shelves.openShelfCount)")
                check("\(label): only that one shelf opens", shelves.openShelfCount == before + 1, "shelves \(before) → \(shelves.openShelfCount)")
                check("\(label): the pointer stays out of the menu bar", NSEvent.mouseLocation.y < bar.minY, "\(NSEvent.mouseLocation) vs \(bar)")
                if let frame = opened?.panel.frame {
                    end = NSPoint(x: frame.midX, y: frame.midY)
                    await drive("\(label)-to-shelf", ["drag \(Int(end.x)) \(Int(end.y))", "sleep 400"])
                }
            }
            await drive("\(label)-drop", ["up \(Int(end.x)) \(Int(end.y))", "sleep 500"])
            let landed = { self.shelves.openShelves.contains { $0.model.shelf.items.contains { $0.name == name } } }
            for _ in 0..<30 where !landed() { await pause(0.1) }
            check("\(label): the dropped file lands on a shelf", landed(), "shelves \(before) → \(shelves.openShelfCount), icon at \(bar)")
        }
        await dropOnMenuBarIcon(from: grab, "menubar", expecting: "Shaken.txt")
        shelves.closeAll()
        await pause(1)
        if let moved = await finderIcon("Shaken.txt") { grab = moved }  // Mission Control may have moved the window

        // A4 on macOS 27: a drag towards the notch gets the same treatment as the menu bar icon. CI Macs
        // have no notch, so a stand-in notch sits at the top centre of the screen.
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27, let screen = NSScreen.main {
            let top = screen.frame.maxY, safe: CGFloat = 32
            let notch = NSRect(x: screen.frame.midX - 94, y: top - safe, width: 188, height: safe)
            app.notchFramesOverride = [notch]
            app.settingsStore.update { $0.dropToNotchEnabled = true }
            defer { app.notchFramesOverride = nil }
            let before = shelves.openShelfCount
            var end = NSPoint(x: notch.midX, y: notch.minY - 4)
            await drive("notch-drag", ["down \(Int(grab.x)) \(Int(grab.y))", "drag \(Int(grab.x + 40)) \(Int(grab.y + 10))",
                                       "drag \(Int(end.x)) \(Int(end.y))", "sleep 600"])
            await capture("74-notch-approach")
            let opened = shelves.openShelfCount > before ? shelves.openShelves.last : nil
            check("notch: a shelf opens below the notch", opened.map { $0.panel.frame.maxY <= notch.minY + 1 && abs($0.panel.frame.midX - notch.midX) < 2 } == true,
                  "\(opened?.panel.frame ?? .zero) vs \(notch)")
            check("notch: the pointer stays below the notch", NSEvent.mouseLocation.y < notch.minY, "\(NSEvent.mouseLocation)")
            if let frame = opened?.panel.frame {
                end = NSPoint(x: frame.midX, y: frame.midY)
                await drive("notch-to-shelf", ["drag \(Int(end.x)) \(Int(end.y))", "sleep 400"])
            }
            await drive("notch-drop", ["up \(Int(end.x)) \(Int(end.y))", "sleep 500"])
            let landed = { self.shelves.openShelves.contains { $0.model.shelf.items.contains { $0.name == "Shaken.txt" } } }
            for _ in 0..<30 where !landed() { await pause(0.1) }
            check("notch: the dropped file lands on the shelf", landed())
            shelves.closeAll()
            await pause(1)
            if let moved = await finderIcon("Shaken.txt") { grab = moved }
        } else {
            print("SELFTEST SKIP notch guard (macOS 27 only)")
        }

        // P1: the onboarding "Try it now" file is dragged from inside Stash: shaking it and dropping it
        // on the menu bar icon must work too.
        app.onboarding.show()
        await pause(0.6)
        if let next = await axCenter(of: "Continue", in: "io.github.richardjsun.stash") {
            // Finder is in front after the drags above; the first click only brings the window forward.
            await drive("onboarding-continue", ["click \(Int(next.x - 250)) \(Int(next.y))", "sleep 300",
                                                "click \(Int(next.x)) \(Int(next.y))", "sleep 600"])
        }
        await capture("72-onboarding-try-it")
        if let tile = await axCenter(of: "Try it now*", in: "io.github.richardjsun.stash") {
            let before = shelves.openShelfCount
            await drive("demo-shake", ["down \(Int(tile.x)) \(Int(tile.y))", "drag \(Int(tile.x + 60)) \(Int(tile.y + 10))",
                                       "drag \(Int(tile.x + 140)) \(Int(tile.y + 20))", "sleep 150", "shake 5", "sleep 400"])
            for _ in 0..<30 where shelves.openShelfCount == before { await pause(0.1) }
            check("shaking the onboarding demo file opens a shelf", shelves.openShelfCount > before)
            await drive("demo-shake-cancel", ["key 53", "sleep 300", "up \(Int(tile.x)) \(Int(tile.y))", "sleep 300"])
            shelves.closeAll()
            await dropOnMenuBarIcon(from: tile, "demo-menubar", expecting: "Welcome to Stash.txt")
        } else {
            check("onboarding demo file on screen", false)
        }
        app.onboarding.closeAll()
        shelves.closeAll()

        // A3: modifier-key activation (shake off, hold ⇧)
        if let moved = await finderIcon("Shaken.txt") { grab = moved }  // a failed menu bar drop can move Finder's window
        app.settingsStore.update { $0.shakeEnabled = false; $0.modifierActivationEnabled = true; $0.activationModifier = .shift }
        await pause(0.3)
        let modifierShelf = await shakeOpensShelf("modifier", flags: "shift", shake: 0)
        check("holding ⇧ while dragging opens a shelf", modifierShelf != nil)
        // C11: Esc cancels the drag; nothing is dropped anywhere
        await cancelDrag("modifier-cancel")
        check("Esc cancels the drag", modifierShelf?.model.shelf.items.isEmpty ?? true)
        shelves.closeAll()

        // A7: no shelf while dragging from an ignored app
        app.settingsStore.update { $0.shakeEnabled = true; $0.modifierActivationEnabled = false; $0.ignoredApplications = ["com.apple.finder"] }
        await pause(0.3)
        let ignored = await shakeOpensShelf("ignored")
        check("ignored app does not open shelves", ignored == nil)
        await cancelDrag("ignored-cancel")
        shelves.closeAll()
        app.settingsStore.update { $0.ignoredApplications = [] }

        // A8: triggers keep working after the Dock restarts
        let dock = Process()
        dock.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        dock.arguments = ["Dock"]
        try? dock.run()
        dock.waitUntilExit()
        await pause(4)
        if let moved = await finderIcon("Shaken.txt") { grab = moved }
        let afterDock = await shakeOpensShelf("after-dock")
        check("shake works after the Dock restarts", afterDock != nil)
        await cancelDrag("after-dock-cancel")
        shelves.closeAll()

        // H6 + E1: a file promise (as Mail, Photos or a browser image provides) dropped on a shelf
        source.items = .promise(name: "Promised Photo.txt", contents: Data("promised".utf8))
        let promiseShelf = shelves.showShelf(near: NSPoint(x: visible.midX, y: visible.midY))
        await pause(0.4)
        let from = source.grabPoint, to = promiseShelf.panel.frame
        await drive("promise-drop", ["down \(Int(from.x)) \(Int(from.y))", "drag \(Int(from.x + 30)) \(Int(from.y + 20))",
                                     "drag \(Int(to.midX)) \(Int(to.midY))", "sleep 400", "up \(Int(to.midX)) \(Int(to.midY))", "sleep 500"])
        for _ in 0..<40 where promiseShelf.model.shelf.items.isEmpty { await pause(0.1) }
        let promised = promiseShelf.model.shelf.items.first
        check("promised file received", promised?.name == "Promised Photo.txt" && promised.map { fm.fileExists(atPath: $0.url.path) } == true,
              promised?.name ?? "nil")
        shelves.closeAll()

        // D4: the grabber shows on hover; dragging the background moves the shelf
        let moving = shelves.showShelf(near: NSPoint(x: visible.midX, y: visible.midY))
        await pause(0.4)
        let frame = moving.panel.frame
        await drive("hover", ["move \(Int(frame.midX)) \(Int(frame.midY))", "sleep 300"])
        check("grabber shows on hover", moving.model.isHovered)
        let handle = NSPoint(x: frame.minX + 50, y: frame.maxY - 22)
        await drive("move-shelf", ["down \(Int(handle.x)) \(Int(handle.y))", "drag \(Int(handle.x + 90)) \(Int(handle.y - 40))", "sleep 200",
                                   "up \(Int(handle.x + 90)) \(Int(handle.y - 40))", "move \(Int(visible.minX + 5)) \(Int(visible.minY + 5))", "sleep 300"])
        check("dragging the background moves the shelf", abs(moving.panel.frame.minX - frame.minX - 90) < 20, "\(frame) → \(moving.panel.frame)")
        check("grabber hides when the pointer leaves", !moving.model.isHovered)
        shelves.closeAll()

        try await dragOutScenarios(visible: visible)
        await shareExtensionScenario()
    }

    /// N1: "Add to Stash" from the system Share menu runs the real extension, which hands the file
    /// to the app through stash://add.
    private func shareExtensionScenario() async {
        run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", Bundle.main.bundlePath])
        if let appex = Bundle.main.builtInPlugInsURL?.appending(path: "StashShare.appex") {
            run("/usr/bin/pluginkit", ["-a", appex.path])
        }
        run("/usr/bin/pluginkit", ["-e", "use", "-i", "io.github.richardjsun.stash.share"])
        await pause(2)
        guard let url = try? workDir.appending(path: "Shared via extension.txt").writing("shared") else { return }
        var service: NSSharingService?
        for _ in 0..<10 where service == nil {
            service = NSSharingService.sharingServices(forItems: [url]).first { $0.title.localizedCaseInsensitiveContains("Stash") }
            if service == nil { await pause(1) }
        }
        print("SELFTEST INFO share services: \(NSSharingService.sharingServices(forItems: [url]).map(\.title).joined(separator: ", "))")
        guard let service else { check("Share menu offers Add to Stash", false); return }
        check("Share menu offers Add to Stash", true)
        let before = shelves.openShelfCount
        service.perform(withItems: [url])
        for _ in 0..<60 where !shelves.openShelves.contains(where: { $0.model.shelf.items.contains { $0.url.standardizedFileURL == url.standardizedFileURL } }) {
            await pause(0.2)
        }
        check("Share extension adds the file to a shelf",
              shelves.openShelves.contains { $0.model.shelf.items.contains { $0.url.standardizedFileURL == url.standardizedFileURL } },
              "shelves \(before) → \(shelves.openShelfCount)")
        await capture("71-share-extension")
        shelves.closeAll()
    }

    // N4/N5: the runner's desktop never opens the widget gallery ("Edit Widgets…" does nothing there and
    // its hosts expose no accessibility tree), so adding widgets and controls is checked on a real Mac.
    // Registration of the extension is checked by the CI probe step (pluginkit).

    /// The centre of the first element titled `label` in apps whose bundle ID contains `app`.
    func axCenter(of label: String, in app: String) async -> NSPoint? {
        guard let dir = captureDir else { return nil }
        let out = dir.appending(path: "axframe.txt")
        try? fm.removeItem(at: out)
        await drive("axframe", ["axframe \(app) \(label) \(out.path)"])
        let v = ((try? String(contentsOf: out, encoding: .utf8)) ?? "").split(separator: " ").compactMap { Double($0) }
        guard v.count == 4, let height = NSScreen.screens.first?.frame.height else { return nil }
        return NSPoint(x: v[0] + v[2] / 2, y: height - v[1] - v[3] / 2)
    }

    @discardableResult
    func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// F1–F6: drags out of a shelf into Finder windows on the same and on another volume.
    private func dragOutScenarios(visible: NSRect) async throws {
        let base = try workDir.appending(path: "drag-out").creatingDirectory()
        let sameVolume = try base.appending(path: "Same Volume").creatingDirectory()
        guard let finder = await openFinderWindow(on: sameVolume) else {
            check("Finder window for drag-out", false, "no Finder window found")
            return
        }
        func stackPoint(_ shelf: ShelfWindowController) -> NSPoint {
            let r = shelf.stackScreenRect
            return NSPoint(x: r.midX, y: r.midY)
        }
        func dragOut(_ shelf: ShelfWindowController, to target: NSRect, flags: String, _ label: String, from: NSPoint? = nil) async {
            let start = from ?? stackPoint(shelf)
            await drive(label, ["down \(Int(start.x)) \(Int(start.y))", "drag \(Int(start.x + 20)) \(Int(start.y - 10))", "flags \(flags)",
                                "drag \(Int(target.midX)) \(Int(target.midY))", "sleep 500", "up \(Int(target.midX)) \(Int(target.midY))",
                                "flags none", "sleep 800"])
            await pause(1.0)
        }
        func freshShelf(_ names: [String]) throws -> (ShelfWindowController, [URL]) {
            let shelf = shelves.showShelf(near: NSPoint(x: visible.maxX - 220, y: visible.midY))
            let urls = try names.map { name -> URL in
                let url = base.appending(path: name)
                try Data(name.utf8).write(to: url)
                return url
            }
            shelf.add(urls.map(DropReader.fileItem(for:)), at: nil)
            return (shelf, urls)
        }

        // F2 + F4: same volume → Finder moves the file; the emptied shelf closes
        var (shelf, urls) = try freshShelf(["Moved.txt"])
        await pause(0.4)
        await dragOut(shelf, to: finder, flags: "none", "move-out")
        check("drag to a folder on the same volume moves", fm.fileExists(atPath: sameVolume.appending(path: "Moved.txt").path) && !fm.fileExists(atPath: urls[0].path))
        for _ in 0..<20 where shelves.window(for: shelf.model.shelf.id) != nil { await pause(0.2) }
        check("shelf closes after moving everything", shelves.window(for: shelf.model.shelf.id) == nil)

        // F2: ⌥ forces a copy; the shelf keeps the item
        (shelf, urls) = try freshShelf(["Copied.txt"])
        await pause(0.4)
        await dragOut(shelf, to: finder, flags: "option", "copy-out")
        check("⌥-drag copies", fm.fileExists(atPath: sameVolume.appending(path: "Copied.txt").path) && fm.fileExists(atPath: urls[0].path))
        check("shelf keeps items after a copy", shelf.model.shelf.items.count == 1)
        shelves.closeAll()

        // F5: ⇧ at the drop keeps the shelf open (Keep Open) even though the file moved
        (shelf, urls) = try freshShelf(["Kept.txt"])
        await pause(0.4)
        await dragOut(shelf, to: finder, flags: "shift", "keep-open-out")
        check("⇧ keeps the shelf open after a move", shelves.window(for: shelf.model.shelf.id) != nil && !shelf.model.shelf.items.isEmpty)
        shelves.closeAll()

        // F6 / C11: Esc during a drag out cancels it; the file stays put
        (shelf, urls) = try freshShelf(["Stays.txt"])
        await pause(0.4)
        let start = stackPoint(shelf)
        await drive("esc-out", ["down \(Int(start.x)) \(Int(start.y))", "drag \(Int(start.x - 120)) \(Int(start.y - 60))", "sleep 200",
                                "key 53", "sleep 400", "up \(Int(start.x - 120)) \(Int(start.y - 60))", "sleep 600"])
        await pause(0.5)
        check("Esc cancels a drag out", fm.fileExists(atPath: urls[0].path) && shelf.model.shelf.items.count == 1)
        shelves.closeAll()

        // E7 + F1: ⌘-click two items in the detail view and drag just the selection out
        (shelf, urls) = try freshShelf(["Sel A.txt", "Sel B.txt", "Sel C.txt"])
        shelf.showDetail(true)
        await pause(0.8)
        // Keep the expanded shelf clear of the Finder window it drops into.
        let detailFrame = shelf.panel.frame
        shelf.move(to: NSRect(origin: NSPoint(x: visible.minX + 10, y: detailFrame.minY), size: detailFrame.size))
        let farSide = NSRect(x: max(finder.maxX - 180, shelf.panel.frame.maxX + 40), y: finder.minY, width: 140, height: finder.height)
        await pause(0.4)
        if let collection = shelf.detailCollection.collectionView,
           let a = collection.item(at: IndexPath(item: 0, section: 0))?.view, let c = collection.item(at: IndexPath(item: 2, section: 0))?.view,
           let window = collection.window {
            func center(_ v: NSView) -> NSPoint { window.convertPoint(toScreen: v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil)) }
            let pa = center(a), pc = center(c)
            await drive("select", ["click \(Int(pa.x)) \(Int(pa.y))", "flags command", "click \(Int(pc.x)) \(Int(pc.y))", "flags none", "sleep 200"])
            check("⌘-click selects several items", shelf.model.selection.count == 2, "\(shelf.model.selection.count)")
            await dragOut(shelf, to: farSide, flags: "option", "selection-out", from: pa)
            let copied = ["Sel A.txt", "Sel C.txt"].filter { fm.fileExists(atPath: sameVolume.appending(path: $0).path) }
            check("dragging a selection drags only those items", copied.count == 2 && !fm.fileExists(atPath: sameVolume.appending(path: "Sel B.txt").path),
                  copied.joined(separator: ","))
        } else {
            check("detail grid cells", false)
        }
        shelves.closeAll()

        // F2 across volumes: Finder copies, the shelf keeps the item, the original stays (F7)
        if let volume = attachTestVolume(base) {
            defer { detachTestVolume(volume) }
            if let other = await openFinderWindow(on: volume) {
                (shelf, urls) = try freshShelf(["Other Volume.txt"])
                await pause(0.4)
                await dragOut(shelf, to: other, flags: "none", "volume-out")
                check("drag to another volume copies", fm.fileExists(atPath: volume.appending(path: "Other Volume.txt").path) && fm.fileExists(atPath: urls[0].path))
                check("shelf keeps items copied to another volume", shelf.model.shelf.items.count == 1)
                shelves.closeAll()
            } else {
                check("Finder window on the test volume", false)
            }
        } else {
            print("SELFTEST SKIP cross-volume drag (could not attach a disk image)")
        }
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.hide()
    }

    /// The centre of `name`'s icon in a Finder window, found through the Accessibility API.
    func finderIcon(_ name: String) async -> NSPoint? {
        guard let dir = captureDir else { return nil }
        let out = dir.appending(path: "axframe.txt")
        try? fm.removeItem(at: out)
        await drive("axframe", ["axframe com.apple.finder \(name) \(out.path)"])
        let v = ((try? String(contentsOf: out, encoding: .utf8)) ?? "").split(separator: " ").compactMap { Double($0) }
        guard v.count == 4, let height = NSScreen.screens.first?.frame.height else {
            print("SELFTEST INFO no Finder icon for \(name)")
            return nil
        }
        return NSPoint(x: v[0] + v[2] / 2, y: height - v[1] - v[3] / 2)
    }

    /// Opens `folder` in Finder and returns the new window's frame in Cocoa coordinates.
    private func openFinderWindow(on folder: URL) async -> NSRect? {
        func finderWindows() -> [NSRect] {
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
            let height = NSScreen.screens.first?.frame.height ?? 0
            return list.compactMap { info in
                guard info[kCGWindowOwnerName as String] as? String == "Finder", (info[kCGWindowLayer as String] as? Int) == 0,
                      let b = info[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) > 300 else { return nil }
                return NSRect(x: b["X"]!, y: height - b["Y"]! - b["Height"]!, width: b["Width"]!, height: b["Height"]!)
            }
        }
        let before = Set(finderWindows().map { "\($0)" })
        NSWorkspace.shared.open(folder)
        for _ in 0..<40 {
            await pause(0.2)
            if let window = finderWindows().first(where: { !before.contains("\($0)") }) {
                await pause(0.6)
                // Drop into the lower part of the window's content area, away from the toolbar.
                return NSRect(x: window.minX + 40, y: window.minY + 40, width: window.width - 80, height: window.height * 0.5)
            }
        }
        return finderWindows().first
    }

    private func attachTestVolume(_ base: URL) -> URL? {
        let image = base.appending(path: "StashTest.dmg")
        func run(_ args: [String]) -> String? {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = pipe
            p.standardError = Pipe()
            guard (try? p.run()) != nil else { return nil }
            p.waitUntilExit()
            return p.terminationStatus == 0 ? String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : nil
        }
        guard run(["create", "-size", "8m", "-fs", "HFS+", "-volname", "StashTest", "-ov", image.path]) != nil,
              let out = run(["attach", image.path, "-nobrowse", "-noverify", "-noautoopen"]),
              let line = out.split(whereSeparator: \.isNewline).last(where: { $0.contains("/Volumes/") }),
              let start = line.range(of: "/Volumes/")?.lowerBound
        else { return nil }
        let mount = String(line[start...])
        return URL(fileURLWithPath: mount.trimmingCharacters(in: .whitespaces), isDirectory: true)
    }

    private func detachTestVolume(_ volume: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = ["detach", volume.path, "-force"]
        try? p.run()
        p.waitUntilExit()
    }
}

/// A small window that starts real drag sessions with files or a file promise, like Finder or Mail.
@MainActor
final class DragSourceWindow: NSWindow {
    enum Items { case files([URL]), promise(name: String, contents: Data) }
    var items: Items = .files([]) { didSet { sourceView.items = items } }
    private let sourceView = DragSourceView()

    init(at origin: NSPoint) {
        super.init(contentRect: NSRect(origin: origin, size: NSSize(width: 120, height: 120)), styleMask: [.titled],
                   backing: .buffered, defer: false)
        title = "Drag Source"
        isReleasedWhenClosed = false
        contentView = sourceView
        orderFrontRegardless()
    }

    var grabPoint: NSPoint { NSPoint(x: frame.midX, y: frame.minY + 50) }
}

@MainActor
final class DragSourceView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var items: DragSourceWindow.Items = .files([])
    private var started = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.withAlphaComponent(0.25).setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) { started = false }

    override func mouseDragged(with event: NSEvent) {
        guard !started else { return }
        started = true
        let writers: [NSPasteboardWriting]
        switch items {
        case .files(let urls): writers = urls.map { $0 as NSURL }
        case .promise(let name, _):
            let provider = NSFilePromiseProvider(fileType: "public.plain-text", delegate: self)
            provider.userInfo = name
            writers = [provider]
        }
        let dragItems = writers.map { writer -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(NSRect(x: 30, y: 30, width: 60, height: 60), contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
            return item
        }
        beginDraggingSession(with: dragItems, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .generic]
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        provider.userInfo as? String ?? "Promised.txt"
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping (Error?) -> Void) {
        do { try Data("promised".utf8).write(to: url); completionHandler(nil) } catch { completionHandler(error) }
    }
}

extension URL {
    func writing(_ text: String) throws -> URL {
        try Data(text.utf8).write(to: self)
        return self
    }
}
#endif
