import CoreGraphics
import Testing
@testable import PawkeeCore

@Suite("PettingDetector Tests")
struct PettingDetectorTests {
    @Test("Detects back-and-forth rubbing gesture")
    func detectsRubbing() {
        var detector = PettingDetector(requiredReversals: 2, minimumSegmentDistance: 12)
        let points: [CGPoint] = [
            CGPoint(x: 20, y: 50),
            CGPoint(x: 40, y: 50), // right (+20)
            CGPoint(x: 20, y: 50), // reversal 1 (-20)
            CGPoint(x: 42, y: 50)  // reversal 2 (+22) -> triggers!
        ]

        var triggered = false
        for (index, pt) in points.enumerated() {
            if detector.recordHover(at: pt, timestamp: Double(index) * 0.1) {
                triggered = true
            }
        }
        #expect(triggered)
    }

    @Test("Ignores unidirectional cursor pass-through")
    func ignoresStraightLinePass() {
        var detector = PettingDetector(requiredReversals: 2, minimumSegmentDistance: 10)
        for step in 0..<10 {
            let triggered = detector.recordHover(
                at: CGPoint(x: CGFloat(step * 15), y: 50),
                timestamp: Double(step) * 0.05
            )
            #expect(!triggered)
        }
    }

    @Test("Resets progress after idle timeout")
    func resetsAfterTimeout() {
        var detector = PettingDetector(
            requiredReversals: 2,
            minimumSegmentDistance: 10,
            idleResetInterval: 0.5
        )
        let t0 = detector.recordHover(at: CGPoint(x: 10, y: 50), timestamp: 0.0)
        let t1 = detector.recordHover(at: CGPoint(x: 35, y: 50), timestamp: 0.1)
        let t2 = detector.recordHover(at: CGPoint(x: 10, y: 50), timestamp: 0.2) // reversal 1
        #expect(!t0)
        #expect(!t1)
        #expect(!t2)

        // Pause longer than idleResetInterval
        let t3 = detector.recordHover(at: CGPoint(x: 35, y: 50), timestamp: 2.0)
        let t4 = detector.recordHover(at: CGPoint(x: 10, y: 50), timestamp: 2.1)
        #expect(!t3)
        #expect(!t4)
    }

    @Test("Ignores tiny jitter below minimum distance")
    func ignoresTinyJitter() {
        var detector = PettingDetector(requiredReversals: 2, minimumSegmentDistance: 20)
        let jitter: [CGPoint] = [
            CGPoint(x: 50, y: 50),
            CGPoint(x: 53, y: 50),
            CGPoint(x: 50, y: 50),
            CGPoint(x: 53, y: 50),
            CGPoint(x: 50, y: 50)
        ]
        for (i, pt) in jitter.enumerated() {
            let triggered = detector.recordHover(at: pt, timestamp: Double(i) * 0.05)
            #expect(!triggered)
        }
    }

    @Test("Detects smooth high-frequency (120Hz) rubbing with small per-event deltas")
    func detectsHighFrequencySmoothRubbing() {
        var detector = PettingDetector(requiredReversals: 2, minimumSegmentDistance: 12)
        var triggered = false
        var t = 0.0
        var x: CGFloat = 20

        // Move right in 1.5pt increments (24pt total)
        for _ in 0..<16 {
            x += 1.5
            t += 0.008
            if detector.recordHover(at: CGPoint(x: x, y: 50), timestamp: t) { triggered = true }
        }
        // Reverse left in 1.5pt increments (24pt total)
        for _ in 0..<16 {
            x -= 1.5
            t += 0.008
            if detector.recordHover(at: CGPoint(x: x, y: 50), timestamp: t) { triggered = true }
        }
        // Reverse right in 1.5pt increments (24pt total)
        for _ in 0..<16 {
            x += 1.5
            t += 0.008
            if detector.recordHover(at: CGPoint(x: x, y: 50), timestamp: t) { triggered = true }
        }

        #expect(triggered)
    }

    @Test("Does not false-trigger on a gentle diagonal curve")
    func ignoresGentleDiagonalCurve() {
        var detector = PettingDetector(requiredReversals: 2, minimumSegmentDistance: 10)
        let curve: [CGPoint] = [
            CGPoint(x: 0, y: 50),
            CGPoint(x: 15, y: 50),
            CGPoint(x: 28, y: 44),
            CGPoint(x: 38, y: 34),
            CGPoint(x: 44, y: 20),
            CGPoint(x: 46, y: 5)
        ]
        for (i, pt) in curve.enumerated() {
            let triggered = detector.recordHover(at: pt, timestamp: Double(i) * 0.05)
            #expect(!triggered)
        }
    }
}
