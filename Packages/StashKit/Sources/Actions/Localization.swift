#if canImport(AppKit)
import ActionsCore
import ShelfUI

public extension ActionID {
    /// The menu title in the user's language.
    var localizedTitle: String { localized(title) }
}

public extension ActionID.Category {
    var localizedTitle: String { localized(title) }
}
#endif
