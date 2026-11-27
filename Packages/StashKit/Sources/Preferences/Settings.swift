import ActionsCore
import CloudUpload
import DragDetection
import FolderWatch
import Foundation
import StashCore

/// Every user setting, as one Codable value (Settings window sections, checklist O).
/// Missing keys decode to defaults, so adding a setting never breaks stored preferences.
public struct StashSettings: Codable, Equatable, Sendable {
    // MARK: Shelf Activation (A1–A7)
    public var shakeEnabled = true
    public var shakeSensitivity: ShakeDetector.Sensitivity = .default
    public var modifierActivationEnabled = false
    public var activationModifier: ActivationModifier = .shift
    public var dropToNotchEnabled = true
    public var notchHighlight: NotchHighlight = .whileDragging
    public var defaultLocation: ShelfLocation = .nearCursor
    public var ignoredApplications: [String] = []  // bundle identifiers

    // MARK: Keyboard shortcuts (B, C)
    public var globalShortcuts: [GlobalShortcut: ShortcutBinding] = GlobalShortcut.defaults
    public var shelfShortcuts: [ShelfShortcut: ShortcutBinding] = ShelfShortcut.defaults

    // MARK: Shelf Interaction
    public var alwaysCopyWhenDraggingOut = false
    public var keepShelvesOpenAfterDraggingOut = false
    public var autoCloseDetailView = false
    public var takeFocusWhenShown = false
    public var snapIntoPlace = false
    public var retractOnFirstDrop = false
    public var keepInOwnSpace = false
    public var distinguishByColor = true
    public var doubleClickQuickLook = true
    public var defaultSortOrder: ShelfSortOrder = .dateAdded
    public var intelligentNaming = true
    public var addingFilesBehavior: AddingFilesBehavior = .newShelf

    // MARK: Actions (G3, G10, G12)
    /// Actions shown directly in the shelf menu; everything else goes under "All Actions".
    public var mainMenuActions: [String] = StashSettings.defaultMainMenuActions
    public var outputDestination: OutputDestination = .currentShelf
    /// Folders recently used by Copy to / Move to (4.10).
    public var recentDestinations: [String] = []
    public var recentActions = RecentActions()

    public static let defaultMainMenuActions: [String] = [
        ActionID.openWith, .showInFinder, .quickLook, .airDrop, .mail, .messages, .addToPhotos, .shareMore,
        .uploadStashS3, .uploadICloud, .uploadDropbox, .uploadGoogleDrive, .uploadOneDrive, .uploadImgur,
        .addFromClipboard, .copyItems, .copyPath,
    ].map(\.rawValue)

    public mutating func rememberDestination(_ url: URL) {
        recentDestinations.removeAll { $0 == url.path }
        recentDestinations.insert(url.path, at: 0)
        if recentDestinations.count > 5 { recentDestinations.removeLast(recentDestinations.count - 5) }
    }

    // MARK: Instant Actions, Custom Actions, Custom Scripts (H, G13, G14)
    public var instantActions = InstantActionsConfig()
    public var customActions: [CustomAction] = []
    public var customScripts: [CustomScript] = []

    // MARK: Folder Monitoring and Screenshots (K1–K5)
    public var watchedFolders: [WatchedFolder] = []
    public var screenshots = ScreenshotSettings()

    // MARK: Cloud Sharing (I2–I10)
    public var cloud = CloudSettings()

