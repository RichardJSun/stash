import Foundation
import Testing
@testable import ActionsCore
@testable import StashCore

private func item(_ name: String, kind: ShelfItem.Kind = .file) -> ShelfItem {
    ShelfItem(kind: kind, url: URL(fileURLWithPath: "/tmp/\(name)"))
}

@Test func availabilityFollowsContent() {
    let images = [item("a.png"), item("b.jpg")]
    let pdfs = [item("a.pdf"), item("b.pdf")]
    let mixed = [item("a.png"), item("b.pdf")]
    #expect(ActionID.resizeImages.isAvailable(for: images))
    #expect(!ActionID.resizeImages.isAvailable(for: mixed))
    #expect(ActionID.stitchImages.isAvailable(for: images) && !ActionID.stitchImages.isAvailable(for: [images[0]]))
    #expect(ActionID.stitchPDFs.isAvailable(for: pdfs) && !ActionID.stitchPDFs.isAvailable(for: mixed))
    #expect(ActionID.rename.isAvailable(for: [images[0]]) && !ActionID.rename.isAvailable(for: images))
    #expect(ActionID.batchRename.isAvailable(for: images))
    #expect(ActionID.copyTextContent.isAvailable(for: [item("n.txt", kind: .text)]))
    #expect(!ActionID.copyTextContent.isAvailable(for: images))
    #expect(ActionID.createZIP.isAvailable(for: mixed) && !ActionID.createZIP.isAvailable(for: []))
    #expect(ActionID.addFromClipboard.isAvailable(for: []))
    #expect(ActionID.setDesktopPicture.isAvailable(for: [images[0]]))
}

@Test func everyActionHasTitleSymbolAndCategory() {
    for id in ActionID.allCases {
        #expect(!id.title.isEmpty && !id.symbol.isEmpty)
        _ = id.category
    }
}

@Test func batchRenameTokens() {
    let f = BatchRenameFormat(format: "Trip {counter}", counterStart: 7, counterPadding: 3)
    #expect(f.newNames(for: ["IMG_1.HEIC", "IMG_2.heic"]) == ["Trip 007.HEIC", "Trip 008.heic"])
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    let g = BatchRenameFormat(format: "{date} {name}", find: "IMG_", replace: "")
    #expect(g.newNames(for: ["IMG_1.png"], date: date).first?.hasSuffix(" 1.png") == true)
    let h = BatchRenameFormat(format: "{name}.{ext}.bak", caseChange: .uppercase)
    #expect(h.newNames(for: ["a.txt"]) == ["A.TXT.BAK"])
}

@Test func batchRenameNeverCollides() {
    let f = BatchRenameFormat(format: "photo")
    #expect(f.newNames(for: ["a.png", "b.png", "c.jpg"]) == ["photo.png", "photo 2.png", "photo.jpg"])
}

@Test func uniqueNames() {
    #expect(UniqueNames.make(["a.png", "a.png", "b"], existing: ["A.png"]) == ["a 2.png", "a 3.png", "b"])
}

@Test func resizeMaths() {
    #expect(ImageMath.targetSize(for: (4000, 3000), mode: .percentage(50)) == (2000, 1500))
    #expect(ImageMath.targetSize(for: (4000, 3000), mode: .fitWithin(width: 1000, height: 1000)) == (1000, 750))
    #expect(ImageMath.targetSize(for: (4000, 3000), mode: .exactHeight(300)) == (400, 300))
    #expect(ImageMath.targetSize(for: (10, 10), mode: .percentage(10_000)) == (40, 40))
}

@Test func stitchLayout() {
    let v = ImageMath.stitchLayout(sizes: [(100, 50), (80, 40)], direction: .vertical, spacing: 10)
    #expect(v.canvas == (100, 100))
    #expect(v.origins.map(\.y) == [0, 60])
    let h = ImageMath.stitchLayout(sizes: [(100, 50), (80, 40)], direction: .horizontal)
    #expect(h.canvas == (180, 50))
}

@Test func recentActions() {
    var r = RecentActions()
    for id in ["a", "b", "c", "a", "d", "e", "f"] { r.record(id) }
    #expect(r.top() == ["f", "e", "d", "a", "c"])
}

@Test func commandSearch() {
    let c = ActionID.allCases.map { (id: $0.rawValue, title: $0.title) }
    #expect(CommandSearch.rank(c, query: "zip", recent: []).first == ActionID.createZIP.rawValue)
    #expect(CommandSearch.rank(c, query: "res", recent: []).first == ActionID.resizeImages.rawValue)
    #expect(CommandSearch.rank(c, query: "cp", recent: [ActionID.copyPath.rawValue]).first == ActionID.copyPath.rawValue)
    #expect(CommandSearch.rank(c, query: "", recent: [ActionID.moveToTrash.rawValue]).first == ActionID.moveToTrash.rawValue)
    #expect(CommandSearch.score("xyz", in: "Resize…") == nil)
}
