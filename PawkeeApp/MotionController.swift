#if os(iOS)
import CoreGraphics
import CoreMotion
import Foundation
import UIKit

/// 100% offline CoreMotion controller providing orientation-aware Tilt Gravity & Shake-to-Play physics on iOS.
@MainActor
final class MotionController {
    /// Smoothed horizontal tilt in `-1.0 ... 1.0` (negative = tilted left, positive = tilted right).
    private(set) var tiltX: CGFloat = 0

    /// Called on the main actor when a firm shake gesture is detected.
    var onShake: (@MainActor () -> Void)?

    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.3v1ltwn.pawkee.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    private var isRunning = false
    private var lastShakeTime: TimeInterval = 0

    private static let deadzone: Double = 0.08
    private static let shakeThresholdG: Double = 1.85
    private static let shakeCooldownSeconds: TimeInterval = 2.0

    func start() {
        guard !isRunning else { return }
        guard manager.isDeviceMotionAvailable else { return }
        isRunning = true
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let motion else { return }
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            let ua = motion.userAcceleration
            let accelMag = sqrt(ua.x * ua.x + ua.y * ua.y + ua.z * ua.z)
            let timestamp = motion.timestamp

            Task { @MainActor [weak self] in
                self?.processSample(gravityX: gx, gravityY: gy, userAccelMagnitude: accelMag, timestamp: timestamp)
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        tiltX = 0
    }

    private func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active.interfaceOrientation
        }
        return scenes.first?.interfaceOrientation ?? .portrait
    }

    private func processSample(gravityX: Double, gravityY: Double, userAccelMagnitude: Double, timestamp: TimeInterval) {
        guard isRunning else { return }

        // Map device gravity into screen-horizontal gravity for both portrait and landscape orientations
        let screenGravityX: Double
        switch currentInterfaceOrientation() {
        case .landscapeLeft:
            screenGravityX = gravityY
        case .landscapeRight:
            screenGravityX = -gravityY
        case .portraitUpsideDown:
            screenGravityX = -gravityX
        default:
            screenGravityX = gravityX
        }

        // Smooth deadzoned tilt X
        let rawTilt: Double
        if abs(screenGravityX) < Self.deadzone {
            rawTilt = 0
        } else {
            let sign = screenGravityX >= 0 ? 1.0 : -1.0
            let scaled = (abs(screenGravityX) - Self.deadzone) / (1.0 - Self.deadzone)
            rawTilt = sign * min(1.0, max(0.0, scaled))
        }
        tiltX = tiltX * 0.72 + CGFloat(rawTilt) * 0.28

        // Firm shake detection with cooldown
        if userAccelMagnitude >= Self.shakeThresholdG,
           (timestamp - lastShakeTime) >= Self.shakeCooldownSeconds {
            lastShakeTime = timestamp
            onShake?()
        }
    }
}
#endif
