import Foundation

/// Batch rename (E9, G8): a format with tokens plus optional find/replace and case change.
///
/// Tokens: `{name}` original name without extension, `{counter}` running number (start and padding
/// configurable), `{date}` today as yyyy-MM-dd, `{ext}` original extension. The extension is kept unless
/// the format contains `{ext}` explicitly.
public struct BatchRenameFormat: Codable, Equatable, Sendable {
    public enum CaseChange: String, Codable, CaseIterable, Sendable { case none, lowercase, uppercase, capitalized }

    public var format: String
    public var counterStart: Int
    public var counterPadding: Int
    public var find: String
    public var replace: String
    public var caseChange: CaseChange

    public init(format: String = "{name}", counterStart: Int = 1, counterPadding: Int = 0, find: String = "",
                replace: String = "", caseChange: CaseChange = .none) {
        self.format = format
        self.counterStart = counterStart
        self.counterPadding = counterPadding
        self.find = find
        self.replace = replace
        self.caseChange = caseChange
    }

    public func newNames(for names: [String], date: Date = Date()) -> [String] {
        let day: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: date)
        }()
        var used: Set<String> = []
        return names.enumerated().map { index, original in
            let ns = original as NSString
            let ext = ns.pathExtension
            var stem = ns.deletingPathExtension
            if !find.isEmpty { stem = stem.replacingOccurrences(of: find, with: replace) }
            let number = String(counterStart + index)
            let counter = counterPadding > number.count ? String(repeating: "0", count: counterPadding - number.count) + number : number
            var result = format
                .replacingOccurrences(of: "{name}", with: stem)
                .replacingOccurrences(of: "{counter}", with: counter)
                .replacingOccurrences(of: "{date}", with: day)
            let explicitExt = result.contains("{ext}")
            result = result.replacingOccurrences(of: "{ext}", with: ext)
            switch caseChange {
            case .none: break
            case .lowercase: result = result.lowercased()
            case .uppercase: result = result.uppercased()
            case .capitalized: result = result.capitalized
            }
            result = result.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespaces)
            if result.isEmpty { result = stem }
            if !explicitExt, !ext.isEmpty { result += "." + ext }
            // Never produce two identical names in one batch.
            var unique = result, n = 2
            while used.contains(unique.lowercased()) {
                let u = unique as NSString
                unique = u.pathExtension.isEmpty ? "\(result) \(n)" : "\((result as NSString).deletingPathExtension) \(n).\(u.pathExtension)"
                n += 1
            }
            used.insert(unique.lowercased())
            return unique
        }
    }
}

/// Unique destination names inside one folder: "a.png", "a 2.png", "a 3.png" (ZIP staging, Copy to).
public enum UniqueNames {
    public static func make(_ names: [String], existing: Set<String> = []) -> [String] {
        var used = Set(existing.map { $0.lowercased() })
        return names.map { name in
            var candidate = name, n = 2
            let ns = name as NSString
            while used.contains(candidate.lowercased()) {
                candidate = ns.pathExtension.isEmpty ? "\(name) \(n)" : "\(ns.deletingPathExtension) \(n).\(ns.pathExtension)"
                n += 1
            }
            used.insert(candidate.lowercased())
            return candidate
        }
    }
}
