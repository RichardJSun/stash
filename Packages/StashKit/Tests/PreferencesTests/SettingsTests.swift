import Foundation
import Testing
@testable import Preferences
@testable import StashCore

@Test func defaultsMatchDropover() {
    let s = StashSettings()
    #expect(s.globalShortcuts[.newShelf]?.displayString == "⌥⇧Space")
    #expect(s.globalShortcuts[.newClipboardShelf]?.displayString == "⌥⇧A")
    #expect(s.globalShortcuts[.closeAllShelves]?.displayString == "⌃⌥W")
    #expect(s.globalShortcuts[.reopenLastShelf]?.enabled == false)
    #expect(s.shelfShortcuts[.close]?.displayString == "⌘W")
    #expect(s.shelfShortcuts[.openDetail]?.enabled == false)
    #expect(s.shakeEnabled && s.shakeSensitivity == .default)
}

@Test func roundTripAndForwardCompatibility() throws {
    var s = StashSettings()
    s.shakeSensitivity = .highest
    s.ignoredApplications = ["com.apple.Terminal"]
    s.globalShortcuts[.newShelf]?.enabled = false
    let data = try JSONEncoder().encode(s)
    #expect(try JSONDecoder().decode(StashSettings.self, from: data) == s)

    // An old store missing most keys still decodes, with defaults filled in.
    let old = try JSONDecoder().decode(StashSettings.self, from: Data(#"{"shakeEnabled":false,"globalShortcuts":{}}"#.utf8))
    #expect(old.shakeEnabled == false)
    #expect(old.globalShortcuts[.newShelf] == GlobalShortcut.defaults[.newShelf])
    #expect(old.snapIntoPlace == false)
}

@Test func shelfShortcutMatching() {
    let b = ShelfShortcut.defaults
    #expect(ShelfShortcut.match(keyCode: KeyCode.w, modifiers: .command, in: b) == .close)
    #expect(ShelfShortcut.match(keyCode: KeyCode.d, modifiers: .shift, in: b) == .dockNearestEdge)
    #expect(ShelfShortcut.match(keyCode: KeyCode.tab, modifiers: [], in: b) == nil)  // disabled by default
    #expect(ShelfShortcut.match(keyCode: KeyCode.w, modifiers: [], in: b) == nil)
}

@Test func ignoredApplications() {
    var s = StashSettings()
    s.ignoredApplications = ["com.example.game"]
    #expect(s.isIgnored(bundleIdentifier: "com.example.game"))
    #expect(!s.isIgnored(bundleIdentifier: "com.apple.finder"))
    #expect(!s.isIgnored(bundleIdentifier: nil))
}

@Test func storePersists() {
    let suite = UserDefaults(suiteName: "stash-tests-\(UUID().uuidString)")!
    let store = SettingsStore(defaults: suite)
    store.update { $0.snapIntoPlace = true }
    #expect(SettingsStore(defaults: suite).settings.snapIntoPlace)
}
