import CoreGraphics
import Foundation
import PawkeeCore
import Testing

@Suite("MacPet v2.0 Feature Tests")
struct MacPetV2Tests {
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)

    @Test("Falling pet lands on an open window perch and falls down when the window closes")
    func windowPerchingLifecycle() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam)
        let windowSurface = CGRect(x: 300, y: 120, width: 500, height: 280) // top edge at y = 400
        engine.perchOnWindows = true
        engine.perchSurfaces = [windowSurface]

        // Position pet above the window and release straight down
        engine.setPosition(CGPoint(x: 500, y: 480))
        engine.beginDrag()
        engine.endDrag()
        #expect(engine.state == .falling)

        var landed = false
        for _ in 0..<80 {
            let events = engine.step(dt: 1.0 / 60.0)
            if events.contains(.landed) {
                landed = true
                break
            }
        }

        #expect(landed)
        #expect(abs(engine.position.y - 400) <= 1.0)
        #expect(engine.state == .idle)

        // Window closes -> pet smoothly falls back to the desktop floor (y = 0)
        engine.perchSurfaces = []
        _ = engine.step(dt: 1.0 / 60.0)
        #expect(engine.state == .falling)

        for _ in 0..<120 {
            _ = engine.step(dt: 1.0 / 60.0)
        }
        #expect(abs(engine.position.y - bounds.minY) <= 1.0)
    }

    @Test("Pet chases active toy and emits caughtToy + heart upon reaching it")
    func petChasesAndCatchesToy() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 160)
        engine.setPosition(CGPoint(x: 100, y: 0))

        let toyCenter = CGPoint(x: 320, y: 20)
        var caught = false
        for _ in 0..<180 {
            let events = engine.step(dt: 1.0 / 60.0, cursorLocation: nil, toyLocation: toyCenter)
            if events.contains(.caughtToy) {
                caught = true
                #expect(events.contains(.heart))
                break
            }
        }
        #expect(caught)
        #expect(engine.state == .happy)
    }

    @Test("Pet enters eating state and emits ateTreat when reaching a dropped treat")
    func petEatsTreat() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 160)
        engine.setPosition(CGPoint(x: 100, y: 0))

        let treatCenter = CGPoint(x: 260, y: 20)
        var ate = false
        for _ in 0..<180 {
            let events = engine.step(dt: 1.0 / 60.0, cursorLocation: nil, toyLocation: treatCenter, toyKind: .treat)
            if events.contains(.ateTreat) {
                ate = true
                #expect(events.contains(.caughtToy))
                break
            }
        }
        #expect(ate)
        #expect(engine.state == .eating)
    }

    @Test("Pet perched on a window hops down to eat a treat directly below on the desktop floor")
    func perchedPetDropsDownForTreatBelow() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 160)
        let windowSurface = CGRect(x: 200, y: 100, width: 600, height: 300) // top at y = 400
        engine.perchOnWindows = true
        engine.perchSurfaces = [windowSurface]
        engine.setPosition(CGPoint(x: 450, y: 400))

        let treatBelow = CGPoint(x: 500, y: 20)
        var ate = false
        for _ in 0..<240 {
            let events = engine.step(dt: 1.0 / 60.0, cursorLocation: nil, toyLocation: treatBelow, toyKind: .treat)
            if events.contains(.ateTreat) {
                ate = true
                break
            }
        }

        #expect(ate)
        #expect(engine.position.y <= bounds.minY + 2)
    }

    @Test("Pet climbs up an open window automatically to catch a ball resting on top of it")
    func petClimbsWindowToReachBallOnTop() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 150)
        let terminalWindow = CGRect(x: 200, y: 80, width: 600, height: 340) // top at y = 420
        engine.perchOnWindows = true
        engine.perchSurfaces = [terminalWindow]
        engine.setPosition(CGPoint(x: 450, y: 0))

        let ballOnTerminal = CGPoint(x: 500, y: 440)
        var climbed = false
        var caught = false
        for _ in 0..<360 {
            let events = engine.step(dt: 1.0 / 60.0, cursorLocation: nil, toyLocation: ballOnTerminal, toyKind: .ball)
            if engine.state == .climbing {
                climbed = true
            }
            if events.contains(.caughtToy) {
                caught = true
                break
            }
        }

        #expect(climbed)
        #expect(caught)
        #expect(engine.position.y >= 415)
    }

    @Test("Pet leaps up to a floating window's lower corner first and only climbs once touching the window edge")
    func petJumpsToFloatingWindowCornerBeforeClimbing() {
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 150)
        // Floating Terminal window well above the floor: minY = 180, maxY = 460
        let floatingWindow = CGRect(x: 300, y: 180, width: 520, height: 280)
        engine.perchOnWindows = true
        engine.perchSurfaces = [floatingWindow]
        engine.setPosition(CGPoint(x: 120, y: 0))

        let ballOnWindow = CGPoint(x: 520, y: 470)
        var jumpedBeforeClimb = false
        var climbedBelowWindow = false
        var firstClimbY: CGFloat?
        var caught = false

        for _ in 0..<420 {
            let events = engine.step(dt: 1.0 / 60.0, cursorLocation: nil, toyLocation: ballOnWindow, toyKind: .ball)
            if engine.state == .falling && engine.velocity.dy > 0 && firstClimbY == nil {
                jumpedBeforeClimb = true
            }
            if engine.state == .climbing {
                if firstClimbY == nil {
                    firstClimbY = engine.position.y
                }
                if engine.position.y < floatingWindow.minY - 4 {
                    climbedBelowWindow = true
                }
            }
            if events.contains(.caughtToy) {
                caught = true
                break
            }
        }

        #expect(jumpedBeforeClimb)
        #expect(!climbedBelowWindow)
        #expect((firstClimbY ?? 0) >= floatingWindow.minY - 1)
        #expect(caught)
        #expect(engine.position.y >= floatingWindow.maxY - 5)
    }

    @Test("PetToyEngine bounces ball and consumes treat on catch")
    func toyPhysicsAndCatch() {
        var ball = PetToyEngine(
            kind: .ball,
            position: CGPoint(x: 400, y: 200),
            velocity: CGVector(dx: 120, dy: 0),
            screenBounds: bounds
        )
        var bounced = false
        for _ in 0..<90 {
            if ball.step(dt: 1.0 / 60.0).contains(.bounced) {
                bounced = true
                break
            }
        }
        #expect(bounced)
        #expect(ball.isActive)

        ball.handlePetCatch(petFacing: .right)
        #expect(ball.isActive)
        #expect(ball.velocity.dy > 200)

        // After 4 total bats, the ball finishes the rally and disappears (no infinite loop)
        for _ in 0..<3 {
            for _ in 0..<4 {
                _ = ball.step(dt: 0.1)
            }
            ball.handlePetCatch(petFacing: .left)
        }
        #expect(!ball.isActive)

        var treat = PetToyEngine(
            kind: .treat,
            position: CGPoint(x: 400, y: 0),
            velocity: .zero,
            screenBounds: bounds
        )
        treat.handlePetCatch(petFacing: .left)
        #expect(!treat.isActive)
    }

    @Test("MacPetArchive exports and imports multi-pose pets cleanly")
    func archiveRoundTrip() throws {
        let dirA = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetArchiveA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetArchiveB-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storageA = PetStorage(baseDirectory: dirA)
        let storageB = PetStorage(baseDirectory: dirB)

        let baseData = Data([0x89, 0x50, 0x4E, 0x47, 0xAA])
        let walk1Data = Data([0x89, 0x50, 0x4E, 0x47, 0xBB])
        let sleepData = Data([0x89, 0x50, 0x4E, 0x47, 0xCC])

        let pet = try storageA.addPet(name: "Pasha", pngData: baseData, backgroundRemoved: true)
        let withPoses = try storageA.savePosePack(for: pet.id, poses: [.walk1: walk1Data, .sleeping: sleepData])

        let archiveBytes = try MacPetArchive.exportData(for: withPoses, storage: storageA)
        let imported = try MacPetArchive.importData(archiveBytes, into: storageB)

        #expect(imported.name == "Pasha")
        #expect(imported.hasPosePack)
        #expect(storageB.loadImageData(for: imported) == baseData)
        #expect(storageB.loadPoseImageData(for: imported, pose: .walk1) == walk1Data)
        #expect(storageB.loadPoseImageData(for: imported, pose: .sleeping) == sleepData)

        #expect(throws: MacPetArchiveError.cannotExportBuiltInPet) {
            _ = try MacPetArchive.exportData(for: .builtInDefault, storage: storageA)
        }
        #expect(throws: MacPetArchiveError.invalidArchiveData) {
            _ = try MacPetArchive.importData(Data("corrupt".utf8), into: storageB)
        }
    }

    @Test("MacPetArchive preserves all 12 poses from a 4x3 Cinema sprite pack")
    func archiveRoundTripAll12Poses() throws {
        let dirA = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetArchive12A-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetArchive12B-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storageA = PetStorage(baseDirectory: dirA)
        let storageB = PetStorage(baseDirectory: dirB)
        let baseData = Data([0x89, 0x50, 0x4E, 0x47, 0x00])

        var allPoses: [PetPose: Data] = [:]
        for (idx, pose) in PetPose.allCases.enumerated() {
            allPoses[pose] = Data([0x89, 0x50, 0x4E, 0x47, UInt8(idx + 1)])
        }

        let pet = try storageA.addPet(name: "Milo", pngData: baseData, backgroundRemoved: true)
        let withPoses = try storageA.savePosePack(for: pet.id, poses: allPoses)

        let exported = try MacPetArchive.exportData(for: withPoses, storage: storageA)
        let imported = try MacPetArchive.importData(exported, into: storageB)

        for (pose, expectedData) in allPoses {
            #expect(storageB.loadPoseImageData(for: imported, pose: pose) == expectedData)
        }
    }

    @Test("PetSettings remains backward-compatible with v1 JSON without v2 fields")
    func settingsBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "autoRemoveBackground": true,
          "behaviorMode": "roam",
          "isVisible": true,
          "movementSpeed": 120,
          "petSize": 140,
          "selectedPetID": "00000000-0000-0000-0000-000000000001",
          "showParticles": true
        }
        """.data(using: .utf8)!

        var decoded = try JSONDecoder().decode(PetSettings.self, from: legacyJSON)
        decoded.sanitize()
        #expect(decoded.resolvedActivePetIDs == [PetProfile.builtInDefaultID])
        #expect(decoded.isPerchOnWindowsEnabled == true)
        #expect(decoded.isHapticsEnabled == true)
        #expect(decoded.isMotionPhysicsEnabled == true)
    }

    @Test("Tilt gravity accelerates resting ball and treat from standstill on the floor")
    func tiltGravityAcceleratesRestingToyFromZero() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        for kind in [PetToyKind.ball, PetToyKind.treat] {
            var toy = PetToyEngine(
                kind: kind,
                position: CGPoint(x: 180, y: 0),
                velocity: .zero,
                screenBounds: bounds,
                size: 32
            )
            for _ in 0..<30 {
                toy.step(dt: 1.0 / 60.0, horizontalAcceleration: 300)
            }
            #expect(toy.velocity.dx > 20, "Resting \(kind.rawValue) should accelerate under gentle tilt")
            #expect(toy.position.x > 190, "Resting \(kind.rawValue) should roll noticeably across the floor")
        }
    }

    @Test("Continuous tilt against a wall does not spam bounce events")
    func tiltGravityAgainstWallDoesNotSpamBounceEvents() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        var toy = PetToyEngine(
            kind: .ball,
            position: CGPoint(x: 0, y: 0),
            velocity: .zero,
            screenBounds: bounds,
            size: 32
        )
        var bounceCount = 0
        for _ in 0..<60 {
            let events = toy.step(dt: 1.0 / 60.0, horizontalAcceleration: -400)
            if events.contains(.bounced) {
                bounceCount += 1
            }
        }
        #expect(bounceCount == 0, "A toy resting against a wall under tilt must not spam bounce events")
    }
}
