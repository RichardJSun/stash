#if canImport(AppKit)
import AppKit
import Preferences
import ServiceManagement
import StashCore
import SwiftUI

/// First-launch onboarding, reused as the Quick Start Guide (P1), plus "New in This Version".
@MainActor
final class OnboardingController {
    static let completedKey = "OnboardingCompleted.v1"
    static let lastVersionKey = "LastLaunchedVersion"
    private var window: NSWindow?
    private var whatsNew: NSWindow?
    private var closeObservers: [NSObjectProtocol] = []
    unowned let app: AppController

    init(app: AppController) { self.app = app }

    var shouldShowOnLaunch: Bool { !UserDefaults.standard.bool(forKey: Self.completedKey) }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 500),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: OnboardingView(
                model: app.settingsWindow.model,
                onDemoDragMoved: { [weak self] in self?.app.dragMonitor.inAppDragMoved(to: $0) },
                onFinish: { [weak self] in self?.finish($0) }))
            w.center()
            leaveDockOnClose(w)
            window = w
        }
        present(window)
    }

    var isVisible: Bool { window?.isVisible == true }

    func closeAll() {
        window?.close()
        whatsNew?.close()
    }

    private func finish(_ action: OnboardingView.Finish) {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        window?.close()
        if action == .openSettings { app.settingsWindow.show() }
    }

    /// Records the running version; returns true if it changed since the last launch (not first launch).
    func noteVersion() -> Bool {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let last = UserDefaults.standard.string(forKey: Self.lastVersionKey)
        UserDefaults.standard.set(current, forKey: Self.lastVersionKey)
        return last != nil && last != current
    }

    func showWhatsNew() {
        if whatsNew == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.title = "New in Stash"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: WhatsNewView { [weak w] in w?.close() })
            w.center()
            leaveDockOnClose(w)
            whatsNew = w
        }
        present(whatsNew)
    }

    /// Stash is a menu bar app; these windows get a Dock icon (and ⌘-Tab) while they are open.
    private func present(_ w: NSWindow?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        w?.makeKeyAndOrderFront(nil)
    }

    private func leaveDockOnClose(_ w: NSWindow) {
        closeObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: w, queue: .main
        ) { [weak self, weak w] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let othersOpen = [self.window, self.whatsNew].contains { $0 != nil && $0 !== w && $0?.isVisible == true }
                if !othersOpen { NSApp.setActivationPolicy(.accessory) }
            }
        })
    }
}

struct OnboardingView: View {
    enum Finish { case done, openSettings }
    @Bindable var model: SettingsModel
    let onDemoDragMoved: (NSPoint) -> Void
    let onFinish: (Finish) -> Void
    @State private var page = 0
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    private let pageCount = 5

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: welcome
                case 1: openShelf
                case 2: collect
                case 3: actions
                default: personalize
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 48)
            .padding(.top, 36)
            .transition(.opacity)
            .id(page)
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<pageCount, id: \.self) { i in
                        Circle().fill(i == page ? Color.accentColor : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Page \(page + 1) of \(pageCount)")
                Spacer()
                if page > 0 { Button("Back") { withAnimation { page -= 1 } } }
                if page < pageCount - 1 {
                    Button("Continue") { withAnimation { page += 1 } }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Open Settings") { onFinish(.openSettings) }
                    Button("Get Started") { onFinish(.done) }.keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 620, height: 500)
    }

    private func page(symbol: String, tint: Color, title: LocalizedStringKey, text: LocalizedStringKey, @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 52, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .accessibilityHidden(true)
            Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            extra()
            Spacer(minLength: 0)
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            Text("Welcome to Stash").font(.largeTitle.bold())
            Text("A floating shelf for anything you drag: collect files from different places, then drop them all at once wherever they need to go.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
    }

    private var openShelf: some View {
        page(symbol: "hand.draw", tint: .blue, title: "Shake to open a shelf",
             text: "Start dragging files and give the pointer a quick shake. A shelf appears right where you are.") {
            VStack(alignment: .leading, spacing: 8) {
                tip("keyboard", "Or press \(model.settings.globalShortcuts[.newShelf]?.displayString ?? "⌥⇧Space") for a new shelf anywhere")
                tip("menubar.rectangle", "Drop onto the menu bar icon")
                tip("rectangle.topthird.inset.filled", "On Macs with a notch, drop onto the notch")
                tip("shift", "Prefer a key? Turn on modifier activation in Settings")
            }
            .padding(.top, 8)
            DemoFileTile(onMove: onDemoDragMoved)
        }
    }

    private var collect: some View {
        page(symbol: "square.stack.3d.up.fill", tint: .purple, title: "Collect, then drag out",
             text: "Drop more items onto the stack as you go. Drag the stack out to move everything at once, or click it to pick single files.") {
            VStack(alignment: .leading, spacing: 8) {
                tip("command", "Hold ⌘ while dragging out to move instead of copy")
                tip("pin", "Pin a shelf to keep it around after you empty it")
                tip("sidebar.left", "Drag a shelf to the screen edge to dock it out of the way")
            }
            .padding(.top, 8)
        }
    }

    private var actions: some View {
        page(symbol: "wand.and.stars", tint: .orange, title: "Do more with your files",
             text: "Use the menu on a shelf to resize or convert images, make PDFs and ZIPs, extract text, share, or upload to your own storage.") {
            VStack(alignment: .leading, spacing: 8) {
                tip("command.square", "Press ⌘K in a shelf to search every action")
                tip("bolt.fill", "Instant Actions appear while you drag, so a drop is all it takes")
                tip("icloud.and.arrow.up", "Upload to S3, R2, Dropbox and more with your own accounts")
            }
            .padding(.top, 8)
        }
    }

    private var personalize: some View {
        page(symbol: "slider.horizontal.3", tint: .teal, title: "Make it yours", text: "You can change all of this later in Settings.") {
            Form {
                Toggle("Launch Stash at login", isOn: Binding(get: { loginEnabled }, set: {
                    model.setLaunchAtLogin($0)
                    loginEnabled = SMAppService.mainApp.status == .enabled
                }))
                Toggle("Shake to open a shelf", isOn: $model.settings.shakeEnabled)
                Toggle("Intelligent Shelf Naming", isOn: $model.settings.intelligentNaming)
                Toggle("Show menu bar icon", isOn: $model.settings.showMenuBarIcon)
            }
            .formStyle(.grouped)
            .frame(maxWidth: 380)
            .scrollDisabled(true)
        }
    }

    private func tip(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 22) }
    }
}

