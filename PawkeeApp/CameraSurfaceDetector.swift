#if os(iOS)
@preconcurrency import ARKit
@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import PawkeeCore
import UIKit
@preconcurrency import Vision

private struct SendablePixelBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

/// 100% offline real-world surface detector for iOS Camera mode.
/// - Back camera (ARKit-capable devices): Detects horizontal physical surfaces (tables, desks, coffee tables)
///   using `ARWorldTrackingConfiguration` (`planeDetection = [.horizontal]`) AND open palms/hands using
///   Apple Vision (`VNDetectHumanHandPoseRequest`) throttled to ~10 Hz.
/// - Front camera / non-ARKit devices: Uses `AVCaptureVideoDataOutput` with Vision hand pose + horizontal
///   rectangle detection (`VNDetectRectanglesRequest`).
///
/// NOTE: Deliberately NOT `@MainActor` so Swift 6 never inserts main-queue assertions into ARKit/AVFoundation
/// background delegate callbacks. Results are delivered on `@MainActor`.
final class CameraSurfaceDetector: NSObject, ARSessionDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let stateLock = NSLock()
    private let visionQueue = DispatchQueue(label: "com.3v1ltwn.pawkee.camera.vision", qos: .userInitiated)

    private var stabilizer = CameraSurfaceStabilizer(
        smoothingAlpha: 0.36,
        holdDuration: 0.45,
        minSurfaceWidth: 68,
        maxSurfaces: 5
    )

    private var viewportSize: CGSize = .zero
    private var interfaceOrientation: UIInterfaceOrientation = .portrait
    private var cameraPosition: AVCaptureDevice.Position = .back
    private var isProcessingVision = false
    private var lastVisionTimestamp: TimeInterval = 0
    private var lastDeliveryTimestamp: TimeInterval = 0
    private var isStopped = false

    private var latestARPlanes: [DetectedCameraSurface] = []
    private var latestVisionSurfaces: [DetectedCameraSurface] = []

    private var onSurfacesUpdated: (@MainActor ([DetectedCameraSurface]) -> Void)?

    // Reused Vision requests (only accessed on `visionQueue`)
    private lazy var handPoseRequest: VNDetectHumanHandPoseRequest = {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 2
        return req
    }()

    private lazy var rectangleRequest: VNDetectRectanglesRequest = {
        let req = VNDetectRectanglesRequest()
        req.minimumAspectRatio = 0.25
        req.maximumAspectRatio = 1.0
        req.minimumSize = 0.16
        req.minimumConfidence = 0.55
        req.maximumObservations = 3
        return req
    }()

    init(onSurfacesUpdated: @escaping @MainActor ([DetectedCameraSurface]) -> Void) {
        self.onSurfacesUpdated = onSurfacesUpdated
        super.init()
    }

    func updateViewport(size: CGSize, orientation: UIInterfaceOrientation, position: AVCaptureDevice.Position) {
        stateLock.lock()
        let positionChanged = (cameraPosition != position)
        viewportSize = size
        interfaceOrientation = orientation
        cameraPosition = position
        if positionChanged {
            stabilizer.reset()
            latestARPlanes.removeAll()
            latestVisionSurfaces.removeAll()
        }
        stateLock.unlock()
    }

    func reset() {
        stateLock.lock()
        stabilizer.reset()
        latestARPlanes.removeAll()
        latestVisionSurfaces.removeAll()
        isProcessingVision = false
        lastVisionTimestamp = 0
        stateLock.unlock()
    }

    func stop() {
        stateLock.lock()
        isStopped = true
        stabilizer.reset()
        latestARPlanes.removeAll()
        latestVisionSurfaces.removeAll()
        onSurfacesUpdated = nil
        stateLock.unlock()
    }

    // MARK: - ARSessionDelegate (Back Camera + ARKit)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return
        }
        let vp = viewportSize
        let orientation = interfaceOrientation
        let position = cameraPosition
        let now = CACurrentMediaTime()
        let shouldRunVision = !isProcessingVision && (now - lastVisionTimestamp >= 0.095) && vp.width > 60 && vp.height > 60
        if shouldRunVision {
            isProcessingVision = true
            lastVisionTimestamp = now
        }
        stateLock.unlock()

        guard vp.width > 60, vp.height > 60 else { return }

        // 1. Project detected horizontal ARPlaneAnchors into Playground bottom-left Y-up coordinates
        let projectedPlanes = projectHorizontalPlanes(from: frame, viewportSize: vp, orientation: orientation)

        stateLock.lock()
        latestARPlanes = projectedPlanes
        let shouldDeliverNow = (now - lastDeliveryTimestamp >= 0.045)
        var stabilizedToDeliver: [DetectedCameraSurface]?
        var callback: (@MainActor ([DetectedCameraSurface]) -> Void)?
        if shouldDeliverNow {
            lastDeliveryTimestamp = now
            let combined = latestVisionSurfaces + latestARPlanes
            stabilizedToDeliver = stabilizer.update(with: combined, viewportSize: vp, at: now)
            callback = onSurfacesUpdated
        }
        stateLock.unlock()

        if let surfaces = stabilizedToDeliver, let callback {
            Task { @MainActor in
                callback(surfaces)
            }
        }

        // 2. Throttled ~10 Hz Vision hand pose detection on the live camera pixel buffer
        if shouldRunVision {
            let boxedBuffer = SendablePixelBuffer(buffer: frame.capturedImage)
            let imageOrientation = visionOrientation(for: orientation, position: position)
            visionQueue.async { [weak self] in
                self?.processVisionFrame(
                    pixelBuffer: boxedBuffer.buffer,
                    imageOrientation: imageOrientation,
                    viewportSize: vp,
                    includeRectangles: false
                )
            }
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate (Front Camera / Non-ARKit Fallback)

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return
        }
        let vp = viewportSize
        let orientation = interfaceOrientation
        let position = cameraPosition
        let now = CACurrentMediaTime()
        let shouldRunVision = !isProcessingVision && (now - lastVisionTimestamp >= 0.095) && vp.width > 60 && vp.height > 60
        if shouldRunVision {
            isProcessingVision = true
            lastVisionTimestamp = now
        }
        stateLock.unlock()

        guard shouldRunVision else { return }

        let boxedBuffer = SendablePixelBuffer(buffer: pixelBuffer)
        let imageOrientation = visionOrientation(for: orientation, position: position)
        visionQueue.async { [weak self] in
            self?.processVisionFrame(
                pixelBuffer: boxedBuffer.buffer,
                imageOrientation: imageOrientation,
                viewportSize: vp,
                includeRectangles: true
            )
        }
    }

    // MARK: - Vision Processing (runs on `visionQueue`)

    private func processVisionFrame(
        pixelBuffer: CVPixelBuffer,
        imageOrientation: CGImagePropertyOrientation,
        viewportSize: CGSize,
        includeRectangles: Bool
    ) {
        defer {
            stateLock.lock()
            isProcessingVision = false
            stateLock.unlock()
        }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: imageOrientation,
            options: [:]
        )

        var requests: [VNRequest] = [handPoseRequest]
        if includeRectangles {
            requests.append(rectangleRequest)
        }

        do {
            try handler.perform(requests)
        } catch {
            return
        }

        let now = CACurrentMediaTime()
        var detected: [DetectedCameraSurface] = []

        // Extract open palm / hand surfaces
        if let handObservations = handPoseRequest.results {
            let palmJoints: [VNHumanHandPoseObservation.JointName] = [
                .wrist,
                .thumbCMC,
                .indexMCP,
                .middleMCP,
                .ringMCP,
                .littleMCP,
                .indexPIP,
                .middlePIP,
                .ringPIP
            ]

            for (idx, obs) in handObservations.enumerated() {
                var points: [CGPoint] = []
                var totalConfidence: Float = 0
                for joint in palmJoints {
                    if let pt = try? obs.recognizedPoint(joint), pt.confidence >= 0.35 {
                        points.append(pt.location)
                        totalConfidence += pt.confidence
                    }
                }
                guard points.count >= 3 else { continue }
                if let rect = CameraSurfaceStabilizer.handSurfaceRect(
                    fromVisionPoints: points,
                    viewportSize: viewportSize,
                    isMirrored: false
                ) {
                    let avgConf = Double(totalConfidence) / Double(points.count)
                    detected.append(
                        DetectedCameraSurface(
                            id: "hand-\(idx)",
                            kind: .hand,
                            rect: rect,
                            confidence: avgConf,
                            lastSeen: now
                        )
                    )
                }
            }
        }

        // Optional horizontal object/tabletop rectangle fallback (front camera or non-ARKit devices)
        if includeRectangles, let rectObservations = rectangleRequest.results {
            for (idx, obs) in rectObservations.enumerated() {
                // Only treat reasonably wide horizontal rectangles as tabletops/ledges
                guard obs.boundingBox.width >= 0.18 else { continue }
                if let rect = CameraSurfaceStabilizer.rectangleTopSurfaceRect(
                    fromVisionBoundingBox: obs.boundingBox,
                    viewportSize: viewportSize,
                    isMirrored: false
                ) {
                    detected.append(
                        DetectedCameraSurface(
                            id: "rect-\(idx)",
                            kind: .plane,
                            rect: rect,
                            confidence: Double(obs.confidence),
                            lastSeen: now
                        )
                    )
                }
            }
        }

        stateLock.lock()
        guard !isStopped else {
            stateLock.unlock()
            return
        }
        latestVisionSurfaces = detected
        let combined = latestVisionSurfaces + latestARPlanes
        let stabilized = stabilizer.update(with: combined, viewportSize: viewportSize, at: now)
        lastDeliveryTimestamp = now
        let callback = onSurfacesUpdated
        stateLock.unlock()

        if let callback {
            Task { @MainActor in
                callback(stabilized)
            }
        }
    }

    // MARK: - ARKit Horizontal Plane Projection

    private func projectHorizontalPlanes(
        from frame: ARFrame,
        viewportSize: CGSize,
        orientation: UIInterfaceOrientation
    ) -> [DetectedCameraSurface] {
        let now = CACurrentMediaTime()
        let invCam = simd_inverse(frame.camera.transform)
        var surfaces: [DetectedCameraSurface] = []

        for anchor in frame.anchors {
            guard let plane = anchor as? ARPlaneAnchor, plane.alignment == .horizontal else { continue }

            let hw = plane.planeExtent.width * 0.5
            let hh = plane.planeExtent.height * 0.5
            guard hw >= 0.05, hh >= 0.05 else { continue }

            let yaw = plane.planeExtent.rotationOnYAxis
            let cosY = cos(yaw)
            let sinY = sin(yaw)

            let localOffsets: [(Float, Float)] = [
                (-hw, -hh),
                (hw, -hh),
                (hw, hh),
                (-hw, hh),
                (0, 0)
            ]

            var projectedPoints: [CGPoint] = []
            for (ox, oz) in localOffsets {
                let rx = ox * cosY - oz * sinY
                let rz = ox * sinY + oz * cosY
                let localPos = SIMD4<Float>(plane.center.x + rx, plane.center.y, plane.center.z + rz, 1.0)
                let worldPos4 = plane.transform * localPos
                let camPos = invCam * worldPos4
                // Must be in front of camera (negative Z in ARKit camera space)
                guard camPos.z < -0.10 else { continue }

                let worldPos = SIMD3<Float>(worldPos4.x, worldPos4.y, worldPos4.z)
                let uiPt = frame.camera.projectPoint(worldPos, orientation: orientation, viewportSize: viewportSize)
                guard uiPt.x.isFinite, uiPt.y.isFinite else { continue }
                // Convert UIKit top-left Y-down -> Playground bottom-left Y-up
                let playPt = CGPoint(x: uiPt.x, y: viewportSize.height - uiPt.y)
                projectedPoints.append(playPt)
            }

            guard projectedPoints.count >= 2 else { continue }
            guard let rawMinX = projectedPoints.map(\.x).min(),
                  let rawMaxX = projectedPoints.map(\.x).max(),
                  let rawMinY = projectedPoints.map(\.y).min(),
                  let rawMaxY = projectedPoints.map(\.y).max() else {
                continue
            }

            let clampedMinX = max(8, min(viewportSize.width - 8, rawMinX))
            let clampedMaxX = max(clampedMinX, min(viewportSize.width - 8, rawMaxX))
            let width = clampedMaxX - clampedMinX
            guard width >= 68 else { continue }

            // Place the perch strip near the visual top-center of the projected tabletop
            let topY = max(24, min(viewportSize.height - 24, rawMinY + (rawMaxY - rawMinY) * 0.55))
            let thickness: CGFloat = 18
            let rect = CGRect(x: clampedMinX, y: max(0, topY - thickness), width: width, height: thickness)

            surfaces.append(
                DetectedCameraSurface(
                    id: "plane-\(plane.identifier.uuidString)",
                    kind: .plane,
                    rect: rect,
                    confidence: 0.92,
                    lastSeen: now
                )
            )
        }

        return surfaces
    }

    // MARK: - Orientation Helper

    private func visionOrientation(
        for orientation: UIInterfaceOrientation,
        position: AVCaptureDevice.Position
    ) -> CGImagePropertyOrientation {
        if position == .front {
            switch orientation {
            case .portrait: return .leftMirrored
            case .portraitUpsideDown: return .rightMirrored
            case .landscapeRight: return .downMirrored
            case .landscapeLeft: return .upMirrored
            default: return .leftMirrored
            }
        } else {
            switch orientation {
            case .portrait: return .right
            case .portraitUpsideDown: return .left
            case .landscapeRight: return .up
            case .landscapeLeft: return .down
            default: return .right
            }
        }
    }
}
#endif
