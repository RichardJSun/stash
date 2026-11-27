#if canImport(AppKit)
import ActionsCore
import AppKit
import DropIntake
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore
import UniformTypeIdentifiers

/// Runs actions on a shelf's items (G1–G12): collects options in the shelf, shows progress, puts
/// output where Settings says, records recent actions and reports results below the shelf.
@MainActor
public final class ActionRunner {
    public let settingsStore: SettingsStore
    /// Cloud uploads are provided by the CloudUpload module (milestone 8).
    public var cloudHandler: ((ActionID, ShelfWindowController, [ShelfItem]) -> Void)?
    /// Whether a cloud provider is configured (menus only show configured services, I-series).
    public var isCloudConfigured: (ActionID) -> Bool = { $0 == .uploadICloud && FileManager.default.ubiquityIdentityToken != nil }
    /// Opens the Settings window (optionally at a section).
    public var openSettings: ((String?) -> Void)?
    /// Custom actions and scripts (milestone 5) contribute extra runnable entries.
    public var extraActions: (([ShelfItem]) -> [ExtraAction])?

    public init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    /// A user-defined action shown next to the built-in ones.
    public struct ExtraAction {
        public let id: String
        public let title: String
        public let symbol: String
        public let inMainMenu: Bool
        public let run: @MainActor (ShelfWindowController, [ShelfItem]) -> Void
        public init(id: String, title: String, symbol: String, inMainMenu: Bool,
                    run: @escaping @MainActor (ShelfWindowController, [ShelfItem]) -> Void) {
            self.id = id; self.title = title; self.symbol = symbol; self.inMainMenu = inMainMenu; self.run = run
        }
    }

    /// Items an action applies to: the detail-view selection if there is one, else the whole shelf.
    public func targetItems(of shelf: ShelfWindowController) -> [ShelfItem] {
        let m = shelf.model
        if m.mode == .detail, !m.selection.isEmpty {
            return m.visibleItems.filter { m.selection.contains($0.id) }
        }
        return m.shelf.items
    }

    public func available(for items: [ShelfItem]) -> [ActionID] {
        ActionID.allCases.filter { id in
            guard id.isAvailable(for: items) else { return false }
            if id.category == .cloud { return isCloudConfigured(id) }
            return true
        }
    }

    // MARK: Running

