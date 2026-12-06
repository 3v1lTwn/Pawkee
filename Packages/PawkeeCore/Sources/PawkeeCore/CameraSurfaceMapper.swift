import CoreGraphics
import Foundation

/// Kind of real-world surface detected from the live camera feed.
public enum DetectedSurfaceKind: String, Codable, Equatable, Sendable {
    /// Open palm / hand detected via Apple Vision (`VNDetectHumanHandPoseRequest`).
    case hand
    /// Horizontal physical surface (coffee table, desk, ledge, book) via ARKit or Vision.
    case plane
}

/// A real-world perch surface mapped into Playground bottom-left Y-up coordinates.
public struct DetectedCameraSurface: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: DetectedSurfaceKind
    public var rect: CGRect
    public var confidence: Double
    public var lastSeen: TimeInterval

    public init(
        id: String,
        kind: DetectedSurfaceKind,
        rect: CGRect,
        confidence: Double = 1.0,
        lastSeen: TimeInterval = 0
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.confidence = confidence
        self.lastSeen = lastSeen
    }
}

/// Pure, deterministic coordinate mapping & temporal stabilization (EMA + hysteresis)
/// for real-world camera surfaces so pets can walk on coffee tables and perch on open palms smoothly.
public struct CameraSurfaceStabilizer: Sendable {
    public let smoothingAlpha: CGFloat
    public let holdDuration: TimeInterval
    public let minSurfaceWidth: CGFloat
    public let maxSurfaces: Int

    private var tracked: [String: DetectedCameraSurface] = [:]

    public init(
        smoothingAlpha: CGFloat = 0.35,
        holdDuration: TimeInterval = 0.42,
        minSurfaceWidth: CGFloat = 64,
        maxSurfaces: Int = 5
    ) {
        self.smoothingAlpha = max(0.05, min(1.0, smoothingAlpha))
        self.holdDuration = max(0.05, holdDuration)
        self.minSurfaceWidth = max(32, minSurfaceWidth)
        self.maxSurfaces = max(1, maxSurfaces)
    }

    public mutating func reset() {
        tracked.removeAll()
    }

    /// Maps a Vision normalized point (`(0,0)` bottom-left, `(1,1)` top-right) into Playground
    /// bottom-left Y-up coordinates, accounting for optional front-camera horizontal mirroring.
    public static func mapVisionPoint(
        _ normalized: CGPoint,
        viewportSize: CGSize,
        isMirrored: Bool = false
    ) -> CGPoint {
        let nx = isMirrored ? (1.0 - normalized.x) : normalized.x
        let ny = normalized.y
        return CGPoint(
            x: max(0, min(viewportSize.width, nx * viewportSize.width)),
            y: max(0, min(viewportSize.height, ny * viewportSize.height))
        )
    }

    /// Builds a horizontal perch surface rect from a collection of Vision normalized palm/hand landmarks
    /// (bottom-left Y-up normalized coordinates).
    public static func handSurfaceRect(
        fromVisionPoints points: [CGPoint],
        viewportSize: CGSize,
        isMirrored: Bool = false,
        minimumWidth: CGFloat = 96,
        thickness: CGFloat = 18
    ) -> CGRect? {
        guard points.count >= 2, viewportSize.width > 60, viewportSize.height > 60 else { return nil }
        let mapped = points.map { mapVisionPoint($0, viewportSize: viewportSize, isMirrored: isMirrored) }
        guard let minX = mapped.map(\.x).min(),
              let maxX = mapped.map(\.x).max(),
              let maxY = mapped.map(\.y).max(),
              let minY = mapped.map(\.y).min() else {
            return nil
        }

        let rawWidth = maxX - minX
        let centerX = (minX + maxX) * 0.5
        let width = max(minimumWidth, min(viewportSize.width * 0.72, rawWidth * 1.28))
        let clampedX = max(8, min(viewportSize.width - width - 8, centerX - width * 0.5))
        // Place the perch top slightly above the palm center / upper knuckles so the pet sits ON the palm
        let topY = min(viewportSize.height - 24, max(24, minY + (maxY - minY) * 0.72))
        let bottomY = max(0, topY - thickness)
        return CGRect(x: clampedX, y: bottomY, width: width, height: max(8, topY - bottomY))
    }

