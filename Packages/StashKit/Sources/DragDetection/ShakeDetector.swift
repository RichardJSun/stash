import Foundation

/// Detects a "shake" of the pointer during a drag (checklist A1): several quick direction reversals
/// along one axis, each stroke longer than a minimum distance, all inside a short time window.
///
/// Pure value type: feed it pointer samples (from a global `leftMouseDragged` monitor in the app,
/// or from recorded traces in tests). It never touches AppKit or the pasteboard.
public struct ShakeDetector: Sendable {
    public enum Sensitivity: String, CaseIterable, Sendable {
        case `default`, high, highest

        var requiredReversals: Int {
            switch self { case .default: 4; case .high: 3; case .highest: 2 }
        }
        var minimumStroke: Double {
            switch self { case .default: 40; case .high: 30; case .highest: 22 }
        }
    }

    public struct Sample: Sendable {
        public var x: Double
        public var y: Double
        public var time: TimeInterval
        public init(x: Double, y: Double, time: TimeInterval) {
            self.x = x; self.y = y; self.time = time
        }
    }

    /// Axis tracker: accumulates distance travelled in the current direction.
    struct AxisState: Sendable {
        var direction: Int = 0          // -1, 0, +1
        var strokeLength: Double = 0
        var reversals: [TimeInterval] = []

        mutating func feed(delta: Double, time: TimeInterval, minimumStroke: Double, window: TimeInterval) {
            guard abs(delta) > 0.5 else { return }  // ignore jitter
            let newDirection = delta > 0 ? 1 : -1
            if direction == 0 || newDirection == direction {
                direction = newDirection
                strokeLength += abs(delta)
            } else {
                if strokeLength >= minimumStroke { reversals.append(time) }
                direction = newDirection
                strokeLength = abs(delta)
            }
            reversals.removeAll { time - $0 > window }
        }
    }

    public var sensitivity: Sensitivity
    /// All reversals must fall inside this window.
    public var window: TimeInterval = 0.8
    /// After a shake fires, ignore further shakes for this long (one shelf per shake).
    public var cooldown: TimeInterval = 1.0

    var horizontal = AxisState()
    var vertical = AxisState()
    var last: Sample?
    var lastFire: TimeInterval = -.infinity

    public init(sensitivity: Sensitivity = .default) {
        self.sensitivity = sensitivity
    }

    /// Forget the current gesture (call on mouse-up / drag end).
    public mutating func reset() {
        horizontal = AxisState()
        vertical = AxisState()
        last = nil
    }

    /// Feed one pointer sample. Returns `true` exactly once per detected shake.
    public mutating func feed(_ sample: Sample) -> Bool {
        defer { last = sample }
        guard let last else { return false }
        if sample.time - last.time > window { reset(); return false }

        let minimum = sensitivity.minimumStroke
        horizontal.feed(delta: sample.x - last.x, time: sample.time, minimumStroke: minimum, window: window)
        vertical.feed(delta: sample.y - last.y, time: sample.time, minimumStroke: minimum, window: window)

        let required = sensitivity.requiredReversals
        guard horizontal.reversals.count >= required || vertical.reversals.count >= required,
              sample.time - lastFire >= cooldown else { return false }
        lastFire = sample.time
        horizontal = AxisState()
        vertical = AxisState()
        return true
    }
}
