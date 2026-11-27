#if canImport(AppKit)
import AppKit
import StashCore

/// The only code that reads the general pasteboard. Every read states why (plan §1, Q6).
@MainActor
public final class GeneralPasteboard: GeneralPasteboardReading {
    private let reader = DropReader()
    public init() {}

    public func readItems(reason: PasteboardAccessReason) -> [ShelfItem] {
        // Promises cannot be received outside a drag, so DropReader skips them here.
        reader.read(NSPasteboard.general) { _ in }.items
    }

    /// Whether the system will ask before Stash reads the clipboard for a non-paste command.
    public var willPromptForCommands: Bool {
        if #available(macOS 15.4, *) { return NSPasteboard.general.accessBehavior == .ask || NSPasteboard.general.accessBehavior == .default }
        return false
    }
}
#endif
