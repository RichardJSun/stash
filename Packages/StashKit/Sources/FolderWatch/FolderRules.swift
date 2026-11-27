import Foundation

/// What a rule can look at for a newly added file (K2).
public struct FileFacts: Sendable, Equatable {
    public var name: String
    public var size: Int64
    public var isDirectory: Bool
    public var isScreenshot: Bool

    public init(name: String, size: Int64, isDirectory: Bool = false, isScreenshot: Bool = false) {
        self.name = name
        self.size = size
        self.isDirectory = isDirectory
        self.isScreenshot = isScreenshot
    }

    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    public var kind: FileKind {
        if isDirectory { return .folder }
        return FileKind.allCases.first { $0.extensions.contains(fileExtension) } ?? .other
    }
}

public enum FileKind: String, Codable, CaseIterable, Sendable {
    case image, movie, audio, pdf, document, archive, folder, other

    public var title: String { rawValue.capitalized }

    var extensions: Set<String> {
        switch self {
        case .image: ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp", "raw", "dng", "svg"]
        case .movie: ["mov", "mp4", "m4v", "avi", "mkv", "webm"]
        case .audio: ["mp3", "m4a", "wav", "aiff", "aif", "flac", "caf", "aac"]
        case .pdf: ["pdf"]
        case .document: ["txt", "md", "rtf", "doc", "docx", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx", "csv"]
        case .archive: ["zip", "dmg", "tar", "gz", "tgz", "7z", "rar", "pkg"]
        case .folder, .other: []
        }
    }
}

/// One condition, joined to the previous one with AND or OR (Dropover 5.0 rule operators).
public struct FolderRule: Codable, Equatable, Identifiable, Sendable {
    public enum Field: String, Codable, CaseIterable, Sendable { case name, fileExtension, kind, fileSize }
    public enum Operator: String, Codable, CaseIterable, Sendable {
        case `is`, isNot, contains, doesNotContain, beginsWith, endsWith, greaterThan, lessThan
    }
    public enum Join: String, Codable, Sendable { case and, or }
    public enum SizeUnit: String, Codable, CaseIterable, Sendable {
        case bytes, kb, mb, gb
        var multiplier: Int64 { switch self { case .bytes: 1; case .kb: 1_000; case .mb: 1_000_000; case .gb: 1_000_000_000 } }
    }

    public var id = UUID()
    public var join: Join = .and
    public var field: Field
    public var op: Operator
    public var value: String
    public var sizeUnit: SizeUnit = .mb

    public init(join: Join = .and, field: Field, op: Operator, value: String, sizeUnit: SizeUnit = .mb) {
        self.join = join
        self.field = field
        self.op = op
        self.value = value
        self.sizeUnit = sizeUnit
    }

    public func matches(_ facts: FileFacts, caseSensitive: Bool) -> Bool {
        switch field {
        case .fileSize:
            guard let n = Double(value.replacingOccurrences(of: ",", with: ".")) else { return false }
            let limit = Int64(n * Double(sizeUnit.multiplier))
            switch op {
            case .greaterThan: return facts.size > limit
            case .lessThan: return facts.size < limit
            case .is: return facts.size == limit
            case .isNot: return facts.size != limit
            default: return false
            }
        case .name, .fileExtension, .kind:
            let subject: String = switch field {
            case .name: facts.name
            case .fileExtension: facts.fileExtension
            default: facts.kind.rawValue
            }
            let a = caseSensitive ? subject : subject.lowercased()
            var b = caseSensitive ? value : value.lowercased()
            if field == .fileExtension, b.hasPrefix(".") { b.removeFirst() }
            switch op {
            case .is: return a == b
            case .isNot: return a != b
            case .contains: return a.contains(b)
            case .doesNotContain: return !a.contains(b)
            case .beginsWith: return a.hasPrefix(b)
            case .endsWith: return a.hasSuffix(b)
            case .greaterThan: return a > b
            case .lessThan: return a < b
            }
        }
    }
}

public enum FolderRules {
    /// Evaluates rules left to right, AND binding tighter than OR. No rules = everything matches.
    public static func matches(_ rules: [FolderRule], _ facts: FileFacts, caseSensitive: Bool = false) -> Bool {
        guard let first = rules.first else { return true }
        var groups: [[FolderRule]] = [[first]]
        for rule in rules.dropFirst() {
            if rule.join == .or { groups.append([rule]) } else { groups[groups.count - 1].append(rule) }
        }
        return groups.contains { group in group.allSatisfy { $0.matches(facts, caseSensitive: caseSensitive) } }
    }

    /// Files still being written or that are never interesting.
    public static func isIgnorable(name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix(".") || lower.hasPrefix("~$") { return true }
        return ["download", "crdownload", "part", "partial", "tmp", "opdownload"].contains((lower as NSString).pathExtension)
    }
}

/// A monitored folder (K1–K4).
public struct WatchedFolder: Codable, Equatable, Identifiable, Sendable {
    public enum Purpose: String, Codable, Sendable { case files, screenshots }
    public enum ShowIn: String, Codable, CaseIterable, Sendable {
        case newShelf, existingShelf
        public var title: String { self == .newShelf ? "New Shelf" : "Existing Shelf" }
    }

    public var id = UUID()
    public var path: String
    public var bookmark: Data?
    public var enabled = true
    public var purpose: Purpose = .files
    public var includeSubfolders = false
    /// One shelf per detected file, otherwise files arriving together share a shelf.
    public var newShelfPerFile = false
    public var showIn: ShowIn = .newShelf
    public var rules: [FolderRule] = []
    public var caseSensitive = false
    /// Wait this long to collect files that arrive together and let apps finish writing (5.3).
    public var delaySeconds: Double = 1
    public var copyToClipboard = false
    public var showConfirmation = true

    public init(path: String, purpose: Purpose = .files) {
        self.path = path
        self.purpose = purpose
        if purpose == .screenshots { showIn = .existingShelf; delaySeconds = 0.5 }
    }

    public func accepts(_ facts: FileFacts) -> Bool {
        if purpose == .screenshots, !facts.isScreenshot { return false }
        return FolderRules.matches(rules, facts, caseSensitive: caseSensitive)
    }
}

/// Built-in screenshot capture settings (K5, Dropover 5.4).
public struct ScreenshotSettings: Codable, Equatable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case png, jpg, tiff
        public var title: String { rawValue.uppercased() }
    }
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case screen, window, area
        public var title: String {
            switch self { case .screen: "Capture Entire Screen"; case .window: "Capture Window"; case .area: "Capture Selected Area" }
        }
    }

    public var enabled = false
    public var saveFolder: String?
    public var showIn: WatchedFolder.ShowIn = .newShelf
    public var format: Format = .png
    public var excludeWindowShadow = false
    public var copyToClipboard = false
    public var menuBarModes: Set<Mode> = []

    public init() {}

    /// The `screencapture` arguments for a capture to `path` (interactive modes use the system UI).
    public func arguments(for mode: Mode, display: Int?, path: String) -> [String] {
        var args = ["-x", "-t", format.rawValue]
        switch mode {
        case .screen: if let display { args += ["-D", "\(display)"] }
        case .window: args += ["-i", "-W"] + (excludeWindowShadow ? ["-o"] : [])
        case .area: args += ["-i", "-s"]
        }
        return args + [path]
    }

    public static func fileName(at date: Date, format: Format) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(f.string(from: date)).\(format.rawValue)"
    }
}
