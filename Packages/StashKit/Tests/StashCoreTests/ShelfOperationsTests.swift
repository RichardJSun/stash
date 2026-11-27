import Foundation
import Testing
@testable import StashCore

private func names(_ shelf: Shelf) -> [String] { shelf.items.map(\.name) }

@Test func addSkipsDuplicates() {
    var shelf = Shelf(items: [file("a.pdf")])
    let added = shelf.add([file("a.pdf"), file("b.pdf"), file("b.pdf")])
    #expect(added.map(\.name) == ["b.pdf"])
    #expect(names(shelf) == ["a.pdf", "b.pdf"])
}

@Test func moveSingleItemForwardAndBack() {
    var shelf = Shelf(items: ["a", "b", "c", "d"].map { file($0) })
    let a = shelf.items[0].id
    shelf.move([a], to: 3)  // drop between c and d
    #expect(names(shelf) == ["b", "c", "a", "d"])
    shelf.move([a], to: 0)
    #expect(names(shelf) == ["a", "b", "c", "d"])
}

@Test func moveSeveralKeepsTheirOrder() {
    var shelf = Shelf(items: ["a", "b", "c", "d", "e"].map { file($0) })
    let ids: Set = [shelf.items[0].id, shelf.items[2].id]
    shelf.move(ids, to: 5)
    #expect(names(shelf) == ["b", "d", "e", "a", "c"])
}

@Test func removeAndUpdateURL() {
    var shelf = Shelf(items: [file("a"), file("b")])
    let b = shelf.items[1].id
    shelf.updateURL(of: b, to: URL(fileURLWithPath: "/tmp/renamed"))
    shelf.remove([shelf.items[0].id])
    #expect(names(shelf) == ["renamed"])
}

@Test func sortOrders() {
    var shelf = Shelf(items: [file("b.txt", added: 2), file("a10.png", added: 3), file("a2.pdf", added: 1)])
    shelf.sort(by: .name)
    #expect(names(shelf) == ["a2.pdf", "a10.png", "b.txt"])  // natural order
    shelf.sort(by: .dateAdded)
    #expect(names(shelf) == ["a2.pdf", "b.txt", "a10.png"])
    shelf.sort(by: .kind)
    #expect(names(shelf) == ["a2.pdf", "a10.png", "b.txt"])
    let sizes = ["b.txt": 5, "a10.png": 50, "a2.pdf": 500]
    shelf.sort(by: .size, sizeOf: { Int64(sizes[$0.name] ?? 0) })
    #expect(names(shelf) == ["a2.pdf", "a10.png", "b.txt"])
}
