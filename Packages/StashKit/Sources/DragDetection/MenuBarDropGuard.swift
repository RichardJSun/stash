import Foundation

/// macOS 27 opens Mission Control when a drag lingers at the top of the screen, so a drop on the
/// menu bar icon (A5) never arrives. While a drag approaches the icon, open a shelf just below it
/// and keep the pointer out of the menu bar. Coordinates are AppKit screen points (y grows upward).
public enum MenuBarDropGuard {
    public struct Decision: Equatable, Sendable {
        /// The pointer is near the icon: open a shelf below it.
        public var opensShelf: Bool
        /// Move the pointer here, out of the menu bar, or nil to leave it.
        public var moveTo: CGPoint?
    }

    /// How far left, right and below the icon a drag counts as approaching it.
    static let reach: CGFloat = 32
    /// Closer than this to the icon's bottom edge, the pointer is moved back down.
    static let ceiling: CGFloat = 8
    /// Where the pointer goes: this far below the icon's bottom edge.
    static let landing: CGFloat = 24

    public static func decide(pointer: CGPoint, icon: CGRect) -> Decision {
        guard !icon.isEmpty,
              pointer.x >= icon.minX - reach, pointer.x <= icon.maxX + reach,
              pointer.y >= icon.minY - reach
        else { return Decision(opensShelf: false, moveTo: nil) }
        let move = pointer.y >= icon.minY - ceiling ? CGPoint(x: pointer.x, y: icon.minY - landing) : nil
        return Decision(opensShelf: true, moveTo: move)
    }
}
