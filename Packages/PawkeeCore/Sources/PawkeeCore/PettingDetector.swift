import CoreGraphics
import Foundation

/// Detects back-and-forth mouse rubbing over the pet to recognize "petting" gestures.
public struct PettingDetector: Sendable {
    private var anchorPoint: CGPoint?
    private var lastTimestamp: TimeInterval?
    private var lastDirection: CGVector?
    private var directionReversals: Int = 0
    private var accumulatedDistance: CGFloat = 0

    public let requiredReversals: Int
    public let minimumSegmentDistance: CGFloat
    public let idleResetInterval: TimeInterval

    private static let stepThreshold: CGFloat = 4

    public init(
        requiredReversals: Int = 2,
        minimumSegmentDistance: CGFloat = 12,
        idleResetInterval: TimeInterval = 0.8
    ) {
        self.requiredReversals = max(1, requiredReversals)
        self.minimumSegmentDistance = max(1, minimumSegmentDistance)
        self.idleResetInterval = max(0.1, idleResetInterval)
    }

    /// Records a mouse hover sample in pet-local coordinates.
    /// Returns `true` when a petting gesture is recognized.
    public mutating func recordHover(at point: CGPoint, timestamp: TimeInterval) -> Bool {
        guard point.x.isFinite, point.y.isFinite, timestamp.isFinite else {
            return false
        }

        if let lastTime = lastTimestamp,
           timestamp < lastTime || (timestamp - lastTime) > idleResetInterval {
            reset()
        }

        lastTimestamp = timestamp

        guard let anchor = anchorPoint else {
            anchorPoint = point
            return false
        }

        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        let distance = hypot(dx, dy)
        guard distance.isFinite, distance >= Self.stepThreshold else {
            // Keep anchor intact so high-frequency (e.g. 120Hz) micro-steps still accumulate.
            return false
        }

        let currentDirection = CGVector(dx: dx / distance, dy: dy / distance)
        anchorPoint = point
        accumulatedDistance += distance

        guard let previousDirection = lastDirection else {
            lastDirection = currentDirection
            return false
        }

        let dot = currentDirection.dx * previousDirection.dx + currentDirection.dy * previousDirection.dy

        // A genuine back-and-forth reversal has an angle >= 120 degrees (dot <= -0.5)
        if dot <= -0.5 && accumulatedDistance >= minimumSegmentDistance {
            directionReversals += 1
            lastDirection = currentDirection
            accumulatedDistance = 0

            if directionReversals >= requiredReversals {
                reset()
                return true
            }
        } else if dot >= 0.5 {
            lastDirection = currentDirection
        }

        return false
    }

    public mutating func reset() {
        anchorPoint = nil
        lastTimestamp = nil
        lastDirection = nil
        directionReversals = 0
        accumulatedDistance = 0
    }
}