    // MARK: General
    public var showMenuBarIcon = true
    public var menuBarIcon: MenuBarIcon = .tray
    public var onlineFeaturesEnabled = true

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: AnyKey.self)
        func read<T: Decodable>(_ key: String, into value: inout T) {
            if let v = try? c.decode(T.self, forKey: AnyKey(key)) { value = v }
        }
        read("shakeEnabled", into: &shakeEnabled)
        read("shakeSensitivity", into: &shakeSensitivity)
        read("modifierActivationEnabled", into: &modifierActivationEnabled)
        read("activationModifier", into: &activationModifier)
        read("dropToNotchEnabled", into: &dropToNotchEnabled)
        read("notchHighlight", into: &notchHighlight)
        read("defaultLocation", into: &defaultLocation)
        read("ignoredApplications", into: &ignoredApplications)
        read("globalShortcuts", into: &globalShortcuts)
        read("shelfShortcuts", into: &shelfShortcuts)
        read("alwaysCopyWhenDraggingOut", into: &alwaysCopyWhenDraggingOut)
        read("keepShelvesOpenAfterDraggingOut", into: &keepShelvesOpenAfterDraggingOut)
        read("autoCloseDetailView", into: &autoCloseDetailView)
        read("takeFocusWhenShown", into: &takeFocusWhenShown)
        read("snapIntoPlace", into: &snapIntoPlace)
        read("retractOnFirstDrop", into: &retractOnFirstDrop)
        read("keepInOwnSpace", into: &keepInOwnSpace)
        read("distinguishByColor", into: &distinguishByColor)
        read("doubleClickQuickLook", into: &doubleClickQuickLook)
        read("defaultSortOrder", into: &defaultSortOrder)
        read("intelligentNaming", into: &intelligentNaming)
        read("addingFilesBehavior", into: &addingFilesBehavior)
        read("mainMenuActions", into: &mainMenuActions)
        read("outputDestination", into: &outputDestination)
        read("recentDestinations", into: &recentDestinations)
        read("recentActions", into: &recentActions)
        read("instantActions", into: &instantActions)
        read("customActions", into: &customActions)
        read("customScripts", into: &customScripts)
        read("watchedFolders", into: &watchedFolders)
        read("screenshots", into: &screenshots)
        read("cloud", into: &cloud)
        read("showMenuBarIcon", into: &showMenuBarIcon)
        read("menuBarIcon", into: &menuBarIcon)
        read("onlineFeaturesEnabled", into: &onlineFeaturesEnabled)
        // Fill in shortcuts added after the stored copy was written.
        for (k, v) in GlobalShortcut.defaults where globalShortcuts[k] == nil { globalShortcuts[k] = v }
        for (k, v) in ShelfShortcut.defaults where shelfShortcuts[k] == nil { shelfShortcuts[k] = v }
    }

    public var dragOutPolicy: DragOutPolicy {
        DragOutPolicy(alwaysCopy: alwaysCopyWhenDraggingOut, keepShelvesOpen: keepShelvesOpenAfterDraggingOut)
    }

    /// Whether a drag started in this app should be ignored by the shake and modifier triggers.
    public func isIgnored(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return ignoredApplications.contains(bundleIdentifier)
    }
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension ShakeDetector.Sensitivity: Codable {}

public enum ActivationModifier: String, Codable, CaseIterable, Sendable {
    case shift, option, control, command
    public var modifiers: KeyModifiers {
        switch self { case .shift: .shift; case .option: .option; case .control: .control; case .command: .command }
    }
    public var title: String {
        switch self { case .shift: "⇧ Shift"; case .option: "⌥ Option"; case .control: "⌃ Control"; case .command: "⌘ Command" }
    }
}

public enum NotchHighlight: String, Codable, CaseIterable, Sendable {
    case whileDragging, whenHovering, never
    public var title: String {
        switch self { case .whileDragging: "Always Highlight While Dragging"; case .whenHovering: "Highlight When Hovering"; case .never: "Never Highlight" }
    }
}

/// Where shelves appear when not created by a shake (A6).
public enum ShelfLocation: String, Codable, CaseIterable, Sendable {
    case nearCursor, topLeft, topRight, bottomLeft, bottomRight
    public var title: String {
        switch self {
        case .nearCursor: "Nearby Cursor"
        case .topLeft: "Top Left Corner"
        case .topRight: "Top Right Corner"
        case .bottomLeft: "Bottom Left Corner"
        case .bottomRight: "Bottom Right Corner"
        }
    }
}

/// Where files from shortcuts, integrations and automations go (N8).
public enum AddingFilesBehavior: String, Codable, CaseIterable, Sendable {
    case newShelf, previousShelf
    public var title: String { self == .newShelf ? "Show in New Shelf" : "Add to Previous Shelf" }
}

public enum MenuBarIcon: String, Codable, CaseIterable, Sendable {
    case tray, stack, shelf, transparent
    public var symbolName: String {
        switch self {
        case .tray: "tray.full"
        case .stack: "square.stack.3d.up"
        case .shelf: "archivebox"
        case .transparent: "circle.dotted"
        }
    }
}

/// A rebindable shortcut: the key combination plus whether it is enabled.
public struct ShortcutBinding: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt8
    public var enabled: Bool

    public init(keyCode: UInt32, modifiers: KeyModifiers, enabled: Bool = true) {
        self.keyCode = keyCode
        self.modifiers = modifiers.rawValue
        self.enabled = enabled
    }

    public var combo: HotKeyCombo { HotKeyCombo(keyCode: keyCode, modifiers: KeyModifiers(rawValue: modifiers)) }

    /// "⌥⇧Space", "⌘W"...
    public var displayString: String {
        let m = KeyModifiers(rawValue: modifiers)
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }
}

