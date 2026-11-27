import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Placement, snapping, docking and retraction maths for shelf windows (A2, A6, D5–D7), kept free of
/// AppKit so it is tested on Linux. Rectangles use AppKit screen coordinates (origin bottom-left).
public enum ShelfGeometry {
    public static let margin: CGFloat = 12
    public static let dockedSize = CGSize(width: 34, height: 132)
    public static let snapThreshold: CGFloat = 48

    public enum Edge: String, Codable, Sendable { case left, right }

    public enum Corner: Sendable { case topLeft, topRight, bottomLeft, bottomRight }

    /// Origin for a new shelf. `avoidingCursor`: shake-created shelves never sit under the pointer (A2),
    /// so the user can keep dragging onto them.
    public static func origin(
        for size: CGSize, near cursor: CGPoint, in visible: CGRect, avoidingCursor: Bool
    ) -> CGPoint {
        var origin: CGPoint
        if avoidingCursor {
            // Up and to the right of the pointer, or mirrored when that would leave the screen.
            let gap: CGFloat = 36
            origin = CGPoint(x: cursor.x + gap, y: cursor.y + gap)
            if origin.x + size.width > visible.maxX - margin { origin.x = cursor.x - gap - size.width }
            if origin.y + size.height > visible.maxY - margin { origin.y = cursor.y - gap - size.height }
        } else {
            origin = CGPoint(x: cursor.x - size.width / 2, y: cursor.y - size.height / 2)
        }
        return clamp(CGRect(origin: origin, size: size), to: visible).origin
    }

    public static func origin(for size: CGSize, corner: Corner, in visible: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: visible.minX + margin, y: visible.maxY - size.height - margin)
        case .topRight: CGPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin)
        case .bottomLeft: CGPoint(x: visible.minX + margin, y: visible.minY + margin)
        case .bottomRight: CGPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin)
        }
    }

    public static func clamp(_ frame: CGRect, to visible: CGRect) -> CGRect {
        var f = frame
        f.origin.x = min(max(f.minX, visible.minX + margin), visible.maxX - f.width - margin)
        f.origin.y = min(max(f.minY, visible.minY + margin), visible.maxY - f.height - margin)
        return f
    }

    /// Snap into place (D5): edges within the threshold of a screen edge stick to the margin.
    public static func snapped(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var f = clamp(frame, to: visible)
        if f.minX - visible.minX < snapThreshold { f.origin.x = visible.minX + margin }
        if visible.maxX - f.maxX < snapThreshold { f.origin.x = visible.maxX - f.width - margin }
        if f.minY - visible.minY < snapThreshold { f.origin.y = visible.minY + margin }
        if visible.maxY - f.maxY < snapThreshold { f.origin.y = visible.maxY - f.height - margin }
        return f
    }

    /// Retraction (D6): the corner nearest to the shelf.
    public static func nearestCorner(of frame: CGRect, in visible: CGRect) -> Corner {
        let left = frame.midX < visible.midX, top = frame.midY > visible.midY
        switch (left, top) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    public static func nearestEdge(of frame: CGRect, in visible: CGRect) -> Edge {
        frame.midX < visible.midX ? .left : .right
    }

    /// A shelf dragged mostly past a side edge docks there (D7). Returns nil if it should not dock.
    public static func dockEdge(forDraggedFrame frame: CGRect, in visible: CGRect) -> Edge? {
        let overhang = frame.width * 0.35
        if frame.minX < visible.minX - overhang { return .left }
        if frame.maxX > visible.maxX + overhang { return .right }
        return nil
    }

    /// The slim tab a docked shelf shrinks to, flush with the edge, centred on the shelf's height.
    public static func dockedFrame(for frame: CGRect, edge: Edge, in visible: CGRect) -> CGRect {
        let size = dockedSize
        let x = edge == .left ? visible.minX : visible.maxX - size.width
        var y = frame.midY - size.height / 2
        y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Where a docked shelf comes back to: next to its edge, at the tab's height.
    public static func undockedFrame(fromDocked docked: CGRect, size: CGSize, edge: Edge, in visible: CGRect) -> CGRect {
        let x = edge == .left ? visible.minX + margin : visible.maxX - size.width - margin
        let frame = CGRect(x: x, y: docked.midY - size.height / 2, width: size.width, height: size.height)
        return clamp(frame, to: visible)
    }
}
