import CoreGraphics
import Foundation
import ImageIO
import PawkeeCore
import Testing
import UniformTypeIdentifiers

@Suite("PetCharacterSystem Tests")
struct PetCharacterSystemTests {
    @Test("PetStorage saves, loads, and cleans up multi-pose packs")
    func storagePosePackRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetPoseTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = PetStorage(baseDirectory: tempDir)
        let basePNG = try makeSolidPNG(width: 64, height: 64)

        let created = try storage.addPet(
            name: "Luna",
            pngData: basePNG,
            backgroundRemoved: true
        )
        #expect(created.hasPosePack == false)

        let walkData = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let sleepData = Data([0x89, 0x50, 0x4E, 0x47, 0x02])
        let updated = try storage.savePosePack(
            for: created.id,
            poses: [.walk1: walkData, .sleeping: sleepData]
        )
        #expect(updated.hasPosePack == true)
        #expect(storage.loadPoseImageData(for: updated, pose: .walk1) == walkData)
        #expect(storage.loadPoseImageData(for: updated, pose: .sleeping) == sleepData)
        #expect(storage.loadPoseImageData(for: updated, pose: .happy) == nil)

        let walkFile = updated.fileName(for: .walk1)!
        let walkURL = storage.imagesDirectory.appendingPathComponent(walkFile)
        #expect(FileManager.default.fileExists(atPath: walkURL.path))

