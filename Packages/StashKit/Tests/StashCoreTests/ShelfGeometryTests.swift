import Foundation
import Testing
@testable import StashCore

private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let size = CGSize(width: 176, height: 196)

@Test func shakeShelfNeverCoversTheCursor() {
    for cursor in [CGPoint(x: 700, y: 400), CGPoint(x: 1430, y: 890), CGPoint(x: 5, y: 5), CGPoint(x: 1430, y: 5)] {
        let origin = ShelfGeometry.origin(for: size, near: cursor, in: screen, avoidingCursor: true)
        let frame = CGRect(origin: origin, size: size)
        #expect(!frame.contains(cursor), "covers cursor at \(cursor)")
        #expect(screen.contains(frame))
    }
}

@Test func centredPlacementIsClamped() {
    let origin = ShelfGeometry.origin(for: size, near: CGPoint(x: 0, y: 0), in: screen, avoidingCursor: false)
    #expect(origin == CGPoint(x: 12, y: 12))
}

@Test func cornerPlacement() {
    #expect(ShelfGeometry.origin(for: size, corner: .topRight, in: screen) == CGPoint(x: 1440 - 176 - 12, y: 900 - 196 - 12))
}

@Test func snapping() {
    let near = CGRect(x: 30, y: 500, width: 176, height: 196)
    #expect(ShelfGeometry.snapped(near, in: screen).minX == 12)
    let middle = CGRect(x: 600, y: 400, width: 176, height: 196)
    #expect(ShelfGeometry.snapped(middle, in: screen) == middle)
}

@Test func retractionCorner() {
    #expect(ShelfGeometry.nearestCorner(of: CGRect(x: 1000, y: 600, width: 100, height: 100), in: screen) == .topRight)
    #expect(ShelfGeometry.nearestCorner(of: CGRect(x: 100, y: 100, width: 100, height: 100), in: screen) == .bottomLeft)
}

@Test func dockingOnlyWhenDraggedPastEdge() {
    #expect(ShelfGeometry.dockEdge(forDraggedFrame: CGRect(x: -100, y: 300, width: 176, height: 196), in: screen) == .left)
    #expect(ShelfGeometry.dockEdge(forDraggedFrame: CGRect(x: 1380, y: 300, width: 176, height: 196), in: screen) == .right)
    #expect(ShelfGeometry.dockEdge(forDraggedFrame: CGRect(x: -20, y: 300, width: 176, height: 196), in: screen) == nil)
}

@Test func dockAndUndockRoundTrip() {
    let frame = CGRect(x: 1200, y: 300, width: 176, height: 196)
    let docked = ShelfGeometry.dockedFrame(for: frame, edge: .right, in: screen)
    #expect(docked.maxX == screen.maxX && docked.width == ShelfGeometry.dockedSize.width)
    #expect(abs(docked.midY - frame.midY) < 0.5)
    let back = ShelfGeometry.undockedFrame(fromDocked: docked, size: size, edge: .right, in: screen)
    #expect(back.maxX == screen.maxX - 12 && back.size == size)
}
