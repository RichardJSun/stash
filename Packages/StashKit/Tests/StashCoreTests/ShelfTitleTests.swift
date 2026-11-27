import Foundation
import Testing
@testable import StashCore

func file(_ name: String, added: TimeInterval = 0) -> ShelfItem {
    ShelfItem(url: URL(fileURLWithPath: "/tmp/\(name)"), addedAt: Date(timeIntervalSince1970: added))
}

@Test func emptyShelfInvitesDrop() {
    #expect(Shelf().title == "Drop files here")
}

@Test func imagesAreCountedAsImages() {
    #expect(Shelf(items: [file("a.png"), file("b.HEIC")]).title == "2 Images")
    #expect(Shelf(items: [file("a.jpg")]).title == "1 Image")
}

@Test func mixedFilesAreFiles() {
    #expect(Shelf(items: [file("a.png"), file("b.pdf")]).title == "2 Files")
}

@Test func mixedKindsAreItems() {
    let text = ShelfItem(kind: .text, url: URL(fileURLWithPath: "/tmp/cache/snippet.txt"))
    #expect(Shelf(items: [file("a.pdf"), text]).title == "2 Items")
}

@Test func customNameWins() {
    #expect(Shelf(items: [file("a.pdf")], customName: "Launch").title == "Launch")
}

@Test func shelfRoundTripsThroughJSON() throws {
    let shelf = Shelf(items: [file("a.pdf")], customName: "X", isPinned: true, colorIndex: 3)
    let data = try JSONEncoder().encode(shelf)
    #expect(try JSONDecoder().decode(Shelf.self, from: data) == shelf)
}
