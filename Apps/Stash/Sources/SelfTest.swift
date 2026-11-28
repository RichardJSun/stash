#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import ApplicationServices
import CloudSharing
import CloudUpload
import DropIntake
import FolderWatch
import PDFKit
import Quartz
import ShelfUI
import Preferences
import ShelfWindowing
import StashCore

/// In-process integration test of the real shelf code, run on the macOS CI runners with
/// `Stash --self-test [--capture-dir DIR]`. Each check prints PASS/FAIL; the exit code is the
/// number of failures. Real mouse-driven drags need input-event privileges CI doesn't have, so drops
/// go through the same `receive(_:at:)` path the drag destination uses.
@MainActor
final class SelfTest {
    let app: AppController
    var shelves: ShelfController { app.shelves }
    var failures = 0
    let fm = FileManager.default
    let workDir: URL
    let captureDir: URL?
    /// scripts/ci/self-test.sh can post real input for us (`--input-driver`).
    var inputDriver = false

    init(app: AppController, captureDir: URL?) {
        self.app = app
        self.captureDir = captureDir
        workDir = fm.temporaryDirectory.appending(path: "stash-selftest-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    func check(_ name: String, _ condition: @autoclosure () -> Bool, _ detail: @autoclosure () -> String = "") {
        if condition() {
            print("SELFTEST PASS \(name)")
        } else {
            failures += 1
            print("SELFTEST FAIL \(name) \(detail())")
        }
    }

    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Signals the capture script and waits for it to take a screenshot.
    func capture(_ name: String) async {
        guard let captureDir else { return }
        let marker = captureDir.appending(path: "\(name).request")
        fm.createFile(atPath: marker.path, contents: nil)
        print("SELFTEST CAPTURE \(name)")
        for _ in 0..<100 where fm.fileExists(atPath: marker.path) { await pause(0.1) }
    }

    func pasteboard(with writer: (NSPasteboard) -> Void) -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("io.github.richardjsun.stash.selftest.\(UUID().uuidString)"))
        pb.clearContents()
        writer(pb)
        return pb
    }

    func makeFixtures() throws -> [URL] {
        try fm.createDirectory(at: workDir.appending(path: "Folder/Inner"), withIntermediateDirectories: true)
        let image = NSImage(size: NSSize(width: 64, height: 48), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill(); return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let urls = [workDir.appending(path: "b-photo.png"), workDir.appending(path: "a-notes.txt"), workDir.appending(path: "Folder")]
        try png.write(to: urls[0])
        try "hello".write(to: urls[1], atomically: true, encoding: .utf8)
        try "x".write(to: workDir.appending(path: "Folder/inside.txt"), atomically: true, encoding: .utf8)
        return urls
    }

    /// Only captures shelves for an accessibility-display pass (Reduce Transparency, Increase Contrast).
    var appearanceOnly = false

    func run() async -> Int32 {
        if appearanceOnly { return await appearancePass() }
        let savedSettings = app.settingsStore.settings
        // What this runner lets an app do; decides which checks can use real input.
        print("SELFTEST INFO trust ax=\(AXIsProcessTrusted()) postEvents=\(CGPreflightPostEventAccess()) listenEvents=\(CGPreflightListenEventAccess()) screenCapture=\(CGPreflightScreenCaptureAccess())")
        do {
            try await scenarios()
            shelves.closeAll()
            try await triggersAndWindowing()
            shelves.closeAll()
            try await actionsScenarios()
            shelves.closeAll()
            try await userActionsScenarios()
            shelves.closeAll()
            try await integrationScenarios()
            shelves.closeAll()
            try await monitoringScenarios()
            shelves.closeAll()
            try await cloudScenarios()
            shelves.closeAll()
            try await settingsScenarios()
            shelves.closeAll()
            try await pendingRowScenarios()
            shelves.closeAll()
            try await realInputScenarios()
        } catch {
            check("fixtures", false, "\(error)")
        }
        shelves.closeAll()
        app.settingsStore.settings = savedSettings
        try? fm.removeItem(at: workDir)
        print("SELFTEST DONE failures=\(failures)")
        return Int32(failures)
    }

    private func scenarios() async throws {
        let fixtures = try makeFixtures()
        let point = NSPoint(x: (NSScreen.main?.frame.midX ?? 600) - 200, y: (NSScreen.main?.frame.midY ?? 400) + 100)

        // Empty shelf + panel behaviour (D1, D2)
        let shelf = shelves.showShelf(near: point)
        await pause(0.5)
        check("panel visible", shelf.panel.isVisible)
        check("panel does not activate app", !NSApp.isActive)
        check("panel joins all spaces",
              shelf.panel.collectionBehavior.contains(.canJoinAllSpaces) && shelf.panel.collectionBehavior.contains(.fullScreenAuxiliary))
        check("empty title", shelf.model.shelf.title == "Drop files here")
        await capture("01-empty-shelf")

        // Drop files by reference (E1, E2)
        let filesPB = pasteboard { $0.writeObjects(fixtures as [NSURL]) }
        check("drop files accepted", shelf.receive(filesPB, at: nil))
        check("three items", shelf.model.shelf.items.count == 3, "\(shelf.model.shelf.items.map(\.name))")
        check("files kept by reference", shelf.model.shelf.items.allSatisfy { $0.kind == .file && fixtures.contains($0.url) })
        check("duplicate drop ignored", { shelf.receive(filesPB, at: nil); return shelf.model.shelf.items.count == 3 }())

        // Text, link and image data (E1)
        let textPB = pasteboard { $0.setString("Meeting notes\nsecond line", forType: .string) }
        shelf.receive(textPB, at: nil)
        let text = shelf.model.shelf.items.last
        check("text becomes a .txt file", text?.kind == .text && text?.url.pathExtension == "txt"
              && (try? String(contentsOf: text!.url, encoding: .utf8)) == "Meeting notes\nsecond line")
        let linkPB = pasteboard {
            $0.writeObjects([URL(string: "https://example.com/page")! as NSURL])
            $0.setString("Example Page", forType: NSPasteboard.PasteboardType("public.url-name"))
        }
        shelf.receive(linkPB, at: nil)
        let link = shelf.model.shelf.items.last
        check("link becomes a .webloc", link?.kind == .link && link?.name == "Example Page.webloc"
              && link?.linkTarget?.absoluteString == "https://example.com/page")
        let imagePB = pasteboard { pb in
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            pb.setData(rep.representation(using: .png, properties: [:]), forType: .png)
        }
        shelf.receive(imagePB, at: nil)
        check("image data becomes a .png", shelf.model.shelf.items.last?.url.pathExtension == "png"
              && shelf.model.shelf.items.last?.kind == .received)
        check("mixed title", shelf.model.shelf.title == "6 Items", shelf.model.shelf.title)
        await pause(1.5)  // thumbnails
        await capture("02-collapsed-stack")

        // Detail view (E5, E6, E10)
        print("SELFTEST STEP opening detail view")
        shelf.showDetail(true)
        print("SELFTEST STEP detail view opened")
        try await waitFor("detail size", timeout: 3) { shelf.panel.frame.size == ShelfMetrics.detailSize }
        await pause(0.5)
        check("detail view expands", shelf.panel.frame.size == ShelfMetrics.detailSize, "\(shelf.panel.frame.size)")
        await capture("03-detail-grid")
        shelf.model.sort(by: .name)
        check("sort by name", shelf.model.shelf.items.first?.name == "a-notes.txt", shelf.model.shelf.items.first?.name ?? "")
        shelf.model.detailLayout = .list
        await pause(0.6)
        await capture("04-detail-list")
        shelf.model.browseStack = [fixtures[2]]
        await pause(0.3)
        check("folder browsing lists contents", shelf.model.visibleItems.map(\.name) == ["Inner", "inside.txt"],
              "\(shelf.model.visibleItems.map(\.name))")
        shelf.model.browseStack = []
        shelf.showDetail(false)
        await pause(0.6)
        check("detail collapses back", shelf.panel.frame.size == ShelfMetrics.collapsedSize, "\(shelf.panel.frame.size)")

        // Rename (E9)
        let photo = shelf.model.shelf.items.first { $0.name == "b-photo.png" }!
        shelf.performRename(photo.id, to: "renamed.png")
        let renamed = workDir.appending(path: "renamed.png")
        check("rename moves the file", fm.fileExists(atPath: renamed.path) && shelf.model.item(photo.id)?.url == renamed)

        // External move and delete (E3)
        let moved = workDir.appending(path: "Folder/moved-notes.txt")
        let notes = shelf.model.shelf.items.first { $0.name == "a-notes.txt" }!
        try fm.moveItem(at: notes.url, to: moved)
        shelf.refreshMovedFiles()
        check("external move followed via bookmark",
              shelf.model.item(notes.id)?.url.standardizedFileURL.resolvingSymlinksInPath() == moved.resolvingSymlinksInPath(),
              shelf.model.item(notes.id)?.url.path ?? "removed")
        try fm.removeItem(at: renamed)
        shelf.refreshMovedFiles()
        check("externally deleted file removed", shelf.model.item(photo.id) == nil)

        // Copy (C7) writes file URLs to the general pasteboard (writing never prompts)
        shelf.copyToPasteboard([notes.id])
        let copied = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        check("copy puts file URL on pasteboard", copied?.first?.lastPathComponent == "moved-notes.txt")

        // Quick Look (E12)
        shelf.quickLook([notes.id])
        await pause(1.0)
        check("quick look opens", QLPreviewPanel.shared()?.isVisible == true)
        await capture("05-quick-look")
        QLPreviewPanel.shared()?.orderOut(nil)

        // Drag-out outcomes (F2–F5)
        let before = shelf.model.shelf.items.count
        shelf.dragOutEnded([notes.id], operation: .copy)
        check("copy out keeps item", shelf.model.shelf.items.count == before)
        shelf.dragOutEnded([], operation: [])
        check("cancelled drag keeps items", shelf.model.shelf.items.count == before)
        // A real move leaves nothing at the original path; do what Finder would before reporting it.
        let movedAway = try workDir.appending(path: "moved-away").creatingDirectory()
        func finderMove(_ ids: [UUID]) {
            for id in ids { if let item = shelf.model.item(id) { try? fm.moveItem(at: item.url, to: movedAway.appending(path: "\(UUID().uuidString)-\(item.name)")) } }
        }
        finderMove([notes.id])
        shelf.dragOutEnded([notes.id], operation: .move)
        await pause(0.3)
        check("move out removes item", shelf.model.shelf.items.count == before - 1)
        let rest = shelf.model.shelf.items.map(\.id)
        finderMove(rest)
        shelf.dragOutEnded(rest, operation: .move)
        await pause(0.3)
        check("moving everything closes shelf", shelves.openShelfCount == 0)

        // Clear via ⌥-close and multiple shelves (D8, D9)
        let one = shelves.showShelf(near: point)
        let two = shelves.showShelf(near: NSPoint(x: point.x + 220, y: point.y))
        one.receive(pasteboard { $0.writeObjects([fixtures[2] as NSURL]) }, at: nil)
        check("multiple shelves", shelves.openShelfCount == 2 && two.model.shelf.items.isEmpty)
        one.clearShelf()
        check("clear keeps shelf open", one.model.shelf.items.isEmpty && one.panel.isVisible)
        shelves.closeAll()
        check("close all", shelves.openShelfCount == 0)
    }

    // MARK: Milestone 3: triggers, windowing, persistence

    private func triggersAndWindowing() async throws {
        let fixtures = try makeFixtures2()
        guard let visible = NSScreen.main?.visibleFrame else { check("screen", false); return }
        app.settingsStore.update {
            $0 = StashSettings()
            $0.defaultLocation = .topRight
            $0.distinguishByColor = true
        }
        await pause(0.2)

        // Default location (A6) and global shortcut handler (B1)
        app.perform(.newShelf)
        guard let first = shelves.openShelves.last else { check("new shelf via shortcut", false); return }
        check("new shelf via shortcut", shelves.openShelfCount == 1)
        check("default location top right", abs(first.panel.frame.maxX - (visible.maxX - 12)) < 2
              && abs(first.panel.frame.maxY - (visible.maxY - 12)) < 2, "\(first.panel.frame) in \(visible)")

        // Shake placement never covers the cursor (A2)
        let cursor = NSPoint(x: visible.midX, y: visible.midY)
        let shaken = shelves.showShelf(Shelf(), placement: .besideCursor(cursor))
        check("shake shelf beside cursor", !shaken.panel.frame.contains(cursor))

        // Colours (M6)
        check("shelves get distinct colours", first.model.shelf.colorIndex != nil
              && first.model.shelf.colorIndex != shaken.model.shelf.colorIndex)
        shaken.setColor(9)
        check("set colour", shaken.model.shelf.colorIndex == 9)
        shaken.receive(pasteboard { $0.writeObjects([fixtures[0] as NSURL]) }, at: nil)
        await pause(0.8)
        await capture("10-two-coloured-shelves")

        // Docking (D7) via shortcut, via toggle-all and by dragging past an edge
        shaken.perform(.dockRight)
        await pause(0.6)
        check("dock right", shaken.isDocked && abs(shaken.panel.frame.maxX - visible.maxX) < 1
              && shaken.panel.frame.width == ShelfGeometry.dockedSize.width, "\(shaken.panel.frame)")
        await capture("11-docked-shelf")
        shaken.undock()
        await pause(0.6)
        check("undock", !shaken.isDocked && shaken.panel.frame.size == ShelfMetrics.collapsedSize)
        shelves.toggleDockingForAll()
        await pause(0.6)
        check("toggle docking docks all", shelves.openShelves.allSatisfy(\.isDocked))
        shelves.toggleDockingForAll()
        await pause(0.6)
        check("toggle docking undocks all", shelves.openShelves.allSatisfy { !$0.isDocked })
        var offEdge = shaken.panel.frame
        offEdge.origin.x = visible.maxX - offEdge.width * 0.4
        shaken.move(to: offEdge)
        shaken.didFinishMoving(commandHeld: false)
        await pause(0.6)
        check("dragging past the edge docks", shaken.isDocked)
        shaken.undock()
        await pause(0.4)

        // Snap into place (D5)
        app.settingsStore.update { $0.snapIntoPlace = true }
        var near = shaken.panel.frame
        near.origin = NSPoint(x: visible.minX + 30, y: visible.midY)
        shaken.move(to: near)
        shaken.didFinishMoving(commandHeld: false)
        await pause(0.5)
        check("snap to edge", abs(shaken.panel.frame.minX - (visible.minX + 12)) < 1, "\(shaken.panel.frame)")
        shaken.move(to: near)
        shaken.didFinishMoving(commandHeld: true)
        await pause(0.3)
        check("⌘ skips snapping", abs(shaken.panel.frame.minX - near.minX) < 1)

        // Retraction (D6)
        app.settingsStore.update { $0.retractOnFirstDrop = true; $0.defaultLocation = .nearCursor }
        let retracting = shelves.showShelf(Shelf(), placement: .centred(NSPoint(x: visible.midX + 150, y: visible.midY + 120)))
        retracting.receive(pasteboard { $0.writeObjects([fixtures[1] as NSURL]) }, at: nil)
        await pause(0.6)
        check("retract to top-right corner", abs(retracting.panel.frame.maxX - (visible.maxX - 12)) < 2
              && abs(retracting.panel.frame.maxY - (visible.maxY - 12)) < 2, "\(retracting.panel.frame)")

        // Pinning and recent shelves (M1–M3) through the library
        retracting.setName("Project Assets")
        retracting.setPinned(true)
        check("pinned shelf recorded", app.library.library.pinned.contains { $0.id == retracting.model.shelf.id })
        let pinnedID = retracting.model.shelf.id
        shelves.close(retracting)
        check("closed pinned shelf kept", app.library.library.pinned.first?.shelf.customName == "Project Assets")
        let recentID = shaken.model.shelf.id
        shelves.close(shaken)
        check("closed shelf is recent", app.library.library.recent.first?.id == recentID)
        app.reopenLastShelf()
        check("reopen last shelf", shelves.window(for: recentID)?.model.shelf.items.count == 1)
        if let entry = app.library.library.pinned.first(where: { $0.id == pinnedID }) { app.reopen(entry.shelf) }
        check("reopen pinned shelf", shelves.window(for: pinnedID)?.model.shelf.title == "Project Assets")

        // Menu bar menu (L2)
        let menu = NSMenu()
        app.menuBar.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)
        check("menu lists pinned and recent shelves",
              titles.contains("Project Assets") && titles.contains("All Shelves") && titles.contains("New Shelf"), "\(titles)")
        check("menu has ⌥ delete alternates", menu.items.contains { $0.isAlternate && $0.title.hasPrefix("Delete") })

        // Shelf shortcuts (C) from settings
        let target = shelves.window(for: recentID)!
        target.perform(.openDetail)
        await pause(0.5)
        check("open detail shortcut", target.model.mode == .detail)
        target.perform(.openDetail)
        await pause(0.5)
        let keyW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                    context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        check("⌘W closes the shelf", target.handleKey(keyW) && shelves.window(for: recentID) == nil)

        // Select Shelf (B3)
        let a = shelves.showShelf(Shelf(), placement: .centred(NSPoint(x: visible.midX - 150, y: visible.midY)))
        _ = shelves.showShelf(Shelf(), placement: .centred(NSPoint(x: visible.midX + 150, y: visible.midY)))
        shelves.beginShelfSelection()
        await pause(0.5)
        check("select shelf numbers shelves", shelves.openShelves.compactMap(\.model.selectionNumber).sorted() == Array(1...shelves.openShelfCount))
        await capture("12-select-shelf")
        let index = shelves.openShelves.firstIndex { $0 === a }! + 1
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "\(index)", charactersIgnoringModifiers: "\(index)", isARepeat: false, keyCode: 18)!
        NSApp.keyWindow?.keyDown(with: key)
        await pause(0.4)
        check("number key focuses that shelf", a.panel.isKeyWindow && a.model.isActive, "key=\(String(describing: NSApp.keyWindow))")
        await capture("13-active-shelf")

        // open -a Stash -- files (N6)
        shelves.closeAll()
        app.openURLs([fixtures[0], fixtures[1]])
        check("open URLs makes a shelf", shelves.openShelves.first?.model.shelf.items.count == 2)
    }

    // MARK: Milestone 4: actions

    private func actionsScenarios() async throws {
        app.settingsStore.update { $0 = StashSettings(); $0.outputDestination = .currentShelf; $0.defaultLocation = .nearCursor }
        let dir = workDir.appending(path: "m4", directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        func png(_ name: String, _ w: Int, _ h: Int, _ color: NSColor) throws -> URL {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            color.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
            NSString("Stash 42").draw(at: NSPoint(x: 10, y: h / 2), withAttributes: [.font: NSFont.boldSystemFont(ofSize: CGFloat(h) / 5), .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
            let url = dir.appending(path: name)
            try rep.representation(using: .png, properties: [:])!.write(to: url)
            return url
        }
        let a = try png("alpha.png", 400, 300, .systemYellow), b = try png("beta.png", 200, 100, .systemTeal)
        let shelf = shelves.showShelf(Shelf(), placement: .defaultLocation)
        shelf.receive(pasteboard { $0.writeObjects([a, b] as [NSURL]) }, at: nil)
        let runner = app.actions

        // Menu (G1–G4)
        let menu = ActionMenu.build(for: shelf, runner: runner)
        let titles = menu.items.map(\.title)
        check("menu sections", titles.contains("Open With") && titles.contains("Copy Path") && titles.contains("All Actions")
              && titles.contains("Clear Shelf") && titles.contains("Customize"), "\(titles)")
        let all = menu.items.first { $0.title == "All Actions" }?.submenu?.items.map(\.title) ?? []
        check("image actions offered for images", all.contains("Resize…") && all.contains("Stitch…") && all.contains("Create PDF…")
              && !all.contains("Stitch PDFs…"), "\(all)")
        if #available(macOS 27.0, *) {
            check("menu icons forced visible on 27", menu.items.first { $0.title == "Copy Path" }?.preferredImageVisibility == .visible)
        }

        // Clipboard actions (writing never prompts)
        runner.run(.copyPath, on: shelf)
        check("copy path", NSPasteboard.general.string(forType: .string)?.contains("alpha.png") == true)

        // Forms (G9) and image processing (G5)
        runner.run(.resizeImages, on: shelf)
        await pause(0.7)
        check("resize shows form inside shelf", shelf.model.activeForm?.title == "Resize" && shelf.panel.frame.width == 340, "\(shelf.panel.frame)")
        await capture("20-resize-form")
        let form = shelf.model.activeForm!
        form.onSubmit(["mode": .choice("percent"), "percent": .number(50)])
        shelf.dismissForm()
        try await waitFor("resized output") { shelf.model.shelf.items.contains { $0.name.contains("200×150") } }
        let resized = shelf.model.shelf.items.first { $0.name.contains("200×150") }
        check("resize output is half size", resized.flatMap { NSImageRep(contentsOf: $0.url) }.map { $0.pixelsWide == 200 } == true)
        await capture("21-after-resize")

        let originals = shelf.model.shelf.items.filter { $0.url == a || $0.url == b }
        runner.run(.convertImages, on: shelf, items: originals)
        shelf.model.activeForm?.onSubmit(["format": .choice("public.jpeg"), "quality": .number(80)])
        shelf.dismissForm()
        try await waitFor("converted jpegs") { shelf.model.shelf.items.filter { $0.url.pathExtension == "jpeg" || $0.url.pathExtension == "jpg" }.count == 2 }
        check("convert to JPEG", true)

        runner.run(.stitchImages, on: shelf, items: originals)
        shelf.model.activeForm?.onSubmit(["direction": .choice("vertical"), "spacing": .number(0)])
        shelf.dismissForm()
        try await waitFor("stitched") { shelf.model.shelf.items.contains { $0.name.contains("stitched") } }
        let stitched = shelf.model.shelf.items.first { $0.name.contains("stitched") }.flatMap { NSImageRep(contentsOf: $0.url) }
        check("stitch vertical canvas", stitched?.pixelsWide == 400 && stitched?.pixelsHigh == 400, "\(String(describing: stitched))")

        runner.run(.createPDF, on: shelf, items: originals)
        shelf.model.activeForm?.onSubmit(["name": .text("Board")])
        shelf.dismissForm()
        try await waitFor("pdf") { shelf.model.shelf.items.contains { $0.name == "Board.pdf" } }
        let pdf = shelf.model.shelf.items.first { $0.name == "Board.pdf" }!
        check("create PDF with two pages", PDFDocument(url: pdf.url)?.pageCount == 2)

        runner.run(.protectPDF, on: shelf, items: [pdf])
        shelf.model.activeForm?.onSubmit(["password": .text("secret")])
        shelf.dismissForm()
        try await waitFor("protected") { shelf.model.shelf.items.contains { $0.name.contains("protected") } }
        let locked = shelf.model.shelf.items.first { $0.name.contains("protected") }.flatMap { PDFDocument(url: $0.url) }
        check("protect PDF", locked?.isLocked == true && locked?.unlock(withPassword: "secret") == true)

        runner.run(.createZIP, on: shelf, items: originals)
        shelf.model.activeForm?.onSubmit(["name": .text("Bundle")])
        shelf.dismissForm()
        try await waitFor("zip") { shelf.model.shelf.items.contains { $0.name == "Bundle.zip" } }
        check("create ZIP", (try? FileManager.default.attributesOfItem(atPath: dir.appending(path: "Bundle.zip").path)[.size] as? Int ?? 0) ?? 0 > 100)

        // Copy to (G8) with recent destinations (4.10)
        let dest = dir.appending(path: "Dest", directoryHint: .isDirectory)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        runner.transfer(originals, to: dest, move: false, on: shelf)
        check("copy to folder", fm.fileExists(atPath: dest.appending(path: "alpha.png").path)
              && app.settingsStore.settings.recentDestinations.first == dest.path)

        // Batch rename with counter and preview (E9)
        let copies = try FileProcessing.transfer([a, b], to: dest.appending(path: "r", directoryHint: .isDirectory).creatingDirectory(), move: false)
        let renameShelf = shelves.showShelf(Shelf(items: copies.map { DropReaderBridge.fileItem(for: $0) }), placement: .defaultLocation)
        runner.run(.batchRename, on: renameShelf)
        let preview = renameShelf.model.activeForm?.preview?(["format": .text("Trip {counter}"), "start": .number(5), "padding": .number(2)]) ?? ""
        check("batch rename preview", preview.contains("alpha.png → Trip 05.png"), preview)
        await pause(0.6)
        await capture("22-batch-rename-form")
        renameShelf.model.activeForm?.onSubmit(["format": .text("Trip {counter}"), "start": .number(5), "padding": .number(2), "find": .text(""), "replace": .text(""), "case": .choice("none")])
        renameShelf.dismissForm()
        check("batch rename applied", renameShelf.model.shelf.items.map(\.name) == ["Trip 05.png", "Trip 06.png"], "\(renameShelf.model.shelf.items.map(\.name))")

        // Command Bar ranking (G11) and Recent Actions (C10)
        let entries = CommandBar.entries(for: shelf, runner: runner).map { (id: $0.id, title: $0.title) }
        check("command bar finds zip", CommandSearch.rank(entries, query: "zip", recent: []).first == ActionID.createZIP.rawValue)
        check("recent actions recorded", app.settingsStore.settings.recentActions.top(3).first == ActionID.batchRename.rawValue)
        check("recent actions menu", ActionMenu.recentActionsMenu(for: shelf, runner: runner)?.items.count ?? 0 >= 2)
        CommandBar.show(for: shelf, runner: runner)
        await pause(0.6)
        await capture("23-command-bar")
        CommandBar.dismiss()

        // Shelf settings form (G15)
        runner.run(.shelfSettings, on: shelf)
        shelf.model.activeForm?.onSubmit(["name": .text("Renders"), "color": .choice("6"), "pinned": .bool(true), "ownSpace": .bool(false)])
        shelf.dismissForm()
        check("shelf settings form applies", shelf.model.shelf.customName == "Renders" && shelf.model.shelf.colorIndex == 6 && shelf.model.shelf.isPinned)

        // Progress state (D14)
        let progress = shelf.beginProgress("Uploading…") {}
        progress.fraction = 0.4
        await pause(0.5)
        await capture("24-progress")
        shelf.endProgress(message: "Link copied")
        await pause(0.4)
        await capture("25-status-message")
    }

    // MARK: Milestone 5: custom actions, scripts, Instant Actions

    private func userActionsScenarios() async throws {
        let dir = try workDir.appending(path: "m5", directoryHint: .isDirectory).creatingDirectory()
        let image = dir.appending(path: "photo.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try rep.representation(using: .png, properties: [:])!.write(to: image)
        let out = try dir.appending(path: "Out", directoryHint: .isDirectory).creatingDirectory()
        let script = dir.appending(path: "echo.sh")
        try "#!/bin/sh\nfor f in \"$@\"; do basename \"$f\"; done\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let failing = dir.appending(path: "fail.sh")
        try "#!/bin/sh\necho 'boom' >&2\nexit 3\n".write(to: failing, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failing.path)

        let half = CustomAction(name: "Half Size", action: .resizeImages, parameters: ["mode": "c:percent", "percent": "n:50"], showInMainMenu: true)
        let archive = CustomAction(name: "File to Out", action: .copyTo, parameters: ["folder": "f:\(out.path)"])
        let echo = CustomScript(name: "List Names", path: script.path, output: .copyToClipboard)
        let fail = CustomScript(name: "Fails", path: failing.path)
        app.settingsStore.update {
            $0 = StashSettings()
            $0.outputDestination = .currentShelf
            $0.customActions = [half, archive]
            $0.customScripts = [echo, fail]
            $0.instantActions.slots[3] = InstantActionSlot(target: .custom(archive.id), symbol: "tray.and.arrow.down.fill", colorIndex: 6)
        }
        let shelf = shelves.showShelf(Shelf(), placement: .defaultLocation)
        shelf.receive(pasteboard { $0.writeObjects([image as NSURL]) }, at: nil)

        // Custom actions (G13): in the main menu, run without a form
        let menu = ActionMenu.build(for: shelf, runner: app.actions)
        check("custom action in main menu", menu.items.contains { $0.title == "Half Size" })
        check("custom script in All Actions", menu.items.first { $0.title == "All Actions" }?.submenu?.items.contains { $0.title == "List Names" } == true)
        app.actions.run(half, on: shelf)
        check("custom action shows no form", shelf.model.activeForm == nil)
        try await waitFor("custom resize output") { shelf.model.shelf.items.contains { $0.name.contains("150×100") } }
        check("custom resize result", shelf.model.shelf.items.contains { $0.name.contains("150×100") })
        app.actions.run(archive, on: shelf, items: [shelf.model.shelf.items[0]])
        check("custom copy to preset folder", fm.fileExists(atPath: out.appending(path: "photo.png").path))

        // Custom scripts (G14): arguments, clipboard output, logs, failure message
        ScriptRunner.run(echo, on: shelf, items: [shelf.model.shelf.items[0]])
        try await waitFor("script output") { NSPasteboard.general.string(forType: .string) == "photo.png" }
        check("script output copied", NSPasteboard.general.string(forType: .string) == "photo.png")
        check("script output log written", (try? String(contentsOf: ScriptRunner.logURLs(for: echo).output, encoding: .utf8))?.contains("photo.png") == true)
        let result = await ScriptRunner.run(fail, paths: [image.path])
        check("failing script reports error", !result.succeeded && result.status == 3 && result.error.contains("boom"))
        check("error log written", (try? String(contentsOf: ScriptRunner.logURLs(for: fail).error, encoding: .utf8))?.contains("boom") == true)

        // Instant Actions (H1–H6): bolt appears under empty shelves during a drag
        let empty = shelves.showShelf(Shelf(), placement: .centred(NSPoint(x: shelf.panel.frame.midX - 260, y: shelf.panel.frame.midY)))
        app.instantActions.dragStateChanged(true)
        await pause(0.5)
        check("bolt under empty shelf", app.instantActions.isBarVisible(for: empty))
        check("no bolt under a full shelf", !app.instantActions.isBarVisible(for: shelf))
        await capture("30-instant-actions-bolt")
        app.instantActions.dragStateChanged(false)
        check("bolt hidden after drag", !app.instantActions.isBarVisible(for: empty))
        let slot = app.settingsStore.settings.instantActions.slots[3]
        try? fm.removeItem(at: out.appending(path: "photo.png"))
        app.instantActions.run(slot, items: [DropReader.fileItem(for: image)], on: empty)
        check("instant action runs on dragged items", fm.fileExists(atPath: out.appending(path: "photo.png").path) && empty.model.shelf.items.isEmpty)
    }

    // MARK: Milestone 6: integrations

    private func integrationScenarios() async throws {
        app.settingsStore.update { $0 = StashSettings(); $0.addingFilesBehavior = .newShelf }
        let dir = try workDir.appending(path: "m6", directoryHint: .isDirectory).creatingDirectory()
        let file = dir.appending(path: "shared.txt")
        try "shared".write(to: file, atomically: true, encoding: .utf8)

        // stash:// commands (N1, N4, N5, N7)
        app.openURLs([StashURL.newShelf.url])
        check("stash://new-shelf", shelves.openShelfCount == 1)
        app.openURLs([StashURL.add([file]).url])
        check("stash://add opens a shelf with the file", shelves.openShelves.last?.model.shelf.items.first?.url == file)
        app.openURLs([StashURL.addText("from the share sheet").url])
        check("stash://add-text", shelves.openShelves.last?.model.shelf.items.first?.kind == .text)
        app.openURLs([StashURL.addLink(URL(string: "https://example.org")!, title: "Example").url])
        check("stash://add-link", shelves.openShelves.last?.model.shelf.items.first?.name == "Example.webloc")
        app.openURLs([StashURL.toggleDocking.url])
        await pause(0.6)
        check("stash://toggle-docking", shelves.openShelves.allSatisfy(\.isDocked))
        app.openURLs([StashURL.closeAllShelves.url])
        check("stash://close-all", shelves.openShelfCount == 0)
        app.openURLs([StashURL.reopenLastShelf.url])
        check("stash://reopen-last", shelves.openShelfCount == 1)
        shelves.closeAll()

        // "Adding Files Behavior": add to previous shelf (N8)
        app.settingsStore.update { $0.addingFilesBehavior = .previousShelf }
        let previous = shelves.showShelf(Shelf(), placement: .defaultLocation)
        app.openURLs([file])
        check("integration adds to previous shelf", shelves.openShelfCount == 1 && previous.model.shelf.items.count == 1)
        shelves.closeAll()
        app.settingsStore.update { $0.addingFilesBehavior = .newShelf }

        // Services menu (N2)
        let servicePB = pasteboard { $0.writeObjects([file as NSURL]) }
        var error: NSString?
        app.services.addToStash(servicePB, userData: nil, error: &error)
        check("services provider adds files", error == nil && shelves.openShelves.last?.model.shelf.items.first?.url == file)

        // App Intents run in-process (N3)
        _ = try await NewShelfIntent().perform()
        check("New Empty Shelf intent", shelves.openShelfCount == 2)
        let get = try await GetFilesFromShelfIntent().perform()
        _ = get
        check("Get Files intent runs", true)
        _ = try await CloseAllShelvesIntent().perform()
        check("Close All intent", shelves.openShelfCount == 0)

        // Widget snapshot (N5)
        let json = WidgetSnapshot.directory.appending(path: "recent-shelves.json")
        check("widget snapshot written", fm.fileExists(atPath: json.path)
              && ((try? JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [Any])?.isEmpty == false))

        // N4/N5: the links exactly as the widget extension writes them (Extensions/Widgets/StashWidgets.swift).
        // Adding the controls and the widget in macOS's galleries is checked by hand; this checks what they open.
        let controlLinks: [(String, StashURL)] = [
            ("stash://new-shelf", .newShelf), ("stash://clipboard-shelf", .clipboardShelf), ("stash://reopen-last", .reopenLastShelf),
            ("stash://close-all", .closeAllShelves), ("stash://toggle-docking", .toggleDocking),
        ]
        for (link, command) in controlLinks {
            check("widget extension link \(link)", URL(string: link).flatMap(StashURL.init) == command)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("copied before the Clipboard Shelf control", forType: .string)
        app.openURLs([URL(string: "stash://clipboard-shelf")!])
        check("Clipboard Shelf control opens a shelf with the clipboard",
              shelves.openShelfCount == 1 && shelves.openShelves.last?.model.shelf.items.first?.kind == .text)
        shelves.closeAll()
        app.openURLs([StashURL.add([file]).url])
        if let closed = shelves.openShelves.last?.model.shelf.id {
            shelves.closeAll()
            let rows = (try? JSONDecoder().decode([WidgetSnapshot.Entry].self, from: Data(contentsOf: json))) ?? []
            check("Recent Shelves widget lists the closed shelf", rows.contains { $0.id == closed && $0.count == 1 }, "\(rows.count) rows")
            app.openURLs([URL(string: "stash://open-shelf?id=\(closed.uuidString)")!])
            check("a Recent Shelves row reopens that shelf with its file",
                  shelves.openShelves.contains { $0.model.shelf.id == closed && $0.model.shelf.items.first?.url == file })
            shelves.closeAll()
        } else {
            check("stash://add opens a shelf for the widget check", false)
        }

        // Bundled integrations (N7)
        check("Raycast scripts bundled", Bundle.main.url(forResource: "Raycast", withExtension: nil) != nil)
    }

    // MARK: Milestone 7: folder monitoring and screenshots

    private func monitoringScenarios() async throws {
        let downloads = try workDir.appending(path: "WatchedDownloads", directoryHint: .isDirectory).creatingDirectory()
        let shots = try workDir.appending(path: "WatchedShots", directoryHint: .isDirectory).creatingDirectory()
        var files = WatchedFolder(path: downloads.resolvingSymlinksInPath().path)
        files.rules = [FolderRule(field: .name, op: .contains, value: "invoice")]
        files.delaySeconds = 0.5
        var screenshots = WatchedFolder(path: shots.resolvingSymlinksInPath().path, purpose: .screenshots)
        screenshots.copyToClipboard = true
        app.settingsStore.update { $0 = StashSettings(); $0.watchedFolders = [files, screenshots] }
        await pause(1.0)
        check("monitors started", app.monitoring.monitor.watchedCount == 2)

        // Rules (K2) and batching (K3): two invoices arriving together share one shelf; others are ignored.
        try "a".write(to: downloads.appending(path: "invoice-1.pdf"), atomically: true, encoding: .utf8)
        try "b".write(to: downloads.appending(path: "invoice-2.pdf"), atomically: true, encoding: .utf8)
        try "c".write(to: downloads.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
        try "d".write(to: downloads.appending(path: "movie.mp4.crdownload"), atomically: true, encoding: .utf8)
        try await waitFor("watched folder shelf") { shelves.openShelfCount == 1 }
        let names = shelves.openShelves.first?.model.shelf.items.map(\.name).sorted() ?? []
        check("folder rules filter new files", names == ["invoice-1.pdf", "invoice-2.pdf"], "\(names)")
        await capture("40-watched-folder")
        shelves.closeAll()

        // Screenshots Observation (K4): only real screenshots, existing shelf reused, copied to clipboard.
        func screenshot(_ name: String) throws -> URL {
            let url = shots.appending(path: name)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            try rep.representation(using: .png, properties: [:])!.write(to: url)
            let plist = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            _ = plist.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, plist.count, 0, 0) }
            return url
        }
        _ = try screenshot("Screenshot A.png")
        try "not a screenshot".write(to: shots.appending(path: "readme.txt"), atomically: true, encoding: .utf8)
        try await waitFor("screenshot shelf") { shelves.openShelfCount == 1 }
        check("screenshot detected", shelves.openShelves.first?.model.shelf.items.map(\.name) == ["Screenshot A.png"])
        check("screenshot copied to clipboard", NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil))
        _ = try screenshot("Screenshot B.png")
        try await waitFor("second screenshot") { shelves.openShelves.first?.model.shelf.items.count == 2 }
        check("later screenshots join the existing shelf", shelves.openShelfCount == 1 && shelves.openShelves.first?.model.shelf.items.count == 2)
        shelves.closeAll()
        app.settingsStore.update { $0.watchedFolders = [] }
        await pause(0.3)
        check("monitors stopped", app.monitoring.monitor.watchedCount == 0)

        // Built-in capture (K5, B7). Without Screen Recording permission macOS still writes the image
        // (desktop only), which is enough to check the pipeline: file, format, shelf, clipboard.
        print("SELFTEST INFO screen recording access: \(ScreenshotCapture.hasScreenRecordingAccess)")
        // macOS writes nothing without Screen Recording permission, which CI cannot grant to the app, so
        // a stand-in for `screencapture` writes the image: it records the arguments Stash passes.
        let fixture = try writeTestImage(workDir.appending(path: "capture-fixture.png"))
        let argsLog = workDir.appending(path: "capture-args.txt")
        let stub = workDir.appending(path: "screencapture-stub.sh")
        try "#!/bin/sh\necho \"$@\" > '\(argsLog.path)'\nfor last; do :; done\ncp '\(fixture.path)' \"$last\"\n".write(to: stub, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        if !ScreenshotCapture.hasScreenRecordingAccess { ScreenshotCapture.toolURL = stub }
        defer { ScreenshotCapture.toolURL = URL(fileURLWithPath: "/usr/sbin/screencapture") }
        var s = ScreenshotSettings()
        s.enabled = true
        s.saveFolder = shots.path
        s.format = .jpg
        s.copyToClipboard = true
        let captured = try await ScreenshotCapture.capture(.screen, settings: s)
        check("capture entire screen", captured.map { fm.fileExists(atPath: $0.path) && $0.pathExtension == "jpg" } == true,
              captured?.path ?? "nil")
        check("capture copied to clipboard", NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil))
        if ScreenshotCapture.toolURL == stub {
            let passed = (try? String(contentsOf: argsLog, encoding: .utf8)) ?? ""
            check("capture asks screencapture for a silent JPEG of the display", passed.hasPrefix("-x -t jpg"), passed)
        }
        app.settingsStore.update {
            $0.screenshots = s
            $0.globalShortcuts[.captureScreen]?.enabled = true
        }
        check("capture shortcut registered when enabled", app.registeredShortcuts.contains(.captureScreen))
        app.monitoring.capture(.screen, requestAccess: false)  // what the shortcut runs, minus the permission prompt
        for _ in 0..<40 where shelves.openShelfCount == 0 { await pause(0.1) }
        check("capture shortcut shows the screenshot in a shelf", shelves.openShelves.last?.model.shelf.items.first?.url.pathExtension == "jpg")
        shelves.closeAll()
        check("system screenshot folder resolves", fm.fileExists(atPath: FolderMonitor.systemScreenshotFolder.path))
    }

    // MARK: Milestone 8: cloud sharing (mock network; bring-your-own storage)

    // MARK: Milestone 9: Settings, onboarding, Intelligent Shelf Naming

    private func settingsScenarios() async throws {
        app.settingsStore.settings = StashSettings()

        // stash://settings?section=… opens the window on that section (O, N4)
        guard let url = URL(string: "stash://settings?section=cloud-sharing"), let command = StashURL(url) else {
            check("settings URL parses", false); return
        }
        app.handle(command)
        await pause(0.8)
        check("settings window opens", app.settingsWindow.isVisible)
        check("settings URL selects section", app.settingsWindow.model.section == .cloud, "\(app.settingsWindow.model.section)")
        for section in SettingsSection.allCases {
            app.settingsWindow.show(section: section)
            await pause(0.4)
            await capture("settings-\(section.rawValue)")
        }
        check("all sections render", app.settingsWindow.isVisible)

        // Edits in the window write through to the store, and store changes flow back
        app.settingsWindow.model.settings.shakeSensitivity = .highest
        check("settings write through", app.settingsStore.settings.shakeSensitivity == .highest)
        app.settingsStore.update { $0.snapIntoPlace = true }
        await pause(0.2)
        check("settings window follows store", app.settingsWindow.model.settings.snapIntoPlace)
        check("settings section names", SettingsSection(urlName: "folder-monitoring") == .folders && SettingsSection(urlName: "general") == .general
              && SettingsSection(urlName: "nope") == nil)
        app.settingsWindow.close()

        // Custom action presets come from the same fields the shelf forms use (G13)
        let fields = ActionRunner.presetFields(for: .resizeImages)?.map(\.id) ?? []
        // N7: launcher integrations can be installed from Settings
        check("Alfred workflow bundled for install", Integrations.alfredWorkflow != nil)
        check("Raycast scripts bundled for install", Integrations.raycastScripts != nil)

        // P5: the string catalog compiled into six localizations
        let languages = Set(Bundle.main.localizations)
        check("six localizations bundled", ["en", "de", "nl", "zh-Hans", "it", "es"].allSatisfy(languages.contains), "\(languages.sorted())")
        func lookup(_ key: String, _ lang: String) -> String? {
            Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:))?.localizedString(forKey: key, value: nil, table: nil)
        }
        check("German strings", lookup("Shelf Activation", "de") == "Ablage öffnen", lookup("Shelf Activation", "de") ?? "nil")
        check("Chinese strings", lookup("Settings…", "zh-Hans") == "设置…", lookup("Settings…", "zh-Hans") ?? "nil")

        // P4: turning network features off disables every upload
        app.settingsStore.update { $0.onlineFeaturesEnabled = false; $0.cloud.enabled = [.imgur]; $0.cloud.imgurClientID = "x" }
        check("network opt-out disables uploads", !app.cloud.isConfigured(.uploadImgur))
        app.settingsStore.update { $0.onlineFeaturesEnabled = true }
        check("network opt-in restores uploads", app.cloud.isConfigured(.uploadImgur))
        app.settingsStore.update { $0.cloud = CloudSettings() }

        check("preset fields for custom actions", fields.contains("mode") && fields.contains("percent"), "\(fields)")
        check("no preset fields for plain actions", ActionRunner.presetFields(for: .quickLook) == nil)

        // Onboarding / Quick Start (P1) and What's New
        app.onboarding.show()
        await pause(0.6)
        check("quick start opens", app.onboarding.isVisible)
        check("quick start shows a Dock icon", NSApp.activationPolicy() == .regular)
        await capture("onboarding")
        app.menuBar.openWhatsNew?()
        await pause(0.4)
        await capture("whats-new")
        app.onboarding.closeAll()
        await pause(0.2)
        check("Dock icon goes away when onboarding closes", NSApp.activationPolicy() == .accessory)

        // Intelligent Shelf Naming (M4) with a stand-in model
        app.namer.generator = { prompt in prompt.contains("Atlas brief.txt") ? "\"Atlas Launch.\"" : nil }
        defer { app.namer.generator = nil }
        app.settingsStore.update { $0.intelligentNaming = true }
        let dir = try workDir.appending(path: "naming").creatingDirectory()
        let file = dir.appending(path: "Atlas brief.txt")
        try Data("brief".utf8).write(to: file)
        let shelf = app.newShelf()
        shelf.add([DropReader.fileItem(for: file)], at: nil)
        await pause(2.0)
        check("intelligent naming names the shelf", shelf.model.shelf.title == "Atlas Launch", shelf.model.shelf.title)
        await capture("named-shelf")
        shelf.setName("My Name")
        shelf.setGeneratedName("Other")
        check("user name wins over generated", shelf.model.shelf.title == "My Name")
        shelf.setName(nil)
        app.settingsStore.update { $0.intelligentNaming = false }
        let unnamed = app.newShelf()
        unnamed.add([DropReader.fileItem(for: file)], at: nil)
        await pause(1.6)
        check("naming off keeps default title", unnamed.model.shelf.title == "1 File", unnamed.model.shelf.title)
        print("SELFTEST INFO on-device model available: \(IntelligentNamer.isSupported)")
    }

    private func cloudScenarios() async throws {
        let mock = SelfTestTransport()
        app.cloud.transport = mock
        app.settingsStore.update {
            $0 = StashSettings()
            $0.cloud.enabled = [.s3, .imgur]
            $0.cloud.s3.provider = .compatible
            $0.cloud.s3.endpoint = "https://account.r2.cloudflarestorage.com/stash-bucket"
            $0.cloud.s3.customDomain = "files.example.com"
            $0.cloud.s3.accessKeyID = "AKIDSELFTEST"
            $0.cloud.s3.skipSheet = true
            $0.cloud.imgurClientID = "selftest-client"
        }
        let savedSecret = Keychain.get("s3.secret")
        Keychain.set("selftest-secret", for: "s3.secret")
        defer { if let savedSecret { Keychain.set(savedSecret, for: "s3.secret") } else { Keychain.delete("s3.secret") } }

        let dir = try workDir.appending(path: "m8", directoryHint: .isDirectory).creatingDirectory()
        let a = dir.appending(path: "a.png"), b = dir.appending(path: "b.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for url in [a, b] { try rep.representation(using: .png, properties: [:])!.write(to: url) }
        let shelf = shelves.showShelf(Shelf(), placement: .defaultLocation)
        shelf.receive(pasteboard { $0.writeObjects([a, b] as [NSURL]) }, at: nil)

        // Only configured services appear (I-series) and the menu offers them.
        check("configured cloud services offered", app.cloud.isConfigured(.uploadStashS3) && app.cloud.isConfigured(.uploadImgur)
              && !app.cloud.isConfigured(.uploadDropbox))
        let titles = ActionMenu.build(for: shelf, runner: app.actions).items.map(\.title)
        check("cloud actions in shelf menu", titles.contains("Copy S3 Link…") && titles.contains("Copy Imgur Link") && !titles.contains("Copy Dropbox Link…"), "\(titles)")

        // S3 / R2 upload: several files are zipped, link uses the custom domain and is copied (I6, I8).
        app.actions.run(.uploadStashS3, on: shelf)
        try await waitFor("S3 upload") { app.settingsStore.settings.cloud.history.records.count == 1 }
        let put = mock.requests.first
        check("S3 PUT is signed", put?.httpMethod == "PUT" && put?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("AWS4-HMAC-SHA256") == true
              && put?.url?.absoluteString.hasPrefix("https://account.r2.cloudflarestorage.com/stash-bucket/Stash/") == true, "\(String(describing: put?.url))")
        check("multiple files zipped for S3", put?.url?.lastPathComponent == "Archive.zip")
        let link = NSPasteboard.general.string(forType: .string) ?? ""
        check("custom-domain link copied", link.hasPrefix("https://files.example.com/Stash/") && link.hasSuffix("/Archive.zip"), link)
        await capture("50-upload-link-copied")

        // Imgur: several images become an album (I7).
        mock.responses = [
            ["data": ["deletehash": "h1", "link": "https://i.imgur.com/1.png"]],
            ["data": ["deletehash": "h2", "link": "https://i.imgur.com/2.png"]],
            ["data": ["id": "ALBUM", "deletehash": "albumhash"]],
        ]
        app.actions.run(.uploadImgur, on: shelf)
        try await waitFor("Imgur upload") { app.settingsStore.settings.cloud.history.records.count == 2 }
        check("Imgur album link", app.settingsStore.settings.cloud.history.records.first?.link.absoluteString == "https://imgur.com/a/ALBUM")

        // Recent Uploads menu and Delete & Revoke (I9).
        check("recent uploads menu", app.cloud.recentUploadsMenuItem()?.submenu?.items.count ?? 0 >= 3)
        let s3Record = app.settingsStore.settings.cloud.history.records.last!
        let before = mock.requests.count
        try await app.cloud.delete(s3Record)
        check("delete revokes S3 object", mock.requests.count == before + 1 && mock.requests.last?.httpMethod == "DELETE")
        check("deleted record removed", app.settingsStore.settings.cloud.history.records.count == 1)
        app.cloud.transport = URLSessionTransport()
    }

    func waitFor(_ what: String, timeout: Double = 15, _ condition: () -> Bool) async throws {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > timeout { check("timeout waiting for \(what)", false); return }
            await pause(0.1)
        }
    }

    func makeFixtures2() throws -> [URL] {
        let dir = workDir.appending(path: "m3", directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let urls = [dir.appending(path: "report.pdf"), dir.appending(path: "draft.md")]
        for url in urls { try "content".write(to: url, atomically: true, encoding: .utf8) }
        return urls
    }
}
#endif

#if canImport(AppKit)
extension URL {
    func creatingDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
        return self
    }
}
#endif

#if canImport(AppKit)
/// Answers every request with 200 and the next canned JSON body.
final class SelfTestTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var _responses: [[String: Any]] = []
    var requests: [URLRequest] { lock.withLock { _requests } }
    var responses: [[String: Any]] {
        get { lock.withLock { _responses } }
        set { lock.withLock { _responses = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let body: [String: Any] = lock.withLock {
            _requests.append(request)
            return _responses.isEmpty ? [:] : _responses.removeFirst()
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
