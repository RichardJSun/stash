import Foundation

/// Loads and saves `StashSettings` as JSON in UserDefaults.
public final class SettingsStore: @unchecked Sendable {
    public static let key = "StashSettings.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: StashSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let decoded = try? JSONDecoder().decode(StashSettings.self, from: data) {
            cached = decoded
        } else {
            cached = StashSettings()
        }
    }

    public var settings: StashSettings {
        get { lock.withLock { cached } }
        set {
            lock.withLock { cached = newValue }
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.key) }
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    public func update(_ change: (inout StashSettings) -> Void) {
        var s = settings
        change(&s)
        settings = s
    }

    public static let didChange = Notification.Name("io.github.richardjsun.stash.settingsDidChange")
}
