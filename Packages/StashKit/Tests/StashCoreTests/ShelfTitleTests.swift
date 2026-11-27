import Foundation
import Testing
@testable import StashCore

private func file(_ name: String) -> ShelfItem {
    ShelfItem(kind: .file(URL(fileURLWithPath: "/tmp/\(name)")))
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
    let items = [file("a.pdf"), ShelfItem(kind: .text("hello"))]
    #expect(Shelf(items: items).title == "2 Items")
}

@Test func customNameWins() {
    #expect(Shelf(items: [file("a.pdf")], customName: "Launch").title == "Launch")
}
