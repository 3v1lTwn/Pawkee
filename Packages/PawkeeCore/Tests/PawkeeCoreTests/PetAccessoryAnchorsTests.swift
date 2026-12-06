import CoreGraphics
import Foundation
import Testing
@testable import PawkeeCore

@Suite("PetAccessoryAnchors Tests")
struct PetAccessoryAnchorsTests {
    /// Renders a synthetic RGBA CGImage using top-left coordinates (matching SwiftUI/PNG layout).
    private func makeSilhouette(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Flip so draw() uses intuitive top-left coordinates (y=0 top, y=height bottom)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(red: 0.9, green: 0.6, blue: 0.3, alpha: 1.0))
        draw(ctx)
        return ctx.makeImage()!
    }

    @Test("Side-profile cat with tall raised tail locks head/eyes/neck onto the right-side head, not the tail")
    func sideProfileCatWithRaisedTail() {
        // 160x110 side-profile cat facing RIGHT:
        // - Tall raised tail on the far left (x: 4..18, y: 2..65)
        // - Torso in middle (x: 18..105, y: 45..95)
        // - Head on right (x: 102..152, y: 14..58) with ears at y: 4..18
        let img = makeSilhouette(width: 160, height: 110) { ctx in
            // Tail on left
            ctx.fill(CGRect(x: 4, y: 2, width: 12, height: 64))
            // Torso + legs
            ctx.fill(CGRect(x: 18, y: 46, width: 88, height: 42))
            ctx.fill(CGRect(x: 24, y: 84, width: 14, height: 24))
            ctx.fill(CGRect(x: 84, y: 84, width: 14, height: 24))
            // Pointed ears on right
            ctx.fill(CGRect(x: 108, y: 4, width: 8, height: 14))
            ctx.fill(CGRect(x: 132, y: 4, width: 8, height: 14))
            // Solid head on right
            ctx.fillEllipse(in: CGRect(x: 102, y: 14, width: 50, height: 44))
        }

        let anchor = PetAccessoryAnchors.detect(in: img, isSideProfileFacingRight: true, pose: .walk1)

        // Head top must be on the RIGHT side (approx x = 127/160 = 0.79), NOT center (0.50) or tail!
        #expect(anchor.headTop.x > 0.68 && anchor.headTop.x < 0.88)
        // Skull top should sit near the skull (below ear tips y=4, around y=14/110 ≈ 0.13)
        #expect(anchor.headTop.y > 0.06 && anchor.headTop.y < 0.28)
        // Eyes should be on the front-right of the head below skull top
        #expect(anchor.eyeCenter.x >= anchor.headTop.x - 0.02)
        #expect(anchor.eyeCenter.y > anchor.headTop.y + 0.06)
        // Neck (bow tie) must be below the eyes and on the right-front throat area
        #expect(anchor.neck.y > anchor.eyeCenter.y + 0.10)
        #expect(anchor.neck.x > 0.60 && anchor.neck.x < 0.88)
        // Head width ratio should reflect the ~50/160 ≈ 0.31 head, not the entire body
        #expect(anchor.headWidthRatio >= 0.22 && anchor.headWidthRatio <= 0.45)
    }

    @Test("Realistic walking cat with high back/shoulders does not drag head anchor backward")
    func realisticWalkingCatShoulderMerge() {
        // 160x110 realistic walking cat where the back (y: 26..72) overlaps the lower half of the head (y: 12..52)
        let img = makeSilhouette(width: 160, height: 110) { ctx in
            // Tail on left
            ctx.fill(CGRect(x: 4, y: 12, width: 12, height: 48))
            // High back/torso overlapping head height
            ctx.fill(CGRect(x: 16, y: 26, width: 100, height: 46))
            // Legs
            ctx.fill(CGRect(x: 24, y: 70, width: 14, height: 38))
            ctx.fill(CGRect(x: 96, y: 70, width: 14, height: 38))
            // Pointed ears on far right (x: 112..148, y: 2..14)
            ctx.fill(CGRect(x: 114, y: 2, width: 8, height: 12))
            ctx.fill(CGRect(x: 136, y: 2, width: 8, height: 12))
            // Head on far right (x: 110..154, center = 132 => 0.825, width = 44 => 0.275)
            ctx.fillEllipse(in: CGRect(x: 110, y: 12, width: 44, height: 40))
        }

        let anchor = PetAccessoryAnchors.detect(in: img, isSideProfileFacingRight: true, pose: .walk1)
        // Must stay locked on the head (~0.82), NOT dragged backward toward 0.52 by the high back!
        #expect(anchor.headTop.x > 0.74 && anchor.headTop.x < 0.90)
        #expect(anchor.headWidthRatio <= 0.36)
        #expect(anchor.neck.x > 0.72 && anchor.neck.x < 0.90)
        #expect(anchor.neck.y > anchor.eyeCenter.y + 0.08)
    }

    @Test("Tall sitting idle pose with centered head does not chop off left side of head")
    func tallSittingIdleCenteredHead() {
        // 100x140 sitting cat (aspect 0.71 < 1.05) with centered head at x: 28..72
        let img = makeSilhouette(width: 100, height: 140) { ctx in
            ctx.fill(CGRect(x: 32, y: 2, width: 8, height: 14))
            ctx.fill(CGRect(x: 60, y: 2, width: 8, height: 14))
            ctx.fillEllipse(in: CGRect(x: 28, y: 14, width: 44, height: 42))
            ctx.fillEllipse(in: CGRect(x: 20, y: 52, width: 60, height: 86))
        }

        let anchor = PetAccessoryAnchors.detect(in: img, isSideProfileFacingRight: true, pose: .idle)
        #expect(abs(anchor.headTop.x - 0.50) < 0.08)
        #expect(abs(anchor.eyeCenter.x - 0.50) < 0.08)
        #expect(abs(anchor.neck.x - 0.50) < 0.08)
    }

    @Test("Eating pose (.petted) locates lowered head on the right below the arched back")
    func eatingPoseLoweredHead() {
        let img = makeSilhouette(width: 160, height: 100) { ctx in
            // Arched back higher in middle-left (y: 12..80)
            ctx.fillEllipse(in: CGRect(x: 20, y: 12, width: 76, height: 68))
            // Lowered head on far right (x: 104..152, y: 44..88)
            ctx.fillEllipse(in: CGRect(x: 104, y: 44, width: 48, height: 44))
        }

        let anchor = PetAccessoryAnchors.detect(in: img, isSideProfileFacingRight: true, pose: .petted)
        #expect(anchor.headTop.x > 0.68)
        // Must drop down to the lowered head (~0.44), not stay up at the arched back (~0.12)
        #expect(anchor.headTop.y > 0.36)
    }

    @Test("Front-facing portrait single-photo pet centers head, eyes, and neck around x = 0.50")
    func frontFacingPortrait() {
        let img = makeSilhouette(width: 120, height: 140) { ctx in
            // Centered head
            ctx.fillEllipse(in: CGRect(x: 34, y: 10, width: 52, height: 48))
            // Centered sitting body
            ctx.fillEllipse(in: CGRect(x: 24, y: 54, width: 72, height: 80))
        }

        let anchor = PetAccessoryAnchors.detect(in: img, isSideProfileFacingRight: false, pose: nil)
        #expect(abs(anchor.headTop.x - 0.50) < 0.08)
        #expect(abs(anchor.eyeCenter.x - 0.50) < 0.08)
        #expect(abs(anchor.neck.x - 0.50) < 0.08)
        #expect(anchor.headTop.y < anchor.eyeCenter.y)
        #expect(anchor.eyeCenter.y < anchor.neck.y)
    }

    @Test("Empty transparent or fully opaque images fall back cleanly without NaN")
    func degenerateImagesFallBackSafely() {
        let empty = makeSilhouette(width: 64, height: 64) { _ in }
        let a1 = PetAccessoryAnchors.detect(in: empty, isSideProfileFacingRight: true, pose: .idle)
        #expect(a1 == .defaultSideProfile)

        let fullSquare = makeSilhouette(width: 64, height: 64) { ctx in
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let a2 = PetAccessoryAnchors.detect(in: fullSquare, isSideProfileFacingRight: false, pose: nil)
        #expect(a2 == .defaultPortrait)
    }

    @Test("Built-in pet anchors are distinct and valid for Mochi, Biscuit, and Pip")
    func builtInAnchors() {
        let mochi = PetAccessoryAnchor.builtIn(for: PetProfile.builtInDefaultID)
        let biscuit = PetAccessoryAnchor.builtIn(for: PetProfile.builtInBiscuitID)
        let pip = PetAccessoryAnchor.builtIn(for: PetProfile.builtInPipID)

        for a in [mochi, biscuit, pip] {
            #expect(a.headTop.y < a.eyeCenter.y)
            #expect(a.eyeCenter.y < a.neck.y)
            #expect(a.headWidthRatio > 0.3 && a.headWidthRatio < 0.6)
        }
        #expect(pip.headTop.x < mochi.headTop.x)
    }

    @Test("AccessoryFitOffset clamps extreme values and PetCareState decodes legacy JSON without accessoryFitOffset")
    func fitOffsetPersistenceAndBackwardCompatibility() throws {
        var offset = AccessoryFitOffset(offsetX: 9.0, offsetY: -9.0, scale: 99.0)
        #expect(offset.offsetX == 0.35)
        #expect(offset.offsetY == -0.35)
        #expect(offset.scale == 1.60)
        #expect(!offset.isDefault)

        offset = .zero
        #expect(offset.isDefault)

        // Legacy JSON missing `accessoryFitOffset`
        let legacyJSON = """
        {
          "energy": 0.8,
          "happiness": 0.9,
          "fullness": 0.7,
          "bondXP": 250,
          "dailyStreak": 3,
          "lastInteractionDate": 0,
          "equippedAccessory": "crown"
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(PetCareState.self, from: legacyJSON)
        #expect(decoded.equippedAccessory == .crown)
        #expect(decoded.accessoryFitOffset == .zero)

        // Round-trip all 4 accessories + custom fit offset
        var updated = decoded
        updated.accessoryFitOffset = AccessoryFitOffset(offsetX: 0.12, offsetY: -0.08, scale: 1.15)
        for acc in [PetAccessory.bowTie, .partyHat, .sunglasses, .crown] {
            let equipped = updated.equipAccessory(acc)
            #expect(equipped)
            let encoded = try JSONEncoder().encode(updated)
            let roundTripped = try JSONDecoder().decode(PetCareState.self, from: encoded)
            #expect(roundTripped.equippedAccessory == acc)
            #expect(roundTripped.accessoryFitOffset == updated.accessoryFitOffset)
        }
    }

    @Test("Stretch pose locks onto lowered right head instead of raised left rump, and vertical climb/dragged poses anchor centered head")
    func newPoseAnchors() {
        // Stretch silhouette (top-left coordinates: y=0 top, y=96 bottom):
        // Raised rump on left (x: 10..60, y: 12..68), lowered head on far right (x: 88..118, y: 48..78)
        let stretchImg = makeSilhouette(width: 128, height: 96) { ctx in
            // Raised left rump near top
            ctx.fill(CGRect(x: 10, y: 12, width: 50, height: 56))
            // Mid torso sloping down toward front paws
            ctx.fill(CGRect(x: 55, y: 44, width: 35, height: 32))
            // Lowered head on far right near floor
            ctx.fill(CGRect(x: 88, y: 48, width: 30, height: 30))
        }
        let stretchAnchor = PetAccessoryAnchors.detect(in: stretchImg, isSideProfileFacingRight: true, pose: .stretch)
        #expect(stretchAnchor.headTop.x > 0.72, "Stretch head anchor should lock onto far-right lowered head, not left rump")
        #expect(stretchAnchor.headTop.y > 0.40, "Stretch headTop.y should reflect the lowered head position")

        // Vertical climb / dragged silhouette (top-left coordinates): tall upright body (64x112) with head centered at top
        let verticalImg = makeSilhouette(width: 64, height: 112) { ctx in
            // Centered head near top (y: 6..34)
            ctx.fill(CGRect(x: 18, y: 6, width: 28, height: 28))
            // Narrower vertical body below (y: 34..100)
            ctx.fill(CGRect(x: 20, y: 34, width: 24, height: 66))
        }
        for pose in [PetPose.climb, .dragged] {
            let anchor = PetAccessoryAnchors.detect(in: verticalImg, isSideProfileFacingRight: true, pose: pose)
            #expect(anchor.headTop.x >= 0.35 && anchor.headTop.x <= 0.65)
            #expect(anchor.headTop.y < 0.15)
            #expect(anchor.eyeCenter.y > anchor.headTop.y)
            #expect(anchor.neck.y > anchor.eyeCenter.y)
        }
    }
}