/// Global shortcuts (checklist B) with their defaults from Dropover 5.4.
public enum GlobalShortcut: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case newShelf, newClipboardShelf, selectShelf, reopenLastShelf, closeAllShelves, toggleDocking
    case captureScreen, captureWindow, captureArea

    public var title: String {
        switch self {
        case .newShelf: "New Shelf"
        case .newClipboardShelf: "New Clipboard Shelf"
        case .selectShelf: "Select Shelf"
        case .reopenLastShelf: "Reopen Last Closed Shelf"
        case .closeAllShelves: "Close All Shelves"
        case .toggleDocking: "Toggle Docking for All Shelves"
        case .captureScreen: "Capture Entire Screen"
        case .captureWindow: "Capture Window"
        case .captureArea: "Capture Selected Area"
        }
    }

    public static let defaults: [GlobalShortcut: ShortcutBinding] = [
        .newShelf: .init(keyCode: KeyCode.space, modifiers: [.option, .shift]),
        .newClipboardShelf: .init(keyCode: KeyCode.a, modifiers: [.option, .shift]),
        .selectShelf: .init(keyCode: KeyCode.s, modifiers: [.option, .shift]),
        .reopenLastShelf: .init(keyCode: KeyCode.r, modifiers: [.option, .shift], enabled: false),
        .closeAllShelves: .init(keyCode: KeyCode.w, modifiers: [.control, .option], enabled: false),
        .toggleDocking: .init(keyCode: KeyCode.d, modifiers: [.option, .shift], enabled: false),
        .captureScreen: .init(keyCode: KeyCode.three, modifiers: [.option, .shift], enabled: false),
        .captureWindow: .init(keyCode: KeyCode.four, modifiers: [.option, .shift], enabled: false),
        .captureArea: .init(keyCode: KeyCode.five, modifiers: [.option, .shift], enabled: false),
    ]
}

/// Shelf shortcuts (checklist C): only active while a shelf is the key window.
public enum ShelfShortcut: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case close, quickLook, dockNearestEdge, dockLeft, dockRight, commandBar, clear, copy, paste, actionMenu, openDetail

    public var title: String {
        switch self {
        case .close: "Close"
        case .quickLook: "Quick Look"
        case .dockNearestEdge: "Dock to Nearest Edge"
        case .dockLeft: "Dock to Left Edge"
        case .dockRight: "Dock to Right Edge"
        case .commandBar: "Command Bar"
        case .clear: "Clear Contents"
        case .copy: "Copy Contents"
        case .paste: "Paste Contents"
        case .actionMenu: "Action Menu"
        case .openDetail: "Open Detail View"
        }
    }

    public static let defaults: [ShelfShortcut: ShortcutBinding] = [
        .close: .init(keyCode: KeyCode.w, modifiers: .command),
        .quickLook: .init(keyCode: KeyCode.space, modifiers: []),
        .dockNearestEdge: .init(keyCode: KeyCode.d, modifiers: .shift),
        .dockLeft: .init(keyCode: KeyCode.leftArrow, modifiers: .shift),
        .dockRight: .init(keyCode: KeyCode.rightArrow, modifiers: .shift),
        .commandBar: .init(keyCode: KeyCode.k, modifiers: .command),
        .clear: .init(keyCode: KeyCode.delete, modifiers: []),
        .copy: .init(keyCode: KeyCode.c, modifiers: .command),
        .paste: .init(keyCode: KeyCode.v, modifiers: .command),
        .actionMenu: .init(keyCode: KeyCode.returnKey, modifiers: []),
        .openDetail: .init(keyCode: KeyCode.tab, modifiers: [], enabled: false),
    ]

    /// Finds the shortcut matching a key press.
    public static func match(
        keyCode: UInt32, modifiers: KeyModifiers, in bindings: [ShelfShortcut: ShortcutBinding]
    ) -> ShelfShortcut? {
        allCases.first {
            guard let b = bindings[$0], b.enabled else { return false }
            return b.keyCode == keyCode && KeyModifiers(rawValue: b.modifiers) == modifiers
        }
    }
}

/// macOS virtual key codes used by the defaults.
public enum KeyCode {
    public static let a: UInt32 = 0, s: UInt32 = 1, d: UInt32 = 2, c: UInt32 = 8, v: UInt32 = 9
    public static let w: UInt32 = 13, r: UInt32 = 15, k: UInt32 = 40
    public static let three: UInt32 = 20, four: UInt32 = 21, five: UInt32 = 23
    public static let returnKey: UInt32 = 36, tab: UInt32 = 48, space: UInt32 = 49, delete: UInt32 = 51
    public static let escape: UInt32 = 53, leftArrow: UInt32 = 123, rightArrow: UInt32 = 124
}

enum KeyNames {
    static let names: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 25: "9", 26: "7",
        28: "8", 29: "0", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
    static func name(for code: UInt32) -> String { names[code] ?? "Key \(code)" }
}