        try storage.deletePet(id: created.id)
        #expect(!FileManager.default.fileExists(atPath: walkURL.path))
    }

    @Test("SpriteSheetPromptBuilder builds clear prompts for all styles and layouts")
    func spriteSheetPrompts() {
        let pDefault = SpriteSheetPromptBuilder.prompt()
        #expect(pDefault.contains("4 columns × 3 rows"))
        #expect(pDefault.contains("Walk Passing A"))
        #expect(pDefault.localizedCaseInsensitiveContains("ultra-realistic"))

        let p4x3 = SpriteSheetPromptBuilder.prompt(style: .photorealistic, layout: .grid4x3)
        #expect(p4x3.contains("4 columns × 3 rows"))
        #expect(p4x3.contains("Run Extended"))
        #expect(p4x3.contains("Jump / Mid-Air"))

        let p1 = SpriteSheetPromptBuilder.prompt(style: .photorealistic, layout: .grid3x2)
        #expect(p1.contains("3 columns"))
        #expect(p1.localizedCaseInsensitiveContains("ultra-realistic"))
        #expect(p1.localizedCaseInsensitiveContains("NO grid lines"))

        let p2 = SpriteSheetPromptBuilder.prompt(style: .studio3D, layout: .grid2x2)
        #expect(p2.contains("2 columns"))
        #expect(p2.localizedCaseInsensitiveContains("Pixar"))

        let p3 = SpriteSheetPromptBuilder.prompt(style: .pixelArt, layout: .grid3x2)
        #expect(p3.localizedCaseInsensitiveContains("pixel art"))
    }

    @Test("SpriteSheetSlicer slices 4x2, 4x3, 3x2, and 2x2 grids into individual pose PNGs")
    func spriteSheetSlicing() throws {
        let slicer = SpriteSheetSlicer(maxDimension: 128)

        let sheet4x2 = try makeSolidPNG(width: 400, height: 200)
        let sliced4x2 = try slicer.slice(imageData: sheet4x2, layout: .grid4x2, removeBackground: false)
        #expect(sliced4x2.poses.count == 8)
        for pose in SpriteSheetLayout.grid4x2.posesInOrder {
            #expect(sliced4x2.poses[pose] != nil)
        }

        let sheet4x3 = try makeSolidPNG(width: 400, height: 300)
        let sliced4x3 = try slicer.slice(imageData: sheet4x3, layout: .grid4x3, removeBackground: false)
        #expect(sliced4x3.poses.count == 12)
        for pose in SpriteSheetLayout.grid4x3.posesInOrder {
            #expect(sliced4x3.poses[pose] != nil)
        }

        let sheet3x2 = try makeSolidPNG(width: 300, height: 200)
        let sliced3x2 = try slicer.slice(imageData: sheet3x2, layout: .grid3x2, removeBackground: false)
        #expect(sliced3x2.poses.count == 6)
        #expect(sliced3x2.poses[.idle] != nil)
        #expect(sliced3x2.poses[.walk1] != nil)
        #expect(sliced3x2.poses[.walk2] != nil)
        #expect(sliced3x2.poses[.happy] != nil)
        #expect(sliced3x2.poses[.petted] != nil)
        #expect(sliced3x2.poses[.sleeping] != nil)

        let sheet2x2 = try makeSolidPNG(width: 200, height: 200)
        let sliced2x2 = try slicer.slice(imageData: sheet2x2, layout: .grid2x2, removeBackground: false)
        #expect(sliced2x2.poses.count == 4)
        #expect(sliced2x2.poses[.idle] != nil)
        #expect(sliced2x2.poses[.sleeping] != nil)
    }

    @Test("SpriteSheetSlicer preserves relative body height across wide and narrow poses via shared scaling")
    func sharedScalePreservesRelativePoseProportions() throws {
        // 4x2 grid: 1600x800 (each cell 400x400).
        // Cell (0,0) walk1: wide 300x180 opaque rect.
        // Cell (1,0) walk2: narrower 180x180 opaque rect (same height!).
        // All remaining cells: 200x180 opaque rects.
        let width = 1600
        let height = 800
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
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(srgbRed: 0.7, green: 0.4, blue: 0.2, alpha: 1.0))

        // Note: CGContext has bottom-left origin, so Row 0 (top) is y = 400..800, Row 1 (bottom) is y = 0..400.
        // Row 0, Col 0 (walk1): 300x180
        ctx.fill(CGRect(x: 50, y: 450, width: 300, height: 180))
        // Row 0, Col 1 (walk2): 180x180
        ctx.fill(CGRect(x: 400 + 110, y: 450, width: 180, height: 180))
        // Row 0, Col 2..3 and Row 1, Col 0..3: 200x180
        ctx.fill(CGRect(x: 800 + 100, y: 450, width: 200, height: 180))
        ctx.fill(CGRect(x: 1200 + 100, y: 450, width: 200, height: 180))
        for col in 0..<4 {
            ctx.fill(CGRect(x: col * 400 + 100, y: 50, width: 200, height: 180))
        }

        let cgImage = ctx.makeImage()!
        let mutableData = NSMutableData()
        let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)

        let slicer = SpriteSheetSlicer(maxDimension: 150)
        let sliced = try slicer.slice(imageData: mutableData as Data, layout: .grid4x2, removeBackground: false)

        let walk1Data = try #require(sliced.poses[.walk1])
        let walk2Data = try #require(sliced.poses[.walk2])
        let walk1Size = try imagePixelSize(of: walk1Data)
        let walk2Size = try imagePixelSize(of: walk2Data)

        // Shared scale is 150 / 300 = 0.5 -> walk1 is 150x90, walk2 is 90x90 (identical 90px height!)
        #expect(walk1Size.width == 150)
        #expect(walk1Size.height == 90)
        #expect(walk2Size.width == 90)
        #expect(walk2Size.height == 90)
    }

    @Test("SpriteSheetSlicer rejects undersized sheets for 4x3 layout")
    func rejectsTinyGrid() throws {
        let slicer = SpriteSheetSlicer(maxDimension: 128)
        let tinySheet = try makeSolidPNG(width: 40, height: 30)
        #expect(throws: SpriteSheetError.slicingFailed) {
            try slicer.slice(imageData: tinySheet, layout: .grid4x3, removeBackground: false)
        }
    }

    @Test("SpriteSheetLayout invariants, 4x4 Ultra & 4x5 Director's Cut prompts and slicing")
    func boostedHighDensityGrids() throws {
        // Every layout must have exact columns * rows unique poses and non-empty summary
        for layout in SpriteSheetLayout.allCases {
            #expect(layout.posesInOrder.count == layout.columns * layout.rows)
            #expect(Set(layout.posesInOrder).count == layout.posesInOrder.count)
            #expect(!layout.poseSummary.isEmpty)
        }

        // 4x4 Ultra prompt
        let p4x4 = SpriteSheetPromptBuilder.prompt(style: .photorealistic, layout: .grid4x4)
        #expect(p4x4.contains("4 columns × 4 rows"))
        #expect(p4x4.contains("1:1 square"))
        #expect(p4x4.contains("Run Push-Off"))
        #expect(p4x4.contains("Pounce / Swat"))
        #expect(p4x4.contains("Climb"))
        #expect(p4x4.localizedCaseInsensitiveContains("Accessory-ready"))

        // 4x5 Director's Cut prompt
        let p4x5 = SpriteSheetPromptBuilder.prompt(style: .studio3D, layout: .grid4x5)
        #expect(p4x5.contains("4 columns × 5 rows"))
        #expect(p4x5.contains("4:5 portrait"))
        #expect(p4x5.contains("Held / Dangling"))
        #expect(p4x5.contains("Grooming"))
        #expect(p4x5.contains("Stretch"))
        #expect(p4x5.contains("Purr / Love"))

        // Slice 4x4 (16 poses) and 4x5 (20 poses)
        let slicer = SpriteSheetSlicer(maxDimension: 128)

        let sheet4x4 = try makeSolidPNG(width: 400, height: 400)
        let sliced4x4 = try slicer.slice(imageData: sheet4x4, layout: .grid4x4, removeBackground: false)
        #expect(sliced4x4.poses.count == 16)
        for pose in SpriteSheetLayout.grid4x4.posesInOrder {
            #expect(sliced4x4.poses[pose] != nil)
        }

        let sheet4x5 = try makeSolidPNG(width: 400, height: 500)
        let sliced4x5 = try slicer.slice(imageData: sheet4x5, layout: .grid4x5, removeBackground: false)
        #expect(sliced4x5.poses.count == 20)
        for pose in SpriteSheetLayout.grid4x5.posesInOrder {
            #expect(sliced4x5.poses[pose] != nil)
        }

        // Undersized 4x5 sheet is rejected cleanly
        let tiny4x5 = try makeSolidPNG(width: 60, height: 60)
        #expect(throws: SpriteSheetError.slicingFailed) {
            try slicer.slice(imageData: tiny4x5, layout: .grid4x5, removeBackground: false)
        }
    }

    @Test("PetBehaviorEngine preferredPose selects love/pounce/climb/dragged/groom/stretch accurately without squashY flicker")
    func preferredPoseSelectionAndFallbacks() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let poses4x5 = Set(SpriteSheetLayout.grid4x5.posesInOrder)
        let poses4x4 = Set(SpriteSheetLayout.grid4x4.posesInOrder)
        let poses4x3 = Set(SpriteSheetLayout.grid4x3.posesInOrder)

        // 1. Petting stays `.love` for the ENTIRE 1.6s petting duration (even after squashY recovers past 0.96)
        var petEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .stayPut)
        _ = petEngine.handlePetted()
        #expect(petEngine.happyStyle == .purr)
        for _ in 0..<80 { // 80 * 1/60s = 1.33s (well past squashY recovery at 0.11s)
            _ = petEngine.step(dt: 1.0 / 60.0)
            #expect(petEngine.state == .happy)
            #expect(petEngine.preferredPose(availablePoses: poses4x5) == .love)
            #expect(petEngine.preferredPose(availablePoses: poses4x4) == .happy)
            #expect(petEngine.preferredPose(availablePoses: poses4x3) == .happy)
        }

        // 2. Clicking hops and lands with squashY = 0.84, but NEVER falsely triggers `.love`
        var clickEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .stayPut)
        _ = clickEngine.handleClick()
        #expect(clickEngine.happyStyle == .joyful)
        for _ in 0..<80 {
            _ = clickEngine.step(dt: 1.0 / 60.0)
            if clickEngine.state == .happy {
                #expect(clickEngine.preferredPose(availablePoses: poses4x5) == .happy)
            }
        }

        // 3. Quick pounce stays `.pounce` continuously through the entire arc (including apex where velocity.dy ~ 0)
        var pounceEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .stayPut)
        pounceEngine.triggerQuickPounce(towardX: 500)
        #expect(pounceEngine.happyStyle == .pounce)
        var sawApex = false
        for _ in 0..<22 {
            _ = pounceEngine.step(dt: 1.0 / 60.0)
            if pounceEngine.state == .happy {
                if abs(pounceEngine.velocity.dy) <= 25 { sawApex = true }
                #expect(pounceEngine.preferredPose(availablePoses: poses4x5) == .pounce)
                #expect(pounceEngine.preferredPose(availablePoses: poses4x4) == .pounce)
                #expect(pounceEngine.preferredPose(availablePoses: poses4x3) == .happy)
            }
        }
        #expect(sawApex, "Pounce arc should pass through apex without flickering out of .pounce")

        // 4. Dragged pose uses `.dragged` on 4x5 and falls back to `.jump` on 4x4/4x3
        var dragEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .stayPut)
        dragEngine.beginDrag()
        #expect(dragEngine.preferredPose(availablePoses: poses4x5) == .dragged)
        #expect(dragEngine.preferredPose(availablePoses: poses4x4) == .jump)
        #expect(dragEngine.preferredPose(availablePoses: poses4x3) == .jump)

        // 5. Idle personality cycle visits idle, idle2, groom, and stretch on 4x5
        var idleEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .stayPut)
        var seenIdlePoses: Set<PetPose> = []
        for _ in 0..<120 { // 12 seconds at 0.1s/step
            _ = idleEngine.step(dt: 0.1)
            seenIdlePoses.insert(idleEngine.preferredPose(availablePoses: poses4x5))
        }
        #expect(seenIdlePoses == Set(PetPose.idleCyclePoses))

        // 6. Fast laser sprint cycles all 4 run frames on 4x4/4x5 and 2 run frames on 4x3
        var runEngine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam)
        runEngine.setPosition(CGPoint(x: 20, y: 0))
        var seen4x4Runs: Set<PetPose> = []
        var seen4x3Runs: Set<PetPose> = []
        for _ in 0..<90 {
            _ = runEngine.step(dt: 1.0 / 60.0, laserLocation: CGPoint(x: 780, y: 20))
            if runEngine.state == .chasingCursor && runEngine.speedRatio > 1.15 {
                seen4x4Runs.insert(runEngine.preferredPose(availablePoses: poses4x4))
                seen4x3Runs.insert(runEngine.preferredPose(availablePoses: poses4x3))
            }
        }
        #expect(seen4x4Runs == Set(PetPose.runCyclePoses))
        #expect(seen4x3Runs == Set([.run1, .run2]))
    }

    private func imagePixelSize(of pngData: Data) throws -> CGSize {
        let source = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let cg = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: cg.width, height: cg.height)
    }

    private func makeSolidPNG(width: Int, height: Int) throws -> Data {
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
        ctx.setFillColor(CGColor(srgbRed: 0.7, green: 0.5, blue: 0.3, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = ctx.makeImage()!

        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}
