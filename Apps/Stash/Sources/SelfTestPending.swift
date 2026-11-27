#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import ApplicationServices
import ServiceManagement
import CloudSharing
import CloudUpload
import DropIntake
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// Checks for checklist rows that were implemented but not yet verified in CI.
extension SelfTest {
    func pendingRowScenarios() async throws {
        app.settingsStore.settings = StashSettings()
        let dir = try workDir.appending(path: "pending").creatingDirectory()
        func file(_ name: String, _ text: String = "content") throws -> URL {
            let url = dir.appending(path: name)
            try Data(text.utf8).write(to: url)
            return url
        }
        let point = NSPoint(x: (NSScreen.main?.frame.midX ?? 600) - 150, y: (NSScreen.main?.frame.midY ?? 400) + 60)

        // A5: the status item accepts file drops, and a drop opens a shelf with the files
        let dropTypes = app.menuBar.statusButton?.subviews.flatMap(\.registeredDraggedTypes) ?? []
        check("menu bar icon registered for drops", dropTypes.contains(.fileURL), "\(dropTypes)")
        let menuFile = try file("Menu Bar Drop.txt")
        let before = shelves.openShelfCount
        let menuDrop = app.droppedOnMenuBar(FakeDraggingInfo(urls: [menuFile]), near: point)
        check("drop on menu bar icon opens a shelf", menuDrop && shelves.openShelfCount == before + 1
              && shelves.openShelves.last?.model.shelf.items.first?.url == menuFile)
        shelves.closeAll()

        // A4: notch geometry, and a drop on the notch opens a shelf just below it
        let frame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let notch = NotchDropWindow.notchRect(screenFrame: frame, safeAreaTop: 32,
                                              topLeftArea: NSRect(x: 0, y: 950, width: 662, height: 32),
                                              topRightArea: NSRect(x: 850, y: 950, width: 662, height: 32))
        check("notch rect between the menu bar areas", notch == NSRect(x: 662, y: 950, width: 188, height: 32), "\(String(describing: notch))")
        check("no notch without a safe area", NotchDropWindow.notchRect(screenFrame: frame, safeAreaTop: 0, topLeftArea: nil, topRightArea: nil) == nil)
        let visibleTop = NSScreen.main?.visibleFrame.maxY ?? 700
        let fakeNotch = NSRect(x: point.x - 90, y: visibleTop, width: 180, height: 32)
        let notchFile = try file("Notch Drop.txt")
        check("drop on notch opens a shelf", app.dropped(FakeDraggingInfo(urls: [notchFile]), belowNotch: fakeNotch))
        if let shelf = shelves.openShelves.last {
            check("notch shelf sits below the notch", shelf.panel.frame.maxY <= fakeNotch.minY && abs(shelf.panel.frame.midX - fakeNotch.midX) < 2,
                  "\(shelf.panel.frame)")
        }
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await pause(0.3)
        let notchScreens = NSScreen.screens.filter { NotchDropWindow.notchRect(on: $0) != nil }.count
        check("notch targets follow display changes", app.notchWindowCount == notchScreens, "\(app.notchWindowCount) vs \(notchScreens)")
        shelves.closeAll()

        // A9: triggers keep running after an App Intent ran
        check("drag monitor running", app.dragMonitor.isRunning)
        app.handle(.newShelf)
        await pause(0.3)
        check("drag monitor still running after an intent", app.dragMonitor.isRunning)
        shelves.closeAll()

        // D3: shelves stay above another app's Open panel
        await openPanelOrderingCheck(at: point)

        // D9: ⌥-click on × clears the shelf instead of closing it
        let shelf = shelves.showShelf(near: point)
        let files = try ["alpha.txt", "beta.txt", "gamma.txt"].map { try file($0, "text of \($0)") }
        shelf.add(files.map(DropReader.fileItem(for:)), at: nil)
        shelf.model.closeButtonClicked(optionHeld: true)
        check("⌥-click × clears", shelf.model.shelf.items.isEmpty && shelf.panel.isVisible)
        shelf.add(files.map(DropReader.fileItem(for:)), at: nil)

        // D13: per-item spinner while promised files arrive; D15: chrome dims while dragging out
        shelf.model.pendingItems = 1
        await pause(0.3)
        await capture("60-pending-items")
        shelf.model.pendingItems = 0
        shelf.model.isDraggingOut = true
        await pause(0.3)
        await capture("61-dimmed-while-dragging-out")
        shelf.model.isDraggingOut = false

        // D16 / Q4: what VoiceOver sees, read through the Accessibility API by the input driver
        if let tree = await accessibilityTree("shelf-ax") {
            let mine = tree  // only the shelf is open
            let buttons = mine.filter { $0.role == "AXButton" }
            check("shelf buttons have labels", buttons.count >= 2 && buttons.allSatisfy { !$0.label.isEmpty },
                  buttons.map(\.label).joined(separator: ","))
            check("shelf buttons have tooltips", buttons.allSatisfy { !$0.help.isEmpty }, buttons.map { "\($0.label)=\($0.help)" }.joined(separator: ","))
            check("shelf has a VoiceOver label", mine.contains { $0.label.hasPrefix("Shelf") }, mine.prefix(12).map { "\($0.role):\($0.label)" }.joined(separator: ","))
        } else {
            print("SELFTEST SKIP accessibility tree (no input driver)")
        }

        // D17: low-disk warning when files are added
        let threshold = ShelfWindowController.lowDiskThreshold
        ShelfWindowController.lowDiskThreshold = .max
        shelf.add([DropReader.fileItem(for: try file("delta.txt"))], at: nil)
        check("low-disk warning", shelf.model.statusMessage?.contains("disk") == true, shelf.model.statusMessage ?? "nil")
        ShelfWindowController.lowDiskThreshold = threshold

        // G7: Copy Text Content
        let note = try file("note.txt", "Copied words")
        shelf.add([DropReader.fileItem(for: note)], at: nil)
        app.actions.run(.copyTextContent, on: shelf, items: shelf.model.shelf.items.filter { $0.url == note })
        await pause(0.5)
        check("copy text content", NSPasteboard.general.string(forType: .string) == "Copied words",
              NSPasteboard.general.string(forType: .string) ?? "nil")

        // E7, E13, E15: selection, the Reveal tile and tooltips in the detail view
        shelf.showDetail(true)
        await pause(0.8)
        let grid = shelf.detailCollection
        if let collection = grid.collectionView {
            collection.selectAll(nil)
            await pause(0.2)
            check("select all selects every item", shelf.model.selection.count == shelf.model.shelf.items.count,
                  "\(shelf.model.selection.count) of \(shelf.model.shelf.items.count)")
            grid.menuNeedsUpdate(grid.contextMenu)
            check("selection context menu", grid.contextMenu.items.contains { $0.title == "Move to Trash" }
                  && grid.contextMenu.items.contains { $0.title == "Quick Look" })
            collection.deselectAll(nil)
            check("reveal tile at the end of the grid", collection.numberOfItems(inSection: 1) == 1
                  && collection.item(at: IndexPath(item: 0, section: 1))?.view.accessibilityLabel() == "Reveal in Finder")
            let firstTip = collection.item(at: IndexPath(item: 0, section: 0))?.view.toolTip
            check("item tooltip shows the full path", firstTip == shelf.model.shelf.items.first?.url.path, firstTip ?? "nil")
            await capture("62-reveal-tile")
        } else {
            check("detail grid exists", false)
        }

        // E11: Move to Trash from the detail view
        if let gamma = shelf.model.shelf.items.first(where: { $0.name == "gamma.txt" }) {
            shelf.moveToTrash([gamma.id])
            for _ in 0..<30 where shelf.model.item(gamma.id) != nil { await pause(0.1) }
            check("move to trash removes item and file", shelf.model.item(gamma.id) == nil && !fm.fileExists(atPath: gamma.url.path))
        }

        // F7: a reported move whose file is still in place keeps the item; real moves remove it
        if let alpha = shelf.model.shelf.items.first(where: { $0.name == "alpha.txt" }) {
            shelf.dragOutEnded([alpha.id], operation: .move)
            await pause(3.4)  // Stash waits up to 3 s for Finder to finish a move
            check("failed move keeps item and file", shelf.model.item(alpha.id) != nil && fm.fileExists(atPath: alpha.url.path))
            // Finder reports the move first and moves the file a moment later.
            let moved = try workDir.appending(path: "pending-moved").creatingDirectory().appending(path: "alpha.txt")
            shelf.dragOutEnded([alpha.id], operation: .move)
            await pause(0.5)
            try fm.moveItem(at: alpha.url, to: moved)
            await pause(0.6)
            check("move finished after the drop removes item", shelf.model.item(alpha.id) == nil)
        }
        shelf.showDetail(false)
        await pause(0.4)

        // H2: hovering an Instant Action previews it inside the shelf
        let empty = shelves.showShelf(near: NSPoint(x: point.x + 260, y: point.y))
        app.instantActions.dragStateChanged(true)
        await pause(0.3)
        app.instantActions.hover(slot: 0, under: empty)
        await pause(0.3)
        let expected = app.settingsStore.settings.instantActions.slots.first.flatMap { slot -> String? in
            if case .builtIn(let id) = slot.target { return id.title.replacingOccurrences(of: "…", with: "") }
            return nil
        }
        check("instant action previewed in shelf", empty.model.instantPreview?.title == expected, empty.model.instantPreview?.title ?? "nil")
        await capture("63-instant-preview")
        app.instantActions.hover(slot: nil, under: empty)
        app.instantActions.dragStateChanged(false)

        // J1, J2: New Clipboard Shelf and paste into a shelf (pasteboard written by Stash itself)
        shelves.closeAll()
        let clip = try file("clip.txt")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([clip as NSURL])
        app.newClipboardShelf()
        await pause(0.3)
        check("new clipboard shelf", shelves.openShelves.last?.model.shelf.items.first?.url == clip)
        let pasteTarget = shelves.showShelf(near: point)
        pasteTarget.perform(.paste)
        check("paste into shelf", pasteTarget.model.shelf.items.first?.url == clip)
        shelves.closeAll()

        // L1: reopening Stash with no shelves shows Settings
        _ = (NSApp.delegate as? AppDelegate)?.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        await pause(0.6)
        check("reopen with no shelves opens Settings", app.settingsWindow.isVisible)

        // L4: hiding the menu bar icon asks first
        app.settingsWindow.show(section: .general)
        await pause(0.4)
        app.settingsWindow.model.confirmHideMenuBarIcon = true
        await pause(0.6)
        check("hiding the menu bar icon asks first", app.settingsWindow.hasSheet && app.settingsStore.settings.showMenuBarIcon)
        await capture("64-hide-icon-alert")
        app.settingsWindow.model.confirmHideMenuBarIcon = false
        await pause(0.3)
        app.settingsWindow.close()

        // P2: launch at login registers with the system (approval may be pending on a fresh Mac)
        app.settingsWindow.model.setLaunchAtLogin(true)
        let registered = SMAppService.mainApp.status
        check("launch at login registers", registered == .enabled || registered == .requiresApproval, "\(registered.rawValue)")
        app.settingsWindow.model.setLaunchAtLogin(false)
        check("launch at login unregisters", SMAppService.mainApp.status == .notRegistered || SMAppService.mainApp.status == .notFound,
              "\(SMAppService.mainApp.status.rawValue)")

        // Q1: legible in dark appearance as well as light
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let dark = shelves.showShelf(near: point)
        dark.add(files.prefix(2).map(DropReader.fileItem(for:)), at: nil)
        dark.model.flash("Dark appearance")
        await pause(0.6)
        await capture("65-dark-appearance")
        if let path = captureDir?.appending(path: "65-dark-appearance-macos27.png").path, fm.fileExists(atPath: path) {
            print("SELFTEST INFO dark capture written")
        }
        NSApp.appearance = nil
        shelves.closeAll()

        // Q4: in-shelf forms are keyboard navigable (Tab moves focus between fields)
        let formShelf = shelves.showShelf(near: point)
        // Batch Rename needs two or more items; its form has several text fields.
        let image = try writeTestImage(dir.appending(path: "form.png"))
        let second = try writeTestImage(dir.appending(path: "form-2.png"))
        formShelf.add([image, second].map(DropReader.fileItem(for:)), at: nil)
        app.actions.run(.batchRename, on: formShelf, items: formShelf.model.shelf.items)
        await pause(0.6)
        check("batch rename form shown", formShelf.model.activeForm != nil)
        formShelf.panel.makeKey()
        await pause(0.2)
        var responders: [ObjectIdentifier] = []
        func noteResponder() {
            // Text fields share one field editor; the field it edits is its delegate.
            if let r = formShelf.panel.firstResponder {
                let field = (r as? NSTextView)?.delegate.map { $0 as AnyObject } ?? r
                responders.append(ObjectIdentifier(field))
            }
        }
        print("SELFTEST INFO focus first field: \(formShelf.focusFirstField())")
        // Like a person: click into the form first (keyboard focus follows the click), then Tab.
        if inputDriver, let field = formShelf.firstFormField, let window = field.window {
            let r = window.convertToScreen(field.convert(field.bounds, to: nil))
            await drive("form-click", ["click \(Int(r.midX)) \(Int(r.midY))", "sleep 300"])
        }
        noteResponder()
        print("SELFTEST INFO form focus: key=\(formShelf.panel.isKeyWindow) responder=\(formShelf.panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
        for i in 0..<3 {
            if inputDriver {
                await drive("tab-\(i)", ["key 48", "sleep 150"])  // a real Tab key press
            } else if let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: formShelf.panel.windowNumber, context: nil,
                                                 characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48) {
                formShelf.panel.sendEvent(tab)
            }
            await pause(0.15)
            noteResponder()
            let editing = ((formShelf.panel.firstResponder as? NSTextView)?.delegate as? NSView)
            print("SELFTEST INFO after Tab \(i): \(formShelf.panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") field=\(editing.map { "\(type(of: $0))@\(Int($0.frame.minY))" } ?? "nil")")
        }
        check("Tab moves focus through form fields", Set(responders).count >= 2, "\(Set(responders).count) distinct responders")
        formShelf.dismissForm()
        shelves.closeAll()

        await contrastScenarios(at: point)
        try await cloudProviderScenarios()
    }

