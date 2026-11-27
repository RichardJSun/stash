import Foundation
import Testing
@testable import StashCore

@Suite struct ShelfNamingTests {
    func file(_ path: String) -> ShelfItem { ShelfItem(kind: .file, url: URL(fileURLWithPath: path)) }

    @Test func sanitizeCleansModelOutput() {
        #expect(ShelfNaming.sanitize("\"Tax Documents 2026.\"") == "Tax Documents 2026")
        #expect(ShelfNaming.sanitize("Title: Kyoto Trip Photos\nBecause…") == "Kyoto Trip Photos")
        #expect(ShelfNaming.sanitize("**Design Review**") == "Design Review")
        #expect(ShelfNaming.sanitize("   ") == nil)
        #expect(ShelfNaming.sanitize("...") == nil)
        #expect(ShelfNaming.sanitize("I can't help with that") == nil)
        #expect(ShelfNaming.sanitize("one two three four five six seven")?.split(separator: " ").count == 5)
    }

    @Test func promptUsesNamesAndFoldersOnly() {
        let p = ShelfNaming.prompt(for: [file("/Users/me/Projects/Atlas/brief.pdf"), file("/Users/me/Projects/Atlas/logo.png")])
        #expect(p.contains("brief.pdf (in Atlas)"))
        #expect(p.contains("logo.png"))
        #expect(p.hasSuffix("Title:"))
    }

    @Test func promptIsBounded() {
        let items = (0..<40).map { file("/tmp/f\($0).txt") }
        let p = ShelfNaming.prompt(for: items)
        #expect(p.contains("and 15 more"))
    }

    @Test func skipsGenericOrCustomNamedShelves() {
        #expect(!ShelfNaming.shouldName(Shelf(items: [file("/tmp/IMG_1234.jpg"), file("/tmp/Screenshot 2026-01-01.png")])))
        #expect(ShelfNaming.shouldName(Shelf(items: [file("/tmp/Quarterly Budget.xlsx")])))
        #expect(!ShelfNaming.shouldName(Shelf(items: [file("/tmp/Quarterly Budget.xlsx")], customName: "Mine")))
        #expect(!ShelfNaming.shouldName(Shelf()))
    }

    @Test func generatedNameNeverOverridesCustomName() {
        var shelf = Shelf(items: [file("/tmp/a.txt")])
        shelf.generatedName = "Notes"
        #expect(shelf.title == "Notes")
        shelf.customName = "Mine"
        #expect(shelf.title == "Mine")
        shelf.customName = nil
        shelf.items = []
        #expect(shelf.title == "Drop files here")
    }

    @Test func signatureIgnoresOrder() {
        let a = file("/tmp/a"), b = file("/tmp/b")
        #expect(ShelfNaming.signature(of: [a, b]) == ShelfNaming.signature(of: [b, a]))
    }
}
