import Foundation

/// Intelligent Shelf Naming (M4): builds the prompt for the on-device model from file names, types and
/// locations only (never contents), and cleans up what the model returns.
public enum ShelfNaming {
    public static let instructions = """
        You name groups of files for a desktop shelf. Reply with only a short title of one to four words, \
        in title case, with no quotes, emoji or trailing punctuation. Describe what the files have in common, \
        such as a project, topic, event or document type. Do not mention counts or the word "files".
        """

    /// The signature changes when the set of items changes, so a name is regenerated only when needed.
    public static func signature(of items: [ShelfItem]) -> String {
        items.map(\.id.uuidString).sorted().joined(separator: ",")
    }

    /// Whether naming is worth running: needs a few meaningful names and no user-chosen name.
    public static func shouldName(_ shelf: Shelf) -> Bool {
        guard shelf.customName?.isEmpty ?? true, !shelf.items.isEmpty else { return false }
        return shelf.items.contains { !isGenericName($0.url.deletingPathExtension().lastPathComponent) }
    }

    public static func prompt(for items: [ShelfItem], limit: Int = 25) -> String {
        var lines = ["Files:"]
        for item in items.prefix(limit) {
            switch item.kind {
            case .link:
                lines.append("- link: \(item.linkTarget?.host() ?? item.name)")
            case .text:
                lines.append("- text snippet")
            case .file, .received:
                let folder = item.url.deletingLastPathComponent().lastPathComponent
                let location = item.kind == .file && !folder.isEmpty && folder != "/" ? " (in \(folder))" : ""
                lines.append("- \(item.name)\(location)")
            }
        }
        if items.count > limit { lines.append("- and \(items.count - limit) more") }
        lines.append("Title:")
        return lines.joined(separator: "\n")
    }

    /// Strips quotes, prefixes and punctuation; nil if the result isn't a usable short title.
    public static func sanitize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line = s.split(whereSeparator: \.isNewline).first { s = String(line) }
        for prefix in ["Title:", "title:", "Name:", "Shelf:"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        let strip = CharacterSet(charactersIn: "\"'“”‘’`*#.:;,!?-–— ").union(.whitespaces)
        s = s.trimmingCharacters(in: strip)
        let words = s.split(separator: " ")
        guard !words.isEmpty else { return nil }
        s = words.prefix(5).joined(separator: " ")
        if s.count > 40 { s = String(s.prefix(40)).trimmingCharacters(in: .whitespaces) }
        guard s.contains(where: \.isLetter) else { return nil }
        let lowered = s.lowercased()
        let refusals = ["i ", "i'm", "sorry", "as an ", "here is", "here's"]
        if ["untitled", "files", "items", "shelf", "unknown"].contains(lowered) || refusals.contains(where: lowered.hasPrefix) {
            return nil
        }
        return s
    }

    /// "IMG_1234", "Screenshot 2026-…", "untitled", "document (1)" carry no meaning on their own.
    static func isGenericName(_ base: String) -> Bool {
        let lowered = base.lowercased()
        let letters = lowered.filter(\.isLetter)
        if letters.count < 3 { return true }
        let generic = ["img", "dsc", "image", "untitled", "document", "file", "pxl", "screenshot", "screen shot", "scan"]
        return generic.contains { lowered.hasPrefix($0) } && letters.count <= 14
    }
}
