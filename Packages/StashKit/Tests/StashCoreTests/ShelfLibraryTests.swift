import Foundation
import Testing
@testable import StashCore

private func shelf(_ names: [String], pinned: Bool = false) -> Shelf {
    Shelf(items: names.map { file($0) }, isPinned: pinned)
}

@Test func recordsNewestFirstAndCapsAtTen() {
    var lib = ShelfLibrary()
    for i in 0..<12 { lib.record(shelf(["\(i)"]), closed: true, now: Date(timeIntervalSince1970: Double(i))) }
    #expect(lib.recent.count == 10)
    #expect(lib.recent.first?.shelf.items.first?.name == "11")
}

@Test func pinnedSurviveTrimming() {
    var lib = ShelfLibrary()
    let keep = shelf(["keep"], pinned: true)
    lib.record(keep, closed: true)
    for i in 0..<15 { lib.record(shelf(["\(i)"]), closed: true) }
    #expect(lib.pinned.map(\.id) == [keep.id])
    #expect(lib.recent.count == 10)
}

@Test func emptyShelvesAreForgotten() {
    var lib = ShelfLibrary()
    var s = shelf(["a"])
    lib.record(s, closed: false)
    s.items = []
    lib.record(s, closed: true)
    #expect(lib.entries.isEmpty)
}

@Test func lastClosedSkipsOpenShelves() {
    var lib = ShelfLibrary()
    let a = shelf(["a"]), b = shelf(["b"])
    lib.record(a, closed: true, now: Date(timeIntervalSince1970: 1))
    lib.record(b, closed: true, now: Date(timeIntervalSince1970: 2))
    #expect(lib.lastClosed(excluding: [])?.id == b.id)
    #expect(lib.lastClosed(excluding: [b.id])?.id == a.id)
}

@Test func updatingOpenShelfKeepsCloseDate() {
    var lib = ShelfLibrary()
    var s = shelf(["a"])
    lib.record(s, closed: true, now: Date(timeIntervalSince1970: 5))
    s.items.append(file("b"))
    lib.record(s, closed: false)
    #expect(lib.entries.first?.closedAt == Date(timeIntervalSince1970: 5))
}

@Test func pruneMissingFiles() {
    var lib = ShelfLibrary()
    lib.record(shelf(["gone"]), closed: true)
    lib.record(shelf(["here", "gone2"]), closed: true)
    lib.pruneMissing { $0.lastPathComponent == "here" }
    #expect(lib.entries.count == 1)
    #expect(lib.entries.first?.shelf.items.map(\.name) == ["here"])
}

@Test func pinToggle() {
    var lib = ShelfLibrary()
    let s = shelf(["a"])
    lib.record(s, closed: true)
    lib.setPinned(s.id, true)
    #expect(lib.pinned.count == 1 && lib.recent.isEmpty)
}
