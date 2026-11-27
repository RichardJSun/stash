import Foundation

/// Why the app is reading the *general* pasteboard. macOS shows a privacy alert for programmatic
/// general-pasteboard reads that are not paste-related user actions, so every read must state a
/// reason. There is deliberately no "background" case (plan §1, checklist Q6).
public enum PasteboardAccessReason: Sendable {
    /// ⌘V into a shelf, or a "Paste" menu item: never prompts.
    case userPaste
    /// An explicit user command such as the "New Clipboard Shelf" hotkey: may prompt.
    case userCommand
}

/// Reads the general pasteboard. Implemented with NSPasteboard in the app, faked in tests.
@MainActor
public protocol GeneralPasteboardReading: AnyObject {
    func readItems(reason: PasteboardAccessReason) -> [ShelfItem]
}

/// A modifier-flag set independent of AppKit/Carbon so trigger logic stays testable on Linux.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift = KeyModifiers(rawValue: 1 << 3)
}

/// A global keyboard shortcut (checklist B). `keyCode` is a macOS virtual key code.
public struct HotKeyCombo: Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: KeyModifiers
    public init(keyCode: UInt32, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// ⌥⇧Space: default "New shelf" (B1).
    public static let newShelf = HotKeyCombo(keyCode: 49, modifiers: [.option, .shift])
}

/// Registers global hotkeys without the Accessibility permission (Carbon RegisterEventHotKey).
@MainActor
public protocol HotKeyRegistering: AnyObject {
    @discardableResult
    func register(_ combo: HotKeyCombo, handler: @escaping @MainActor () -> Void) -> Bool
    func unregisterAll()
}