    /// Q5: status messages stay readable over a white and a black backdrop (WCAG AA 4.5:1).
    func contrastScenarios(at point: NSPoint, prefix: String = "67-contrast") async {
        guard captureDir != nil, let screen = NSScreen.main else { return }
        for (name, color) in [("white", NSColor.white), ("black", NSColor.black)] {
            let backdrop = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            backdrop.backgroundColor = color
            backdrop.ignoresMouseEvents = true
            backdrop.isReleasedWhenClosed = false
            backdrop.orderFrontRegardless()
            let shelf = shelves.showShelf(near: point)
            shelf.model.flash("Link copied to the clipboard")
            await pause(0.8)
            let capture = "\(prefix)-\(name)"
            await self.capture(capture)
            let frame = shelf.panel.frame
            let band = NSRect(x: frame.midX - 70, y: frame.minY + 54, width: 140, height: 16)
            if let ratio = contrastRatio(inCapture: capture, screenRect: band, screen: screen) {
                check("status message contrast over \(name)", ratio >= 4.5, String(format: "%.2f:1", ratio))
            } else {
                print("SELFTEST INFO contrast over \(name): capture unavailable")
            }
            shelves.closeAll()
            backdrop.orderOut(nil)
        }
    }

    /// Contrast between the text and the background inside `screenRect` of a capture.
    private func contrastRatio(inCapture name: String, screenRect: NSRect, screen: NSScreen) -> Double? {
        guard let dir = captureDir,
              let file = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
                .first(where: { $0.lastPathComponent.hasPrefix(name) && $0.pathExtension == "png" }),
              let rep = NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data()) else { return nil }
        let scale = Double(rep.pixelsWide) / screen.frame.width
        let x0 = Int((screenRect.minX - screen.frame.minX) * scale), x1 = Int((screenRect.maxX - screen.frame.minX) * scale)
        let y0 = Int((screen.frame.maxY - screenRect.maxY) * scale), y1 = Int((screen.frame.maxY - screenRect.minY) * scale)
        var lums: [Double] = []
        for y in max(0, y0)..<min(rep.pixelsHigh, y1) {
            for x in max(0, x0)..<min(rep.pixelsWide, x1) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                func lin(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                lums.append(0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent))
            }
        }
        guard lums.count > 50 else { return nil }
        lums.sort()
        let background = lums[lums.count / 2]
        // The text is the tail furthest from the background; take the 2nd percentile at that end.
        let text = background > 0.5 ? lums[lums.count / 50] : lums[lums.count - 1 - lums.count / 50]
        let (hi, lo) = (max(background, text), min(background, text))
        return (hi + 0.05) / (lo + 0.05)
    }

    /// Q1: with Reduce Transparency and Increase Contrast on, shelves, messages and the Instant Actions
    /// bar stay legible (captured, and the status message contrast measured).
    func appearancePass() async -> Int32 {
        let ws = NSWorkspace.shared
        print("SELFTEST INFO reduceTransparency=\(ws.accessibilityDisplayShouldReduceTransparency) increaseContrast=\(ws.accessibilityDisplayShouldIncreaseContrast)")
        check("Reduce Transparency is on for this pass", ws.accessibilityDisplayShouldReduceTransparency)
        check("Increase Contrast is on for this pass", ws.accessibilityDisplayShouldIncreaseContrast)
        let point = NSPoint(x: (NSScreen.main?.frame.midX ?? 600) - 150, y: (NSScreen.main?.frame.midY ?? 400) + 60)
        if let files = try? makeFixtures() {
            let shelf = shelves.showShelf(near: point)
            shelf.add(files.prefix(2).map(DropReader.fileItem(for:)), at: nil)
            shelf.model.flash("Link copied to the clipboard")
            await pause(0.8)
            await capture("80-a11y-shelf")
            let empty = shelves.showShelf(near: NSPoint(x: point.x + 260, y: point.y))
            app.instantActions.dragStateChanged(true)
            await pause(0.5)
            _ = empty
            await capture("81-a11y-instant-actions")
            app.instantActions.dragStateChanged(false)
            shelves.closeAll()
        }
        await contrastScenarios(at: point, prefix: "82-a11y-contrast")
        print("SELFTEST DONE failures=\(failures)")
        return Int32(failures)
    }

    /// D3: `osascript -e 'choose file'` shows a system Open panel; the shelf must stay in front of it.
    private func openPanelOrderingCheck(at point: NSPoint) async {
        let shelf = shelves.showShelf(near: point)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "choose file with prompt \"Stash self-test\""]
        do { try process.run() } catch { check("open panel shown", false, "\(error)"); return }
        defer { process.terminate() }
        var panelIndex: Int?, shelfIndex: Int?
        for _ in 0..<50 {
            await pause(0.2)
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
            shelfIndex = list.firstIndex { ($0[kCGWindowNumber as String] as? Int) == shelf.panel.windowNumber }
            panelIndex = list.firstIndex {
                let owner = $0[kCGWindowOwnerName as String] as? String ?? ""
                let pid = $0[kCGWindowOwnerPID as String] as? Int32
                let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
                return (owner.contains("Open and Save") || pid == process.processIdentifier) && (bounds["Width"] ?? 0) > 300
            }
            if panelIndex != nil { break }
        }
        await capture("66-above-open-panel")
        guard let panelIndex else { check("open panel shown", false, "no Open panel window found"); return }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        if list.indices.contains(panelIndex) {
            print("SELFTEST INFO open panel layer \(list[panelIndex][kCGWindowLayer as String] ?? "?"), shelf level \(shelf.panel.level.rawValue)")
        }
        check("shelf stays above Open panels", (shelfIndex ?? .max) < panelIndex, "shelf \(shelfIndex.map(String.init) ?? "nil") panel \(panelIndex)")
        shelves.closeAll()
    }

    func writeTestImage(_ url: URL) throws -> URL {
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { rect in
            NSColor.systemOrange.setFill(); rect.fill(); return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: url)
        return url
    }

    /// I3–I5, I10: the full upload flows through the shelf form, against recorded API responses.
    private func cloudProviderScenarios() async throws {
        let mock = SelfTestTransport()
        app.cloud.transport = mock
        let saved: [CloudProvider: OAuthTokens?] = Dictionary(uniqueKeysWithValues: [CloudProvider.dropbox, .googleDrive, .oneDrive].map { ($0, Keychain.tokens(for: $0)) })
        defer { for (p, t) in saved { Keychain.setTokens(t, for: p) } }
        for p in [CloudProvider.dropbox, .googleDrive, .oneDrive] {
            Keychain.setTokens(OAuthTokens(accessToken: "selftest-\(p.rawValue)", expiresAt: Date().addingTimeInterval(3600)), for: p)
        }
        app.settingsStore.update {
            $0.cloud.enabled = [.dropbox, .googleDrive, .oneDrive, .s3]
            $0.cloud.dropboxClientID = "id"; $0.cloud.googleClientID = "id"; $0.cloud.oneDriveClientID = "id"
            $0.cloud.s3.provider = .compatible
            $0.cloud.s3.endpoint = "https://account.r2.cloudflarestorage.com/stash-bucket"
            $0.cloud.s3.accessKeyID = "AKIDSELFTEST"
            $0.cloud.s3.skipSheet = false
        }
        let savedSecret = Keychain.get("s3.secret")
        Keychain.set("selftest-secret", for: "s3.secret")
        defer { if let savedSecret { Keychain.set(savedSecret, for: "s3.secret") } else { Keychain.delete("s3.secret") } }

        let dir = try workDir.appending(path: "cloud-flows").creatingDirectory()
        let report = dir.appending(path: "Report.txt")
        try Data("report".utf8).write(to: report)
        let point = NSPoint(x: (NSScreen.main?.frame.midX ?? 600) - 150, y: (NSScreen.main?.frame.midY ?? 400))

        func run(_ action: ActionID, responses: [[String: Any]], values: [String: FormValue] = [:]) async -> (String?, [URLRequest]) {
            let shelf = shelves.showShelf(near: point)
            shelf.add([DropReader.fileItem(for: report)], at: nil)
            mock.responses = responses
            let start = mock.requests.count
            NSPasteboard.general.clearContents()
            app.cloud.upload(action, shelf: shelf, items: shelf.model.shelf.items)
            await pause(0.3)
            if let form = shelf.model.activeForm {
                var v = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.id, $0.initial) })
                v.merge(values) { _, new in new }
                shelf.dismissForm()
                form.onSubmit(v)
            }
            for _ in 0..<50 where NSPasteboard.general.string(forType: .string) == nil { await pause(0.1) }
            let link = NSPasteboard.general.string(forType: .string)
            shelves.close(shelf)
            return (link, Array(mock.requests.dropFirst(start)))
        }

        // I3 Dropbox: upload into Apps/Stash, shared link with password and expiry
        let (dropboxLink, dropboxRequests) = await run(.uploadDropbox,
            responses: [["path_display": "/Stash/Report.txt"], ["url": "https://www.dropbox.com/s/selftest/Report.txt"]],
            values: ["password": .text("pw"), "expiry": .choice("7")])
        check("Dropbox upload copies the shared link", dropboxLink == "https://www.dropbox.com/s/selftest/Report.txt", dropboxLink ?? "nil")
        check("Dropbox uses the content endpoint and bearer token",
              dropboxRequests.first?.url?.host() == "content.dropboxapi.com"
              && dropboxRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer selftest-dropbox")
        let linkBody = dropboxRequests.last.flatMap(\.httpBody).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let linkSettings = linkBody?["settings"] as? [String: Any]
        check("Dropbox link has password and expiry", linkSettings?["link_password"] as? String == "pw" && linkSettings?["expires"] != nil)

        // I4 Google Drive: folder, upload, public permission, email invite
        let (driveLink, driveRequests) = await run(.uploadGoogleDrive,
            responses: [["id": "folder1"], ["id": "file1"], [:], [:], ["webViewLink": "https://drive.google.com/file/d/file1/view"]],
            values: ["emails": .text("friend@example.com")])
        check("Google Drive upload copies the view link", driveLink == "https://drive.google.com/file/d/file1/view", driveLink ?? "nil")
        check("Google Drive invites by email", driveRequests.contains {
            String(decoding: $0.httpBody ?? Data(), as: UTF8.self).contains("friend@example.com")
        })

        // I5 OneDrive: small files go up in one PUT to the app folder, then an anonymous view link
        let (oneDriveLink, oneDriveRequests) = await run(.uploadOneDrive,
            responses: [["id": "item1", "parentReference": ["id": "parent1"]], ["link": ["webUrl": "https://1drv.ms/f/selftest"]]])
        check("OneDrive upload copies the link", oneDriveLink == "https://1drv.ms/f/selftest", oneDriveLink ?? "nil")
        check("OneDrive uploads into the app folder", oneDriveRequests.first.map {
            $0.httpMethod == "PUT" && ($0.url?.absoluteString.contains("/special/approot:/") ?? false)
        } == true, oneDriveRequests.first?.url?.absoluteString ?? "nil")

        // I10: the S3 upload form remembers the last access setting
        _ = await run(.uploadStashS3, responses: [[:]], values: ["acl": .choice(S3Configuration.ACL.publicRead.rawValue)])
        check("upload options remembered", app.settingsStore.settings.cloud.s3.acl == .publicRead)
        let shelf = shelves.showShelf(near: point)
        shelf.add([DropReader.fileItem(for: report)], at: nil)
        app.cloud.upload(.uploadStashS3, shelf: shelf, items: shelf.model.shelf.items)
        await pause(0.3)
        let acl = shelf.model.activeForm?.fields.first { $0.id == "acl" }?.initial
        check("upload form starts from remembered options", acl == .choice(S3Configuration.ACL.publicRead.rawValue))
        shelf.dismissForm()
        shelves.closeAll()
        app.settingsStore.update { $0.cloud = CloudSettings() }
    }
}

/// A drop that carries file URLs, for exercising drop destinations without a real drag.
@MainActor
final class FakeDraggingInfo: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(urls: [URL]) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("io.github.richardjsun.stash.fakedrag.\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(urls as [NSURL])
    }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

/// One accessibility element of this app, as the input driver's `axdump` reports it.
struct AXElement { let window: String; let role: String; let label: String; let help: String }

extension SelfTest {
    /// Asks the input driver (which has Accessibility access, like VoiceOver) to dump this app's tree.
    func accessibilityTree(_ name: String) async -> [AXElement]? {
        guard inputDriver, let captureDir else { return nil }
        let out = captureDir.appending(path: "\(name).ax.txt")
        await drive(name, ["axdump \(ProcessInfo.processInfo.processIdentifier) \(out.path)"])
        guard let text = try? String(contentsOf: out, encoding: .utf8) else { return nil }
        return text.split(whereSeparator: \.isNewline).map { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) + ["", "", "", ""]
            return AXElement(window: f[0], role: f[1], label: f[2], help: f[3])
        }
    }
}
#endif
