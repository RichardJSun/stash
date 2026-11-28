#if canImport(AppKit)
import AppKit
import StashCore

/// Watches drags anywhere on screen and reports shake and modifier triggers (A1, A3, A7).
///
/// Uses only mouse-event monitors (no Accessibility permission). A drag is "in progress" when the
/// drag pasteboard's change count moves after mouse-down; only its count is read, never its contents.
/// Modifier keys are polled from `NSEvent.modifierFlags` because global key monitors need Accessibility.
@MainActor
public final class GlobalDragMonitor {
    public struct Configuration: Sendable {
        public var shakeEnabled = true
        public var sensitivity: ShakeDetector.Sensitivity = .default
        public var modifierEnabled = false
        public var modifier: KeyModifiers = .shift
        public var ignoredBundleIDs: Set<String> = []
        public init() {}
    }

    public var configuration = Configuration() {
        didSet { detector.sensitivity = configuration.sensitivity }
    }
    /// A shake or modifier trigger fired at this screen point during a drag.
    public var onTrigger: ((NSPoint, _ reason: String) -> Void)?
    /// A content drag started or ended (used for the notch drop target).
    public var onDragStateChange: ((Bool) -> Void)?
    /// Suppresses triggers while true (e.g. while a drag is over an existing shelf).
    public var isSuppressed: () -> Bool = { false }
    /// The menu bar icon's screen frame, when it is shown (A5).
    public var menuBarIconFrame: () -> NSRect? = { nil }
    /// A drag approached the menu bar icon; the pointer was kept below the menu bar (macOS 27).
    public var onMenuBarIconApproach: ((NSRect) -> Void)?
    private let guardsMenuBarDrops = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    private var approachedMenuBarThisDrag = false

    private var monitors: [Any] = []
    private var detector = ShakeDetector()
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var changeCountAtMouseDown = 0
    private var dragging = false
    private var firedThisDrag = false
    private var ignoredThisDrag = false

    public init() {}

    public func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) { monitors.append(local) }
    }

    /// Whether the global and local mouse monitors are installed.
    public var isRunning: Bool { monitors.count == 2 }

    public func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            changeCountAtMouseDown = dragPasteboard.changeCount
            detector.reset()
            firedThisDrag = false
            approachedMenuBarThisDrag = false
            ignoredThisDrag = configuration.ignoredBundleIDs.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
        case .leftMouseDragged:
            let isContentDrag = dragPasteboard.changeCount != changeCountAtMouseDown
            if isContentDrag != dragging {
                dragging = isContentDrag
                onDragStateChange?(isContentDrag)
            }
            guard isContentDrag else { return }
            dragMoved(to: NSEvent.mouseLocation, time: event.timestamp, flags: event.modifierFlags)
        case .leftMouseUp:
            if dragging { dragging = false; onDragStateChange?(false) }
            detector.reset()
        default:
            break
        }
    }

    /// Feeds a drag that Stash itself started (its drag session hides the mouse events from both monitors).
    public func inAppDragMoved(to point: NSPoint) {
        dragMoved(to: point, time: ProcessInfo.processInfo.systemUptime, flags: [])
    }

    private func dragMoved(to point: NSPoint, time: TimeInterval, flags: NSEvent.ModifierFlags) {
        if guardsMenuBarDrops, let icon = menuBarIconFrame() { guardMenuBarDrop(at: point, icon: icon) }
        guard !ignoredThisDrag, !firedThisDrag, !isSuppressed() else { return }
        let held = NSEvent.modifierFlags.union(flags)
        if configuration.modifierEnabled, held.contains(Self.flags(configuration.modifier)) {
            fire(at: point, reason: "modifier")
            return
        }
        if configuration.shakeEnabled, detector.feed(.init(x: point.x, y: point.y, time: time)) {
            fire(at: point, reason: "shake")
        }
    }

    /// Mission Control opens when a drag lingers at the top of the screen, so the icon never gets the
    /// drop: open a shelf below it instead and move the pointer out of the menu bar.
    private func guardMenuBarDrop(at point: NSPoint, icon: NSRect) {
        let decision = MenuBarDropGuard.decide(pointer: point, icon: icon)
        guard decision.opensShelf else { return }
        // This drag has its shelf; the pointer moves below would otherwise read as a shake.
        firedThisDrag = true
        if let target = decision.moveTo, let screenTop = NSScreen.screens.first?.frame.maxY {
            CGWarpMouseCursorPosition(CGPoint(x: target.x, y: screenTop - target.y))  // global display space is y-down
        }
        if !approachedMenuBarThisDrag {
            approachedMenuBarThisDrag = true
            onMenuBarIconApproach?(icon)
        }
    }

    private func fire(at point: NSPoint, reason: String) {
        firedThisDrag = true
        onTrigger?(point, reason)
    }

    static func flags(_ modifiers: KeyModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }
}
#endif
