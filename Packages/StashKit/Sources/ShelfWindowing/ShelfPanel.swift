#if canImport(AppKit)
import AppKit
import Quartz

/// A floating, non-activating shelf window (checklist D1, D2, D4): it never takes focus from the
/// frontmost app, floats above normal windows, follows the user across Spaces and over
/// full-screen apps, and can be dragged by its background.
@MainActor
public final class ShelfPanel: NSPanel {
    /// Supplies Quick Look items while this panel controls the preview panel.
    var quickLookSource: (QLPreviewPanelDataSource & QLPreviewPanelDelegate)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent) -> Void)?

    /// D3: above other apps' Open/Save panels (modal-panel level), below menus and the menu bar.
    public static let shelfLevel = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 1)

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = Self.shelfLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    // Key status lets shelf shortcuts work once the user clicks the shelf; main status would
    // steal the menu bar from the frontmost app, so never.
    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { false }

    override public func flagsChanged(with event: NSEvent) {
        onFlagsChanged?(event)
        super.flagsChanged(with: event)
    }

    override public func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }

    // MARK: Quick Look (E12)

    // QLPreviewPanel's control methods are an informal NSObject protocol, so they are not
    // main-actor isolated; Quick Look always calls them on the main thread.
    override public nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { quickLookSource != nil }
    }

    override public nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = quickLookSource
            panel.delegate = quickLookSource
        }
    }

    override public nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
    }
}

/// Quick Look data source for a fixed list of URLs.
@MainActor
final class QuickLookSource: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let urls: [URL]
    init(urls: [URL]) { self.urls = urls }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }
}
#endif
