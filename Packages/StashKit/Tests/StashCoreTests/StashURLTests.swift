import Foundation
import Testing
@testable import StashCore

@Test func roundTrips() {
    let id = UUID()
    let cases: [StashURL] = [.newShelf, .clipboardShelf, .reopenLastShelf, .closeAllShelves, .toggleDocking, .selectShelf,
                             .add([URL(fileURLWithPath: "/tmp/a b.png"), URL(fileURLWithPath: "/tmp/c.pdf")]),
                             .openShelf(id), .settings(section: "instant-actions"), .settings(section: nil)]
    for c in cases { #expect(StashURL(c.url) == c, "\(c.url)") }
}

@Test func rejectsJunk() {
    #expect(StashURL(URL(string: "https://example.com/new-shelf")!) == nil)
    #expect(StashURL(URL(string: "stash://unknown")!) == nil)
    #expect(StashURL(URL(string: "stash://add")!) == nil)
    #expect(StashURL(URL(string: "stash://add?file=relative/path")!) == nil)
    #expect(StashURL(URL(string: "stash://open-shelf?id=nope")!) == nil)
}

@Test func caseInsensitiveCommand() {
    #expect(StashURL(URL(string: "STASH://New-Shelf")!) == .newShelf)
}
