import Foundation
import Testing
@testable import DragDetection

/// A 38×30 icon in a 30-point menu bar at the top of a 768-point screen.
private let icon = CGRect(x: 752, y: 738, width: 38, height: 30)

@Test func farFromTheIconDoesNothing() {
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 400, y: 400), icon: icon) == .init(opensShelf: false, moveTo: nil))
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 700, y: 760), icon: icon).opensShelf == false)  // beside, too far left
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 770, y: 700), icon: icon).opensShelf == false)  // 38 pt below
}

@Test func approachingFromBelowOpensAShelfWithoutMovingThePointer() {
    let decision = MenuBarDropGuard.decide(pointer: CGPoint(x: 770, y: 720), icon: icon)
    #expect(decision == .init(opensShelf: true, moveTo: nil))
}

@Test func reachingTheMenuBarMovesThePointerBelowIt() {
    let inBar = MenuBarDropGuard.decide(pointer: CGPoint(x: 771, y: 753), icon: icon)
    #expect(inBar == .init(opensShelf: true, moveTo: CGPoint(x: 771, y: 714)))
    let justBelow = MenuBarDropGuard.decide(pointer: CGPoint(x: 790, y: 731), icon: icon)
    #expect(justBelow.moveTo == CGPoint(x: 790, y: 714))
}

@Test func noIconFrameDoesNothing() {
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 771, y: 753), icon: .zero).opensShelf == false)
}

/// A 188×32 notch centred at the top of a 1512×982 screen (the same guard keeps drops on it, A4).
private let notch = CGRect(x: 662, y: 950, width: 188, height: 32)

@Test func approachingTheNotchOpensAShelfAndKeepsThePointerBelowIt() {
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 756, y: 600), icon: notch).opensShelf == false)
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 700, y: 930), icon: notch) == .init(opensShelf: true, moveTo: nil))
    #expect(MenuBarDropGuard.decide(pointer: CGPoint(x: 756, y: 960), icon: notch) == .init(opensShelf: true, moveTo: CGPoint(x: 756, y: 926)))
}