    public func run(_ id: ActionID, on shelf: ShelfWindowController, items explicit: [ShelfItem]? = nil) {
        let items = explicit ?? targetItems(of: shelf)
        guard id.isAvailable(for: items) else { return }
        settingsStore.update { $0.recentActions.record(id.rawValue) }
        let urls = items.map(\.url)
        switch id {
        case .openWith: if let app = defaultApp(for: urls) { open(urls, with: app) }
        case .showInFinder: shelf.reveal(items.map(\.id))
        case .quickLook: shelf.quickLook(items.map(\.id))
        case .airDrop: share(urls, service: .sendViaAirDrop, shelf: shelf)
        case .mail: share(urls, service: .composeEmail, shelf: shelf)
        case .messages: share(urls, service: .composeMessage, shelf: shelf)
        case .addToPhotos: share(urls, service: .addToIPhoto, shelf: shelf)
        case .shareMore, .shortcuts: shelf.showActionMenu(from: shelf.panel.contentView!)
        case .uploadStashS3, .uploadICloud, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive, .uploadImgur:
            if let cloudHandler { cloudHandler(id, shelf, items) } else { shelf.model.flash("Set up cloud sharing in Settings") }
        case .addFromClipboard: shelf.perform(.paste)
        case .copyItems: shelf.copyToPasteboard(items.map(\.id))
        case .copyPath: copyString(urls.map(\.path).joined(separator: "\n"), on: shelf, message: urls.count == 1 ? "Path copied" : "\(urls.count) paths copied")
        case .copyTextContent: copyTextContent(items, on: shelf)
        case .resizeImages: askResize(items, on: shelf)
        case .convertImages: askConvert(items, on: shelf)
        case .compressImages: askCompress(items, on: shelf)
        case .removeMetadata: process(id, items, on: shelf, title: "Removing metadata…") { try FileProcessing.removeMetadata(urls) }
        case .stitchImages: askStitch(items, on: shelf)
        case .extractText: extractText(items, on: shelf)
        case .createPDF: askName(id, items, on: shelf, defaultName: "Images", ext: "PDF") { name in try [FileProcessing.createPDF(from: urls, name: name)] }
        case .redactText: RedactionEditor.open(items[0].url) { [weak self, weak shelf] output in
            guard let self, let shelf, let output else { return }
            self.deliver([output], from: .redactText, on: shelf)
        }
        case .setDesktopPicture: setDesktopPicture(urls[0], on: shelf)
        case .stitchPDFs: askName(id, items, on: shelf, defaultName: "Combined", ext: "PDF") { name in try [FileProcessing.stitchPDFs(urls, name: name)] }
        case .protectPDF: askPassword(items, on: shelf)
        case .createZIP: askName(id, items, on: shelf, defaultName: items.count == 1 ? items[0].url.deletingPathExtension().lastPathComponent : "Archive", ext: "ZIP") { name in
            try [FileProcessing.makeZIP(urls, name: name)]
        }
        case .copyTo: chooseFolder(for: items, move: false, on: shelf)
        case .moveTo: chooseFolder(for: items, move: true, on: shelf)
        case .rename: shelf.rename(items[0].id)
        case .batchRename: askBatchRename(items, on: shelf)
        case .moveToTrash: shelf.moveToTrash(Set(items.map(\.id)))
        case .getInfo: getInfo(urls)
        case .clearShelf: shelf.clearShelf()
        case .dockToEdge: shelf.dock()
        case .shelfSettings: askShelfSettings(shelf)
        case .pinShelf: shelf.setPinned(!shelf.model.shelf.isPinned)
        }
    }

    /// Transfers to a folder without asking (custom actions and recent destinations).
    public func transfer(_ items: [ShelfItem], to folder: URL, move: Bool, on shelf: ShelfWindowController) {
        settingsStore.update { $0.rememberDestination(folder) }
        do {
            let result = try FileProcessing.transfer(items.map(\.url), to: folder, move: move)
            if move {
                for (item, url) in zip(items, result) { shelf.model.shelf.updateURL(of: item.id, to: url, bookmark: try? url.bookmarkData()) }
            }
            shelf.model.flash("\(move ? "Moved" : "Copied") \(items.count == 1 ? "1 item" : "\(items.count) items") to \(folder.lastPathComponent)")
        } catch {
            shelf.model.flash(error.localizedDescription)
        }
    }

    // MARK: Output (G10)

