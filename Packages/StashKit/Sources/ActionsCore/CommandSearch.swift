import Foundation

/// Recently used actions, newest first (C10 "Recent Actions", Command Bar ordering).
public struct RecentActions: Codable, Equatable, Sendable {
    public private(set) var ids: [String] = []
    public static let limit = 5
    public init() {}

    public mutating func record(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > 20 { ids.removeLast(ids.count - 20) }
    }

    public func top(_ n: Int = limit) -> [String] { Array(ids.prefix(n)) }
}

/// Fuzzy matching for the Command Bar (G11): every query character must appear in order; earlier,
/// consecutive and word-start matches score higher. Recent actions break ties.
public enum CommandSearch {
    public static func score(_ query: String, in title: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let t = Array(title.lowercased())
        var score = 0, ti = 0, last = -2
        for ch in q {
            // Prefer the next occurrence at a word start ("cp" → Copy Path), else the next one at all.
            let wordStart = t.indices[ti...].first { t[$0] == ch && ($0 == 0 || t[$0 - 1] == " ") }
            guard let found = wordStart ?? t[ti...].firstIndex(of: ch) else { return nil }
            score += 10
            if found == last + 1 { score += 15 }                         // consecutive
            if found == 0 || t[found - 1] == " " { score += 20 }          // word start
            score -= min(found - ti, 10)                                  // gap penalty
            last = found
            ti = found + 1
        }
        if title.lowercased().hasPrefix(query.lowercased()) { score += 50 }
        return score
    }

    /// Ranks `(id, title)` candidates for a query. Empty query: recent first, then catalogue order.
    public static func rank(_ candidates: [(id: String, title: String)], query: String, recent: [String]) -> [String] {
        let recentRank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let scored = candidates.enumerated().compactMap { index, c -> (String, Int, Int, Int)? in
            guard let s = score(query, in: c.title) else { return nil }
            return (c.id, s, recentRank[c.id] ?? Int.max, index)
        }
        return scored.sorted {
            if query.isEmpty { return ($0.2, $0.3) < ($1.2, $1.3) }
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return ($0.2, $0.3) < ($1.2, $1.3)
        }.map(\.0)
    }
}
