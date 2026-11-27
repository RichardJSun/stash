import Foundation
import Testing
@testable import FolderWatch

@Test func noRulesMatchEverything() {
    #expect(FolderRules.matches([], FileFacts(name: "a.bin", size: 1)))
}

@Test func nameAndExtension() {
    let shot = FileFacts(name: "Screenshot 2026-11-27.png", size: 2_000_000)
    #expect(FolderRule(field: .name, op: .beginsWith, value: "screenshot").matches(shot, caseSensitive: false))
    #expect(!FolderRule(field: .name, op: .beginsWith, value: "screenshot").matches(shot, caseSensitive: true))
    #expect(FolderRule(field: .fileExtension, op: .is, value: ".PNG").matches(shot, caseSensitive: false))
    #expect(FolderRule(field: .kind, op: .is, value: "image").matches(shot, caseSensitive: false))
}

@Test func sizeComparisons() {
    let big = FileFacts(name: "movie.mov", size: 3_000_000_000)
    #expect(FolderRule(field: .fileSize, op: .greaterThan, value: "1", sizeUnit: .gb).matches(big, caseSensitive: false))
    #expect(!FolderRule(field: .fileSize, op: .lessThan, value: "1,5", sizeUnit: .gb).matches(big, caseSensitive: false))
}

@Test func andBindsTighterThanOr() {
    // (kind is video AND size > 1 GB) OR extension is pdf — the example from Dropover's rule editor.
    let rules = [
        FolderRule(field: .kind, op: .is, value: "movie"),
        FolderRule(join: .and, field: .fileSize, op: .greaterThan, value: "1", sizeUnit: .gb),
        FolderRule(join: .or, field: .fileExtension, op: .is, value: "pdf"),
    ]
    #expect(FolderRules.matches(rules, FileFacts(name: "a.mov", size: 2_000_000_000)))
    #expect(!FolderRules.matches(rules, FileFacts(name: "a.mov", size: 5)))
    #expect(FolderRules.matches(rules, FileFacts(name: "doc.pdf", size: 5)))
    #expect(!FolderRules.matches(rules, FileFacts(name: "doc.txt", size: 5)))
}

@Test func partialDownloadsIgnored() {
    #expect(FolderRules.isIgnorable(name: "movie.mp4.crdownload"))
    #expect(FolderRules.isIgnorable(name: ".DS_Store"))
    #expect(FolderRules.isIgnorable(name: "~$report.docx"))
    #expect(!FolderRules.isIgnorable(name: "report.docx"))
}

@Test func screenshotFoldersOnlyTakeScreenshots() {
    let folder = WatchedFolder(path: "/Users/me/Desktop", purpose: .screenshots)
    #expect(folder.showIn == .existingShelf)
    #expect(folder.accepts(FileFacts(name: "Screenshot.png", size: 1, isScreenshot: true)))
    #expect(!folder.accepts(FileFacts(name: "notes.txt", size: 1)))
}

@Test func screencaptureArguments() {
    var s = ScreenshotSettings()
    s.format = .jpg
    s.excludeWindowShadow = true
    #expect(s.arguments(for: .window, display: nil, path: "/tmp/x.jpg") == ["-x", "-t", "jpg", "-i", "-W", "-o", "/tmp/x.jpg"])
    #expect(s.arguments(for: .screen, display: 2, path: "/tmp/x.jpg") == ["-x", "-t", "jpg", "-D", "2", "/tmp/x.jpg"])
    #expect(ScreenshotSettings.fileName(at: Date(timeIntervalSince1970: 0), format: .png).hasSuffix(".png"))
}

@Test func roundTrip() throws {
    var f = WatchedFolder(path: "/Users/me/Downloads")
    f.rules = [FolderRule(field: .name, op: .contains, value: "invoice")]
    #expect(try JSONDecoder().decode(WatchedFolder.self, from: JSONEncoder().encode(f)) == f)
}
