import Testing
@testable import DragDetection

/// Synthetic pointer traces at 120 Hz.
private func trace(
    strokes: Int, amplitude: Double, strokeDuration: Double, axis: String = "x", start: Double = 0
) -> [ShakeDetector.Sample] {
    var samples: [ShakeDetector.Sample] = []
    let steps = max(2, Int(strokeDuration * 120))
    var position = 0.0
    var time = start
    for stroke in 0..<strokes {
        let direction = stroke.isMultiple(of: 2) ? 1.0 : -1.0
        for _ in 0..<steps {
            position += direction * amplitude / Double(steps)
            time += strokeDuration / Double(steps)
            samples.append(axis == "x"
                ? .init(x: position, y: 0, time: time)
                : .init(x: 0, y: position, time: time))
        }
    }
    return samples
}

private func fires(_ detector: inout ShakeDetector, _ samples: [ShakeDetector.Sample]) -> Int {
    samples.reduce(0) { $0 + (detector.feed($1) ? 1 : 0) }
}

@Test func quickHorizontalShakeFiresOnce() {
    var detector = ShakeDetector()
    #expect(fires(&detector, trace(strokes: 6, amplitude: 120, strokeDuration: 0.08)) == 1)
}

@Test func verticalShakeAlsoFires() {
    var detector = ShakeDetector()
    #expect(fires(&detector, trace(strokes: 6, amplitude: 120, strokeDuration: 0.08, axis: "y")) == 1)
}

@Test func slowBackAndForthDoesNotFire() {
    var detector = ShakeDetector()
    // Each stroke takes 0.5 s, so reversals never cluster inside the 0.8 s window.
    #expect(fires(&detector, trace(strokes: 6, amplitude: 120, strokeDuration: 0.5)) == 0)
}

@Test func smallJitterDoesNotFire() {
    var detector = ShakeDetector()
    #expect(fires(&detector, trace(strokes: 12, amplitude: 10, strokeDuration: 0.05)) == 0)
}

@Test func straightDragDoesNotFire() {
    var detector = ShakeDetector()
    #expect(fires(&detector, trace(strokes: 1, amplitude: 800, strokeDuration: 1.0)) == 0)
}

@Test(arguments: ShakeDetector.Sensitivity.allCases)
func higherSensitivityNeedsFewerReversals(_ sensitivity: ShakeDetector.Sensitivity) {
    var detector = ShakeDetector(sensitivity: sensitivity)
    // 3 strokes = 2 reversals: only "highest" fires.
    let fired = fires(&detector, trace(strokes: 3, amplitude: 60, strokeDuration: 0.08))
    #expect(fired == (sensitivity == .highest ? 1 : 0))
}

@Test func cooldownPreventsDoubleFire() {
    var detector = ShakeDetector()
    let long = trace(strokes: 14, amplitude: 120, strokeDuration: 0.06)
    #expect(fires(&detector, long) == 1)
}

@Test func firesAgainAfterCooldownAndReset() {
    var detector = ShakeDetector()
    #expect(fires(&detector, trace(strokes: 6, amplitude: 120, strokeDuration: 0.08)) == 1)
    detector.reset()
    #expect(fires(&detector, trace(strokes: 6, amplitude: 120, strokeDuration: 0.08, start: 5)) == 1)
}
