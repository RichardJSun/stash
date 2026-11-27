import Foundation

/// `stash://` commands used by the Share extension, Control Center controls, widgets, Alfred/Raycast
/// and scripts (N1, N4, N5, N7). Unknown or malformed URLs parse to nil.
public enum StashURL: Equatable, Sendable {
    case newShelf
    case clipboardShelf
    case reopenLastShelf
    case closeAllShelves
    case toggleDocking
    case selectShelf
    case add([URL])
    /// Text and links shared from sandboxed extensions, which can't write into Stash's cache.
    case addText(String)
    case addLink(URL, title: String?)
    case openShelf(UUID)
    case settings(section: String?)

    public static let scheme = "stash"

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let command = (url.host() ?? url.path).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch command {
        case "new-shelf": self = .newShelf
        case "clipboard-shelf": self = .clipboardShelf
        case "reopen-last": self = .reopenLastShelf
        case "close-all": self = .closeAllShelves
        case "toggle-docking": self = .toggleDocking
        case "select-shelf": self = .selectShelf
        case "add":
            let files = items.filter { $0.name == "file" }.compactMap(\.value).filter { $0.hasPrefix("/") }
                .map { URL(fileURLWithPath: $0) }
            guard !files.isEmpty else { return nil }
            self = .add(files)
        case "add-text":
            guard let text = items.first(where: { $0.name == "text" })?.value, !text.isEmpty else { return nil }
            self = .addText(text)
        case "add-link":
            guard let raw = items.first(where: { $0.name == "url" })?.value, let link = URL(string: raw),
                  ["http", "https"].contains(link.scheme?.lowercased() ?? "") else { return nil }
            self = .addLink(link, title: items.first { $0.name == "title" }?.value)
        case "open-shelf":
            guard let id = items.first(where: { $0.name == "id" })?.value.flatMap(UUID.init(uuidString:)) else { return nil }
            self = .openShelf(id)
        case "settings": self = .settings(section: items.first { $0.name == "section" }?.value)
        default: return nil
        }
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        switch self {
        case .newShelf: c.host = "new-shelf"
        case .clipboardShelf: c.host = "clipboard-shelf"
        case .reopenLastShelf: c.host = "reopen-last"
        case .closeAllShelves: c.host = "close-all"
        case .toggleDocking: c.host = "toggle-docking"
        case .selectShelf: c.host = "select-shelf"
        case .add(let files):
            c.host = "add"
            c.queryItems = files.map { URLQueryItem(name: "file", value: $0.path) }
        case .addText(let text):
            c.host = "add-text"
            c.queryItems = [URLQueryItem(name: "text", value: text)]
        case .addLink(let link, let title):
            c.host = "add-link"
            c.queryItems = [URLQueryItem(name: "url", value: link.absoluteString)] + (title.map { [URLQueryItem(name: "title", value: $0)] } ?? [])
        case .openShelf(let id):
            c.host = "open-shelf"
            c.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        case .settings(let section):
            c.host = "settings"
            if let section { c.queryItems = [URLQueryItem(name: "section", value: section)] }
        }
        return c.url!
    }
}
