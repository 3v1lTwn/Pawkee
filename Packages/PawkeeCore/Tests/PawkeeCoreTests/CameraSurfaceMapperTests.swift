import CoreGraphics
import Foundation
import Testing
@testable import PawkeeCore

@Suite("CameraSurfaceMapper Tests")
struct CameraSurfaceMapperTests {
    private let viewport = CGSize(width: 400, height: 700)

    @Test("Maps palm landmarks to horizontal perch surface with and without front-camera mirroring")
    func handSurfaceMappingAndMirroring() {
        let palmPoints: [CGPoint] = [
            CGPoint(x: 0.20, y: 0.35),
            CGPoint(x: 0.32, y: 0.45),
            CGPoint(x: 0.40, y: 0.42)
        ]

        let backRect = CameraSurfaceStabilizer.handSurfaceRect(
            fromVisionPoints: palmPoints,
            viewportSize: viewport,
            isMirrored: false
        )
        let frontRect = CameraSurfaceStabilizer.handSurfaceRect(
            fromVisionPoints: palmPoints,
            viewportSize: viewport,
            isMirrored: true
        )

        #expect(backRect != nil)
        #expect(frontRect != nil)
        if let backRect, let frontRect {
            // Back camera palm center is around 0.30 * 400 = 120; front mirrored is around 0.70 * 400 = 280
            #expect(abs(backRect.midX - 120) < 10)
            #expect(abs(frontRect.midX - 280) < 10)
            #expect(backRect.width >= 96)
            #expect(abs(backRect.maxY - frontRect.maxY) < 1.0)
        }
    }

    @Test("EMA smoothing dampens hand jitter and hysteresis holds surface briefly across missed frames")
    func smoothingAndHysteresis() {
        var stabilizer = CameraSurfaceStabilizer(smoothingAlpha: 0.35, holdDuration: 0.40)

        let s1 = DetectedCameraSurface(
            id: "hand-0",
            kind: .hand,
            rect: CGRect(x: 100, y: 200, width: 130, height: 18),
            confidence: 0.95
        )
        let first = stabilizer.update(with: [s1], viewportSize: viewport, at: 1.0)
        #expect(first.count == 1)
        #expect(abs(first[0].rect.minX - 100) < 0.01)

        // Sudden 100pt jump should be smoothly damped, not teleported
        let s2 = DetectedCameraSurface(
            id: "hand-0",
            kind: .hand,
            rect: CGRect(x: 200, y: 240, width: 130, height: 18),
            confidence: 0.95
        )
        let smoothed = stabilizer.update(with: [s2], viewportSize: viewport, at: 1.1)
        #expect(smoothed.count == 1)
        #expect(smoothed[0].rect.minX > 110 && smoothed[0].rect.minX < 185)

        // Brief tracking drop (0.25s < 0.40s) should keep the surface alive
        let held = stabilizer.update(with: [], viewportSize: viewport, at: 1.35)
        #expect(held.count == 1)

        // After holdDuration expires (0.50s > 0.40s), surface should disappear cleanly
        let expired = stabilizer.update(with: [], viewportSize: viewport, at: 1.65)
        #expect(expired.isEmpty)
    }

    @Test("Filters undersized surfaces and prioritizes hands over overlapping planes")
    func filteringAndPriority() {
        var stabilizer = CameraSurfaceStabilizer(minSurfaceWidth: 64)

        let tiny = DetectedCameraSurface(
            id: "tiny",
            kind: .plane,
            rect: CGRect(x: 50, y: 250, width: 30, height: 18),
            confidence: 1.0
        )
        let table = DetectedCameraSurface(
            id: "plane-1",
            kind: .plane,
            rect: CGRect(x: 80, y: 300, width: 220, height: 18),
            confidence: 0.9
        )
        let handOverTable = DetectedCameraSurface(
            id: "hand-0",
            kind: .hand,
            rect: CGRect(x: 110, y: 304, width: 140, height: 18),
            confidence: 0.9
        )

        let result = stabilizer.update(with: [tiny, table, handOverTable], viewportSize: viewport, at: 2.0)
        #expect(result.count == 1)
        #expect(result[0].kind == .hand)
    }
}
