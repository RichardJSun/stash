import Foundation

/// Decides what dragging items *out* of a shelf does (checklist F2–F5).
///
/// Finder semantics: same volume moves, another volume copies; ⌥ forces a copy, ⌘ forces a
/// move. ⇧ keeps the shelf open. The setting "Always copy" disables moves entirely.
public struct DragOutPolicy: Sendable, Equatable {
    public var alwaysCopy: Bool
    public var keepShelvesOpen: Bool

    public init(alwaysCopy: Bool = false, keepShelvesOpen: Bool = false) {
        self.alwaysCopy = alwaysCopy
        self.keepShelvesOpen = keepShelvesOpen
    }

    public enum Operation: Sendable, Equatable { case copy, move }

    /// Operation the source should offer for a drop target, given held modifiers.
    public func operation(modifiers: KeyModifiers, sameVolume: Bool) -> Operation {
        if alwaysCopy { return .copy }
        if modifiers.contains(.option) { return .copy }
        if modifiers.contains(.command) { return .move }
        return sameVolume ? .move : .copy
    }

    /// What happens to the dragged items and the shelf once the drop has finished.
    public struct Outcome: Sendable, Equatable {
        /// Remove the dragged items from the shelf (they now live elsewhere).
        public var removeDraggedItems: Bool
        /// Close the shelf (only when it is left empty).
        public var closeShelf: Bool
    }

    /// - Parameters:
    ///   - performed: the operation the destination actually performed, or nil if the drag was
    ///     cancelled or rejected.
    ///   - shiftHeld: ⇧ was held when the drag ended (Keep Open, F5).
    ///   - draggedAll: the drag carried every item on the shelf.
    public func outcome(performed: Operation?, shiftHeld: Bool, draggedAll: Bool) -> Outcome {
        guard let performed else { return Outcome(removeDraggedItems: false, closeShelf: false) }
        let keepOpen = shiftHeld || keepShelvesOpen
        switch performed {
        case .copy:
            // Copies leave the originals in place, so the shelf stays as it is.
            return Outcome(removeDraggedItems: false, closeShelf: false)
        case .move:
            if keepOpen { return Outcome(removeDraggedItems: false, closeShelf: false) }
            return Outcome(removeDraggedItems: true, closeShelf: draggedAll)
        }
    }
}
