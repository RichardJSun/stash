#if canImport(AppKit)
import AppKit
import DropIntake
import SwiftUI

/// A borderless, click-through-free window over a MacBook notch that accepts drops while a drag
/// is in progress (A4) and glows to show it.
@MainActor
public final class NotchDropWindow: NSPanel {
    public enum Highlight { case always, hover, never }
    private let dropView = DropTargetView()
    private let glow = NSHostingView(rootView: NotchGlow(active: false))
    public var highlight: Highlight = .always { didSet { updateGlow(hovering: false) } }
    public var onDrop: ((NSDraggingInfo, NSScreen) -> Bool)?
    let targetScreen: NSScreen

    /// The notch rectangle on `screen`, or nil if it has none.
    public static func notchRect(on screen: NSScreen) -> NSRect? {
        notchRect(screenFrame: screen.frame, safeAreaTop: screen.safeAreaInsets.top,
                  topLeftArea: screen.auxiliaryTopLeftArea, topRightArea: screen.auxiliaryTopRightArea)
    }

    /// The gap between the two menu bar areas either side of the camera housing.
    public static func notchRect(screenFrame: NSRect, safeAreaTop: CGFloat, topLeftArea: NSRect?, topRightArea: NSRect?) -> NSRect? {
        guard safeAreaTop > 0, let left = topLeftArea, let right = topRightArea, right.minX > left.maxX else { return nil }
        return NSRect(x: left.maxX, y: screenFrame.maxY - safeAreaTop, width: right.minX - left.maxX, height: safeAreaTop)
    }

    public init?(screen: NSScreen) {
        guard let rect = Self.notchRect(on: screen) else { return nil }
        targetScreen = screen
        super.init(contentRect: rect.insetBy(dx: -24, dy: 0), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        glow.frame = root.bounds
        glow.autoresizingMask = [.width, .height]
        dropView.frame = root.bounds
        dropView.autoresizingMask = [.width, .height]
        root.addSubview(glow)
        root.addSubview(dropView)
        contentView = root
        dropView.onHover = { [weak self] hovering in self?.updateGlow(hovering: hovering) }
        dropView.onPerform = { [weak self] info in
            guard let self else { return false }
            return self.onDrop?(info, self.targetScreen) ?? false
        }
    }

    func updateGlow(hovering: Bool) {
        let active = highlight == .always || (highlight == .hover && hovering)
        glow.rootView = NotchGlow(active: active)
    }

    /// Show only while something is being dragged.
    public func setDragging(_ dragging: Bool) {
        if dragging { updateGlow(hovering: false); orderFrontRegardless() } else { orderOut(nil) }
    }
}

struct NotchGlow: View {
    let active: Bool
    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
            .fill(.clear)
            .shadow(color: active ? .accentColor.opacity(0.9) : .clear, radius: 10)
            .overlay(
                UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                    .stroke(active ? Color.accentColor : .clear, lineWidth: 2)
            )
            .padding(.horizontal, 20)
            .animation(.easeInOut(duration: 0.2), value: active)
    }
}

/// A plain AppKit drop target used by the notch window and the menu bar icon (A5).
@MainActor
public final class DropTargetView: NSView {
    public var onPerform: ((NSDraggingInfo) -> Bool)?
    public var onHover: ((Bool) -> Void)?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(DropReader.acceptedTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        // Let clicks fall through to the status item button; only drags target this view. During a drag
        // that started in another Stash window the current event is still that window's mouse-down.
        guard let event = NSApp.currentEvent, event.window === window,
              event.type == .leftMouseDown || event.type == .rightMouseDown else { return super.hitTest(point) }
        return nil
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { onHover?(true); return .copy }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    public override func draggingExited(_ sender: NSDraggingInfo?) { onHover?(false) }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onHover?(false)
        return PromiseReceptionGuard.perform { onPerform?(sender) ?? false }
    }
}
#endif
