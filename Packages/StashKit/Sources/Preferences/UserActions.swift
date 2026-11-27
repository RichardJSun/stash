import ActionsCore
import Foundation

/// A built-in action with preset parameters and its own name (G13, 4.11): runs without a form.
public struct CustomAction: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var action: ActionID
    /// Form values encoded as tagged strings (see `PresetValue`).
    public var parameters: [String: String]
    public var showInMainMenu: Bool

    public init(id: UUID = UUID(), name: String, action: ActionID, parameters: [String: String] = [:], showInMainMenu: Bool = false) {
        self.id = id
        self.name = name
        self.action = action
        self.parameters = parameters
        self.showInMainMenu = showInMainMenu
    }

    /// Actions that make sense as custom actions (those with options, plus open/transfer targets).
    public static let supportedActions: [ActionID] = [
        .resizeImages, .convertImages, .compressImages, .stitchImages, .createPDF, .stitchPDFs, .protectPDF,
        .createZIP, .copyTo, .moveTo, .openWith, .batchRename,
    ]
}

/// A tagged string so form values survive JSON: `n:50`, `t:hello`, `b:1`, `c:jpeg`, `f:/path`.
public enum PresetValue: Equatable, Sendable {
    case text(String), number(Double), bool(Bool), choice(String), folder(String)

    public init?(encoded: String) {
        guard encoded.count >= 2, encoded.dropFirst().first == ":" else { return nil }
        let body = String(encoded.dropFirst(2))
        switch encoded.first {
        case "t": self = .text(body)
        case "n": guard let n = Double(body) else { return nil }; self = .number(n)
        case "b": self = .bool(body == "1")
        case "c": self = .choice(body)
        case "f": self = .folder(body)
        default: return nil
        }
    }

    public var encoded: String {
        switch self {
        case .text(let s): "t:\(s)"
        case .number(let n): "n:\(n)"
        case .bool(let b): "b:\(b ? 1 : 0)"
        case .choice(let c): "c:\(c)"
        case .folder(let f): "f:\(f)"
        }
    }
}

/// A user's shell script or Automator workflow run on the shelf's files (G14).
public struct CustomScript: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case shell, automator }
    public enum Output: String, Codable, CaseIterable, Sendable {
        case ignore, copyToClipboard
        public var title: String { self == .ignore ? "Ignore Output" : "Copy to Clipboard" }
    }

    public var id: UUID
    public var name: String
    public var path: String
    public var output: Output
    public var closeShelfOnSuccess: Bool
    public var showInMainMenu: Bool

    public init(id: UUID = UUID(), name: String, path: String, output: Output = .ignore,
                closeShelfOnSuccess: Bool = false, showInMainMenu: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.output = output
        self.closeShelfOnSuccess = closeShelfOnSuccess
        self.showInMainMenu = showInMainMenu
    }

    public var kind: Kind { path.hasSuffix(".workflow") ? .automator : .shell }
}

/// What an Instant Action slot runs (H3–H5).
public enum InstantActionTarget: Codable, Hashable, Sendable {
    case builtIn(ActionID)
    case custom(UUID)
    case script(UUID)
}

public struct InstantActionSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var target: InstantActionTarget
    /// Custom SF Symbol and colour, only for file actions (system share/cloud icons are fixed).
    public var symbol: String?
    public var colorIndex: Int?

    public init(id: UUID = UUID(), target: InstantActionTarget, symbol: String? = nil, colorIndex: Int? = nil) {
        self.id = id
        self.target = target
        self.symbol = symbol
        self.colorIndex = colorIndex
    }

    public var allowsCustomIcon: Bool {
        if case .builtIn(let id) = target { return ![.share, .cloud].contains(id.category) }
        return true
    }
}

public struct InstantActionsConfig: Codable, Equatable, Sendable {
    public static let minimum = 4, maximum = 9
    public var enabled = true
    public var slots: [InstantActionSlot] = [.airDrop, .messages, .mail, .zip].map { InstantActionSlot(target: .builtIn($0)) }

    public init() {}

    public mutating func add(_ target: InstantActionTarget) -> Bool {
        guard slots.count < Self.maximum else { return false }
        slots.append(InstantActionSlot(target: target))
        return true
    }

    public mutating func remove(_ id: UUID) -> Bool {
        guard slots.count > Self.minimum else { return false }
        slots.removeAll { $0.id == id }
        return true
    }

    public mutating func move(from source: Int, to destination: Int) {
        guard slots.indices.contains(source) else { return }
        let slot = slots.remove(at: source)
        slots.insert(slot, at: min(max(0, destination), slots.count))
    }
}

private extension ActionID {
    static let zip = ActionID.createZIP
}
