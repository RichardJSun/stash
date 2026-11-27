import Testing
@testable import StashCore

@Test func finderSemantics() {
    let p = DragOutPolicy()
    #expect(p.operation(modifiers: [], sameVolume: true) == .move)
    #expect(p.operation(modifiers: [], sameVolume: false) == .copy)
    #expect(p.operation(modifiers: .option, sameVolume: true) == .copy)
    #expect(p.operation(modifiers: .command, sameVolume: false) == .move)
}

@Test func alwaysCopyWins() {
    let p = DragOutPolicy(alwaysCopy: true)
    #expect(p.operation(modifiers: .command, sameVolume: true) == .copy)
}

@Test func moveOfEverythingClosesShelf() {
    let o = DragOutPolicy().outcome(performed: .move, shiftHeld: false, draggedAll: true)
    #expect(o == .init(removeDraggedItems: true, closeShelf: true))
}

@Test func moveOfSomeRemovesOnlyThose() {
    let o = DragOutPolicy().outcome(performed: .move, shiftHeld: false, draggedAll: false)
    #expect(o == .init(removeDraggedItems: true, closeShelf: false))
}

@Test func shiftOrSettingKeepsShelfOpen() {
    #expect(DragOutPolicy().outcome(performed: .move, shiftHeld: true, draggedAll: true).closeShelf == false)
    #expect(DragOutPolicy(keepShelvesOpen: true).outcome(performed: .move, shiftHeld: false, draggedAll: true)
        == .init(removeDraggedItems: false, closeShelf: false))
}

@Test func copyAndCancelLeaveShelfAlone() {
    let none = DragOutPolicy.Outcome(removeDraggedItems: false, closeShelf: false)
    #expect(DragOutPolicy().outcome(performed: .copy, shiftHeld: false, draggedAll: true) == none)
    #expect(DragOutPolicy().outcome(performed: nil, shiftHeld: false, draggedAll: true) == none)
}