    /// Puts files an action produced where "Show output in" says.
    public func deliver(_ outputs: [URL], from id: ActionID?, on shelf: ShelfWindowController, message: String? = nil) {
        guard !outputs.isEmpty else { return }
        let items = outputs.map(DropReader.fileItem(for:))
        switch settingsStore.settings.outputDestination {
        case .revealInFinder: NSWorkspace.shared.activateFileViewerSelecting(outputs)
        case .currentShelf: shelf.add(items, at: nil)
        case .newShelf:
            if let owner = shelf.owner { owner.showShelf(Shelf(items: items), placement: .frame(shelf.panel.frame.offsetBy(dx: 30, dy: -30))) }
        }
        shelf.model.flash(message ?? (outputs.count == 1 ? "Created “\(outputs[0].lastPathComponent)”" : "Created \(outputs.count) files"))
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// Runs file work off the main actor with progress in the shelf.
    func process(_ id: ActionID, _ items: [ShelfItem], on shelf: ShelfWindowController, title: String,
                 work: @escaping @Sendable () throws -> [URL]) {
        let task = Task.detached(priority: .userInitiated) { try work() }
        shelf.beginProgress(title) { task.cancel() }
        Task { @MainActor [weak self, weak shelf] in
            let result = await task.result
            guard let shelf else { return }
            shelf.endProgress()
            switch result {
            case .success(let urls): self?.deliver(urls, from: id, on: shelf)
            case .failure(let error): shelf.model.flash(error.localizedDescription)
            }
        }
    }

    // MARK: Share, open, info

    func share(_ urls: [URL], service name: NSSharingService.Name, shelf: ShelfWindowController) {
        guard let service = NSSharingService(named: name), service.canPerform(withItems: urls) else {
            shelf.model.flash("That service isn't available")
            return
        }
        service.perform(withItems: urls)
    }

    public func defaultApp(for urls: [URL]) -> URL? {
        urls.first.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// Apps that can open every item, default app first (4.9).
    public func applications(for urls: [URL]) -> [URL] {
        guard let first = urls.first else { return [] }
        var common = NSWorkspace.shared.urlsForApplications(toOpen: first)
        for url in urls.dropFirst() {
            let apps = Set(NSWorkspace.shared.urlsForApplications(toOpen: url))
            common.removeAll { !apps.contains($0) }
        }
        if let def = defaultApp(for: urls), let i = common.firstIndex(of: def) { common.insert(common.remove(at: i), at: 0) }
        var seen: Set<String> = []
        return common.filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
    }

    public func open(_ urls: [URL], with app: URL) {
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func getInfo(_ urls: [URL]) {
        // Finder's Get Info window; macOS asks once for permission to control Finder.
        let list = urls.map { "POSIX file \"\($0.path.replacingOccurrences(of: "\"", with: "\\\""))\"" }.joined(separator: ", ")
        let script = "tell application \"Finder\"\nactivate\nrepeat with f in {\(list)}\nopen information window of (f as alias)\nend repeat\nend tell"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
    }

    func copyString(_ string: String, on shelf: ShelfWindowController, message: String) {
        // Writing to the clipboard never prompts; only reading does.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        shelf.model.flash(message)
    }

    func copyTextContent(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let texts = items.filter { ActionID.copyTextContent.isAvailable(for: [$0]) }
            .compactMap { try? String(contentsOf: $0.url, encoding: .utf8) }
        copyString(texts.joined(separator: "\n\n"), on: shelf, message: "Text copied")
    }

    func extractText(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let task = Task.detached(priority: .userInitiated) { try urls.map(FileProcessing.recognizeText(in:)).joined(separator: "\n\n") }
        shelf.beginProgress("Extracting text…") { task.cancel() }
        Task { @MainActor [weak self, weak shelf] in
            let result = await task.result
            guard let shelf else { return }
            shelf.endProgress()
            switch result {
            case .success(let text): self?.copyString(text, on: shelf, message: "Text copied to the clipboard")
            case .failure(let error): shelf.model.flash(error.localizedDescription)
            }
        }
    }

    func setDesktopPicture(_ url: URL, on shelf: ShelfWindowController) {
        do {
            for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:]) }
            shelf.model.flash("Desktop picture set")
        } catch {
            shelf.model.flash(error.localizedDescription)
        }
    }

    // MARK: Forms (G9)

    /// Values a custom action supplies instead of asking (G13).
    private var preset: [String: FormValue]?

    func present(_ form: ActionForm, on shelf: ShelfWindowController) {
        if let preset {
            var values = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.id, $0.initial) })
            values.merge(preset) { _, new in new }
            self.preset = nil
            form.onSubmit(values)
        } else {
            shelf.presentForm(form)
        }
    }

    /// Runs a custom action: its built-in action with stored parameters, no form (G13).
    public func run(_ custom: CustomAction, on shelf: ShelfWindowController, items explicit: [ShelfItem]? = nil) {
        let items = explicit ?? targetItems(of: shelf)
        guard custom.action.isAvailable(for: items) else {
            shelf.model.flash("“\(custom.name)” doesn't apply to these items")
            return
        }
        let values = custom.parameters.compactMapValues { PresetValue(encoded: $0).map(Self.formValue) }
        switch custom.action {
        case .copyTo, .moveTo:
            guard let folder = values["folder"]?.url else { run(custom.action, on: shelf, items: items); return }
            settingsStore.update { $0.recentActions.record(custom.id.uuidString) }
            transfer(items, to: folder, move: custom.action == .moveTo, on: shelf)
        case .openWith:
            if let app = values["app"]?.url { open(items.map(\.url), with: app) } else { run(.openWith, on: shelf, items: items) }
        default:
            preset = values
            run(custom.action, on: shelf, items: items)
            preset = nil
        }
    }

    public static func formValue(_ p: PresetValue) -> FormValue {
        switch p {
        case .text(let s): .text(s)
        case .number(let n): .number(n)
        case .bool(let b): .bool(b)
        case .choice(let c): .choice(c)
        case .folder(let f): .folder(f.isEmpty ? nil : URL(fileURLWithPath: f))
        }
    }

    public static func presetValue(_ v: FormValue) -> PresetValue {
        switch v {
        case .text(let s): .text(s)
        case .number(let n): .number(n)
        case .bool(let b): .bool(b)
        case .choice(let c): .choice(c)
        case .folder(let u): .folder(u?.path ?? "")
        }
    }

    /// The option fields an action asks for, so Custom Actions can store presets (G13).
    public static func presetFields(for id: ActionID) -> [FormField]? {
        switch id {
        case .resizeImages:
            return [
                FormField("mode", "Resize by", .choice([("percent", "Percentage"), ("fit", "Fit Within"), ("width", "Width"), ("height", "Height")]), initial: .choice("percent")),
                FormField("percent", "Scale", .number(range: 1...400, step: 5, suffix: "%"), initial: .number(50), visibleWhen: ("mode", .choice("percent"))),
                FormField("width", "Width", .number(range: 1...20000, step: 10, suffix: "px"), initial: .number(1920), visibleWhen: ("mode", .choice("fit"))),
                FormField("height", "Height", .number(range: 1...20000, step: 10, suffix: "px"), initial: .number(1080), visibleWhen: ("mode", .choice("fit"))),
                FormField("w", "Width", .number(range: 1...20000, step: 10, suffix: "px"), initial: .number(1280), visibleWhen: ("mode", .choice("width"))),
                FormField("h", "Height", .number(range: 1...20000, step: 10, suffix: "px"), initial: .number(720), visibleWhen: ("mode", .choice("height"))),
            ]
        case .convertImages:
            let types = FileProcessing.writableImageTypes
            return [
                FormField("format", "Format", .choice(types.map { ($0.identifier, $0.preferredFilenameExtension?.uppercased() ?? $0.identifier) }),
                          initial: .choice(UTType.jpeg.identifier)),
                FormField("quality", "Quality", .number(range: 10...100, step: 5, suffix: "%"), initial: .number(85)),
            ]
        case .compressImages:
            return [
                FormField("quality", "Quality", .choice([("0.9", "High Quality"), ("0.7", "Balanced"), ("0.45", "Smallest File")]), initial: .choice("0.7")),
            ]
        case .stitchImages:
            return [
                FormField("direction", "Direction", .choice([("vertical", "Vertical"), ("horizontal", "Horizontal")]), initial: .choice("vertical")),
                FormField("spacing", "Spacing", .number(range: 0...200, step: 2, suffix: "px"), initial: .number(0)),
            ]
        case .protectPDF:
            return [
                FormField("password", "Password", .text(placeholder: "Required", secure: true), initial: .text("")),
            ]
        case .batchRename:
            return [
                FormField("format", "Format", .text(placeholder: "{name} {counter}", secure: false), initial: .text("{name} {counter}")),
                FormField("start", "Counter starts at", .number(range: 0...100_000, step: 1, suffix: ""), initial: .number(1)),
                FormField("padding", "Counter digits", .number(range: 0...8, step: 1, suffix: ""), initial: .number(0)),
                FormField("find", "Find", .text(placeholder: "Optional", secure: false), initial: .text("")),
                FormField("replace", "Replace with", .text(placeholder: "", secure: false), initial: .text("")),
                FormField("case", "Case", .choice([("none", "Unchanged"), ("lowercase", "lowercase"), ("uppercase", "UPPERCASE"), ("capitalized", "Capitalized")]),
                          initial: .choice("none")),
            ]
        case .createPDF, .stitchPDFs, .createZIP:
            return [FormField("name", "Name", .text(placeholder: "Defaults to the shelf name", secure: false), initial: .text(""))]
        case .copyTo, .moveTo:
            return [FormField("folder", "Folder", .folder, initial: .folder(nil))]
        default:
            return nil
        }
    }

    func askResize(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let form = ActionForm(title: "Resize", subtitle: Shelf.defaultTitle(for: items), primaryTitle: "Resize", fields: Self.presetFields(for: .resizeImages)!) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let mode = Self.resizeMode(from: v)
            self.process(.resizeImages, items, on: shelf, title: "Resizing…") { try FileProcessing.resize(urls, mode: mode) }
        }
        present(form, on: shelf)
    }

    public static func resizeMode(from v: [String: FormValue]) -> ImageMath.ResizeMode {
        switch v["mode"]?.string {
        case "fit": .fitWithin(width: Int(v["width"]?.double ?? 1920), height: Int(v["height"]?.double ?? 1080))
        case "width": .exactWidth(Int(v["w"]?.double ?? 1280))
        case "height": .exactHeight(Int(v["h"]?.double ?? 720))
        default: .percentage(v["percent"]?.double ?? 50)
        }
    }

    func askConvert(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let form = ActionForm(title: "Convert Format", subtitle: Shelf.defaultTitle(for: items), primaryTitle: "Convert", fields: Self.presetFields(for: .convertImages)!) { [weak self, weak shelf] v in
            guard let self, let shelf, let type = UTType(v["format"]?.string ?? "") else { return }
            let quality = (v["quality"]?.double ?? 85) / 100
            self.process(.convertImages, items, on: shelf, title: "Converting…") { try FileProcessing.convert(urls, to: type, quality: quality) }
        }
        present(form, on: shelf)
    }

    func askCompress(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let form = ActionForm(title: "Compress", subtitle: Shelf.defaultTitle(for: items), primaryTitle: "Compress", fields: Self.presetFields(for: .compressImages)!) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let quality = Double(v["quality"]?.string ?? "0.7") ?? 0.7
            self.process(.compressImages, items, on: shelf, title: "Compressing…") { try FileProcessing.compress(urls, quality: quality) }
        }
        present(form, on: shelf)
    }

    func askStitch(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let form = ActionForm(title: "Stitch Images", subtitle: Shelf.defaultTitle(for: items), primaryTitle: "Stitch", fields: Self.presetFields(for: .stitchImages)!) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let direction = ImageMath.StitchDirection(rawValue: v["direction"]?.string ?? "vertical") ?? .vertical
            let spacing = Int(v["spacing"]?.double ?? 0)
            self.process(.stitchImages, items, on: shelf, title: "Stitching…") { [try FileProcessing.stitch(urls, direction: direction, spacing: spacing)] }
        }
        present(form, on: shelf)
    }

    func askName(_ id: ActionID, _ items: [ShelfItem], on shelf: ShelfWindowController, defaultName: String, ext: String,
                 work: @escaping @Sendable (String) throws -> [URL]) {
        let form = ActionForm(title: id.title.replacingOccurrences(of: "…", with: ""), subtitle: Shelf.defaultTitle(for: items),
                              primaryTitle: "Create", fields: [
            FormField("name", "\(ext) Name", .text(placeholder: defaultName, secure: false), initial: .text(defaultName)),
        ]) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let raw = v["name"]?.string.trimmingCharacters(in: .whitespaces) ?? ""
            let name = (raw.isEmpty ? defaultName : raw).replacingOccurrences(of: "/", with: "-")
            self.process(id, items, on: shelf, title: "Working…") { try work(name) }
        }
        present(form, on: shelf)
    }

    func askPassword(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let urls = items.map(\.url)
        let form = ActionForm(title: "Protect PDF", subtitle: Shelf.defaultTitle(for: items), primaryTitle: "Protect", fields: Self.presetFields(for: .protectPDF)!) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let password = v["password"]?.string ?? ""
            guard !password.isEmpty else { shelf.model.flash("Enter a password"); return }
            self.process(.protectPDF, items, on: shelf, title: "Protecting…") { try FileProcessing.protectPDFs(urls, password: password) }
        }
        present(form, on: shelf)
    }

    func askBatchRename(_ items: [ShelfItem], on shelf: ShelfWindowController) {
        let names = items.map(\.name)
        func format(_ v: [String: FormValue]) -> BatchRenameFormat {
            BatchRenameFormat(format: v["format"]?.string ?? "{name}", counterStart: Int(v["start"]?.double ?? 1),
                              counterPadding: Int(v["padding"]?.double ?? 0), find: v["find"]?.string ?? "",
                              replace: v["replace"]?.string ?? "",
                              caseChange: BatchRenameFormat.CaseChange(rawValue: v["case"]?.string ?? "none") ?? .none)
        }
        let form = ActionForm(title: "Batch Rename", subtitle: "\(items.count) items", primaryTitle: "Rename", fields: Self.presetFields(for: .batchRename)!, preview: { v in
            zip(names, format(v).newNames(for: names)).prefix(20).map { "\($0) → \($1)" }.joined(separator: "\n")
        }) { [weak shelf] v in
            guard let shelf else { return }
            let newNames = format(v).newNames(for: names)
            var failures = 0
            for (item, name) in zip(items, newNames) where name != item.name {
                let target = item.url.deletingLastPathComponent().appending(path: name)
                do {
                    try FileManager.default.moveItem(at: item.url, to: target)
                    shelf.model.shelf.updateURL(of: item.id, to: target, bookmark: try? target.bookmarkData())
                } catch { failures += 1 }
            }
            shelf.model.flash(failures == 0 ? "Renamed \(items.count) items" : "\(failures) items couldn't be renamed")
        }
        present(form, on: shelf)
    }

    func chooseFolder(for items: [ShelfItem], move: Bool, on shelf: ShelfWindowController) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = move ? "Move" : "Copy"
        panel.message = "\(move ? "Move" : "Copy") \(Shelf.defaultTitle(for: items)) to:"
        NSApp.activate()
        panel.begin { [weak self, weak shelf] response in
            MainActor.assumeIsolated {
                guard response == .OK, let folder = panel.url, let self, let shelf else { return }
                self.transfer(items, to: folder, move: move, on: shelf)
            }
        }
    }

    func askShelfSettings(_ shelf: ShelfWindowController) {
        let form = ActionForm(title: "Shelf Settings", subtitle: "These preferences apply only to this shelf.", primaryTitle: "Done", fields: [
            FormField("name", "Name", .text(placeholder: shelf.model.shelf.title, secure: false), initial: .text(shelf.model.shelf.customName ?? "")),
            FormField("color", "Color", .choice([("none", "None")] + ShelfPalette.names.enumerated().map { ("\($0.offset)", $0.element) }),
                      initial: .choice(shelf.model.shelf.colorIndex.map(String.init) ?? "none")),
            FormField("pinned", "Pin shelf", .toggle, initial: .bool(shelf.model.shelf.isPinned)),
            FormField("ownSpace", "Keep shelf in own space", .toggle, initial: .bool(shelf.model.shelf.keepInOwnSpace)),
        ]) { [weak shelf] v in
            guard let shelf else { return }
            shelf.setName(v["name"]?.string)
            shelf.setColor(Int(v["color"]?.string ?? ""))
            if v["pinned"]?.bool != shelf.model.shelf.isPinned { shelf.setPinned(v["pinned"]?.bool ?? false) }
            shelf.setKeepInOwnSpace(v["ownSpace"]?.bool ?? false)
        }
        present(form, on: shelf)
    }
}
#endif