/// "Try it": a real sample file to drag out of the guide and shake (P1, interactive demo drop).
struct DemoFileTile: View {
    @State private var url = DemoFileTile.makeSample()
    let onMove: (NSPoint) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Try it now").font(.headline)
                Text("Drag this file a little way, then shake the pointer.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { DemoDragSource(url: url, onMove: onMove) }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Drag to try opening a shelf")
        .padding(.top, 6)
    }

    static func makeSample() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Welcome to Stash.txt")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("Stash keeps this file on a shelf until you drop it somewhere.\n".utf8).write(to: url)
        }
        return url
    }
}

/// An AppKit drag source, because a drag started inside Stash hides its mouse events from the global
/// drag monitor; the session's moves are passed on so a shake still opens a shelf.
private struct DemoDragSource: NSViewRepresentable {
    let url: URL
    let onMove: (NSPoint) -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }
    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.onMove = onMove
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var onMove: ((NSPoint) -> Void)?
        private var mouseDownEvent: NSEvent?

        override func mouseDown(with event: NSEvent) { mouseDownEvent = event }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownEvent, let url,
                  hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 3
            else { return }
            mouseDownEvent = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let origin = convert(start.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: origin.x - 20, y: origin.y - 20, width: 40, height: 40),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { onMove?(screenPoint) }
    }
}

struct WhatsNewView: View {
    let close: () -> Void
    private let items: [(String, LocalizedStringKey, LocalizedStringKey)] = [
        ("tray.full", "Shelves", "Shake, notch, menu bar and shortcut activation; docking; pinned and recent shelves."),
        ("wand.and.stars", "Actions", "Image, PDF, text and file actions, the Command Bar, Instant Actions, custom actions and scripts."),
        ("folder.badge.gearshape", "Folder Monitoring", "Watch folders with rules and capture screenshots straight into a shelf."),
        ("icloud.and.arrow.up", "Bring-your-own Cloud", "Upload to S3 or R2, Dropbox, Google Drive, OneDrive or Imgur and copy a link."),
        ("sparkles", "Intelligent Shelf Naming", "On supported Macs, shelves name themselves on-device."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New in Stash").font(.largeTitle.bold()).frame(maxWidth: .infinity)
            ForEach(items.indices, id: \.self) { i in
                let (symbol, title, text) = items[i]
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: symbol).font(.title2).foregroundStyle(Color.accentColor).frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
            Button("Continue", action: close).keyboardShortcut(.defaultAction).controlSize(.large).frame(maxWidth: .infinity)
        }
        .padding(32)
        .frame(width: 460, height: 440)
    }
}
#endif
