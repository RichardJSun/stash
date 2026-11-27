import Foundation
import Testing
@testable import ActionsCore
@testable import Preferences

@Test func presetValuesRoundTrip() {
    for v: PresetValue in [.text("a:b"), .number(42.5), .bool(true), .choice("public.jpeg"), .folder("/Users/me/Out")] {
        #expect(PresetValue(encoded: v.encoded) == v)
    }
    #expect(PresetValue(encoded: "x") == nil)
    #expect(PresetValue(encoded: "n:abc") == nil)
}

@Test func instantActionLimits() {
    var c = InstantActionsConfig()
    #expect(c.slots.count == 4)
    let removedAtMinimum = c.remove(c.slots[0].id)
    #expect(!removedAtMinimum)  // minimum 4
    for _ in 0..<5 { let added = c.add(.builtIn(.copyPath)); #expect(added) }
    let addedPastMaximum = c.add(.builtIn(.copyPath))
    #expect(!addedPastMaximum)  // maximum 9
    let removed = c.remove(c.slots[0].id)
    #expect(removed)
    let first = c.slots[0].id
    c.move(from: 0, to: 3)
    #expect(c.slots[3].id == first)
}

@Test func customIconsOnlyForFileActions() {
    #expect(!InstantActionSlot(target: .builtIn(.airDrop)).allowsCustomIcon)
    #expect(!InstantActionSlot(target: .builtIn(.uploadICloud)).allowsCustomIcon)
    #expect(InstantActionSlot(target: .builtIn(.resizeImages)).allowsCustomIcon)
    #expect(InstantActionSlot(target: .script(UUID())).allowsCustomIcon)
}

@Test func scriptKind() {
    #expect(CustomScript(name: "a", path: "/x/upload.sh").kind == .shell)
    #expect(CustomScript(name: "b", path: "/x/Resize.workflow").kind == .automator)
}

@Test func settingsKeepUserActions() throws {
    var s = StashSettings()
    s.customActions = [CustomAction(name: "Half size", action: .resizeImages, parameters: ["percent": "n:50", "mode": "c:percent"])]
    s.customScripts = [CustomScript(name: "Upload", path: "/tmp/u.sh", output: .copyToClipboard)]
    s.instantActions.slots[0].symbol = "bolt"
    let decoded = try JSONDecoder().decode(StashSettings.self, from: JSONEncoder().encode(s))
    #expect(decoded == s)
}