    /// Maps a Vision normalized rectangle (`VNRectangleObservation.boundingBox`, bottom-left origin)
    /// into a horizontal tabletop/object perch strip in Playground Y-up coordinates.
    public static func rectangleTopSurfaceRect(
        fromVisionBoundingBox box: CGRect,
        viewportSize: CGSize,
        isMirrored: Bool = false,
        minimumWidth: CGFloat = 84,
        thickness: CGFloat = 18
    ) -> CGRect? {
        guard viewportSize.width > 60, viewportSize.height > 60 else { return nil }
        let rawMinX = isMirrored ? (1.0 - box.maxX) : box.minX
        let x = max(6, min(viewportSize.width - 12, rawMinX * viewportSize.width))
        let w = min(viewportSize.width - x - 6, box.width * viewportSize.width)
        guard w >= minimumWidth else { return nil }
        let topY = max(24, min(viewportSize.height - 24, box.maxY * viewportSize.height))
        let bottomY = max(0, topY - thickness)
        return CGRect(x: x, y: bottomY, width: w, height: max(8, topY - bottomY))
    }

    /// Ingests newly detected raw surfaces at `timestamp`, applies EMA smoothing, holds recently seen
    /// surfaces across brief tracking drops (hysteresis), and returns a clean, deduplicated list.
    @discardableResult
    public mutating func update(
        with observations: [DetectedCameraSurface],
        viewportSize: CGSize,
        at timestamp: TimeInterval
    ) -> [DetectedCameraSurface] {
        guard viewportSize.width > 60, viewportSize.height > 60 else {
            tracked.removeAll()
            return []
        }

        for obs in observations {
            let clamped = clampSurfaceRect(obs.rect, in: viewportSize)
            guard clamped.width >= minSurfaceWidth, clamped.maxY >= 18, clamped.maxY <= viewportSize.height - 16 else {
                continue
            }

            if var existing = tracked[obs.id] {
                let a = obs.kind == .hand ? min(0.55, smoothingAlpha * 1.35) : smoothingAlpha
                existing.rect = CGRect(
                    x: lerp(existing.rect.origin.x, clamped.origin.x, a),
                    y: lerp(existing.rect.origin.y, clamped.origin.y, a),
                    width: lerp(existing.rect.width, clamped.width, a),
                    height: lerp(existing.rect.height, clamped.height, a)
                )
                existing.confidence = max(0, min(1, obs.confidence))
                existing.lastSeen = timestamp
                tracked[obs.id] = existing
            } else {
                var fresh = obs
                fresh.rect = clamped
                fresh.lastSeen = timestamp
                tracked[obs.id] = fresh
            }
        }

        // Expire stale surfaces past hysteresis window
        tracked = tracked.filter { (_, surface) in
            (timestamp - surface.lastSeen) <= holdDuration
        }

        // Prioritize hands first, then wider / higher-confidence planes, and deduplicate overlapping strips
        let sorted = tracked.values.sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return lhs.kind == .hand
            }
            if abs(lhs.confidence - rhs.confidence) > 0.15 {
                return lhs.confidence > rhs.confidence
            }
            return lhs.rect.width > rhs.rect.width
        }

        var result: [DetectedCameraSurface] = []
        for candidate in sorted {
            let isDuplicate = result.contains { existing in
                abs(existing.rect.maxY - candidate.rect.maxY) < 26 &&
                horizontalOverlapRatio(existing.rect, candidate.rect) > 0.55
            }
            if !isDuplicate {
                result.append(candidate)
                if result.count >= maxSurfaces { break }
            }
        }
        return result
    }

    private func clampSurfaceRect(_ rect: CGRect, in viewport: CGSize) -> CGRect {
        let minX = max(4, min(viewport.width - 4, rect.minX))
        let maxX = max(minX, min(viewport.width - 4, rect.maxX))
        let minY = max(0, min(viewport.height - 12, rect.minY))
        let maxY = max(minY + 8, min(viewport.height - 12, rect.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func horizontalOverlapRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let overlap = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
        let minWidth = max(1, min(a.width, b.width))
        return overlap / minWidth
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }
}
