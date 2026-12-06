import CoreGraphics
import Testing
@testable import PawkeeCore

@Suite("PetBehaviorEngine Tests")
struct PetBehaviorEngineTests {
    let defaultBounds = CGRect(x: 0, y: 40, width: 1440, height: 860)

    @Test("Starts grounded and centered within screen bounds")
    func initialPlacement() {
        let engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 120)
        #expect(engine.position.y == defaultBounds.minY)
        #expect(engine.position.x >= defaultBounds.minX)
        #expect(engine.position.x <= engine.maxX)
        #expect(engine.state == .idle)
    }

    @Test("Roam mode transitions to walking and remains within bounds")
    func roamTransitionsAndClamps() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 128,
            behaviorMode: .roam,
            movementSpeed: 150,
            seed: 42
        )

        var sawWalking = false
        for _ in 0..<240 {
            engine.step(dt: 0.05)
            if engine.state == .walking {
                sawWalking = true
            }
            #expect(engine.position.x >= defaultBounds.minX)
            #expect(engine.position.x <= engine.maxX)
            #expect(engine.position.y == defaultBounds.minY)
        }
        #expect(sawWalking)
    }

    @Test("Follow mouse mode chases cursor and stops at stop distance")
    func followMouseBehavior() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 100,
            behaviorMode: .followMouse,
            movementSpeed: 120
        )

        let targetCursor = CGPoint(x: 1200, y: 200)
        let startX = engine.position.x

        for _ in 0..<120 {
            engine.step(dt: 0.05, cursorLocation: targetCursor)
        }

        #expect(engine.position.x > startX)
        #expect(abs(engine.petCenter.x - targetCursor.x) <= PetBehaviorEngine.cursorStopDistance + 15)
        #expect(engine.state == .idle)
        #expect(engine.facing == .right)
    }

    @Test("Stay put mode does not move horizontally but faces cursor")
    func stayPutBehavior() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 100,
            behaviorMode: .stayPut
        )
        let initialX = engine.position.x

        engine.step(dt: 0.05, cursorLocation: CGPoint(x: 10, y: 200))
        #expect(engine.position.x == initialX)
        #expect(engine.facing == .left)

        engine.step(dt: 0.05, cursorLocation: CGPoint(x: 1300, y: 200))
        #expect(engine.position.x == initialX)
        #expect(engine.facing == .right)
    }

    @Test("Click wakes sleeping pet, hops, and emits clicked + heart events")
    func clickInteraction() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        engine.toggleSleep()
        #expect(engine.state == .sleeping)

        let events = engine.handleClick()
        #expect(events.contains(.clicked))
        #expect(events.contains(.heart))
        #expect(engine.state == .happy)
        #expect(engine.velocity.dy > 0)

        // Advance simulation until hop lands and happy state finishes
        for _ in 0..<60 {
            engine.step(dt: 0.05)
        }
        #expect(engine.position.y == defaultBounds.minY)
        #expect(engine.state == .idle)
    }

    @Test("Petting wakes sleeping pet and emits heart event")
    func pettingInteraction() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        engine.toggleSleep()

        let events = engine.handlePetted()
        #expect(events == [.heart])
        #expect(engine.state == .happy)
    }

    @Test("Drag and release above floor triggers gravity fall and landing event")
    func dragAndFallPhysics() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        engine.beginDrag()
        #expect(engine.state == .dragged)

        engine.updateDrag(to: CGPoint(x: 500, y: 400), dt: 0.05)
        #expect(engine.position.y == 400)

        engine.endDrag()
        #expect(engine.state == .falling)

        var landed = false
        for _ in 0..<120 {
            let events = engine.step(dt: 0.03)
            if events.contains(.landed) {
                landed = true
                break
            }
        }

        #expect(landed)
        #expect(engine.position.y == defaultBounds.minY)
        #expect(engine.state == .idle)
    }

    @Test("Handles invalid dt and extreme screen bounds without NaN or crashes")
    func edgeCases() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 128)
        let before = engine.position

        #expect(engine.step(dt: 0).isEmpty)
        #expect(engine.step(dt: -1.0).isEmpty)
        #expect(engine.step(dt: .nan).isEmpty)
        #expect(engine.step(dt: .infinity).isEmpty)
        #expect(engine.position == before)

        // Screen smaller than pet size should clamp safely without crashing
        engine.screenBounds = CGRect(x: 100, y: 50, width: 40, height: 40)
        engine.step(dt: 0.05)
        #expect(engine.position.x.isFinite)
        #expect(engine.position.y.isFinite)
    }

    @Test("Holding pet stationary during drag decays stale toss velocity before release")
    func dragPauseDecaysVelocity() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        engine.beginDrag()
        // Fast drag to the right and upward
        engine.updateDrag(to: CGPoint(x: 500, y: 300), dt: 0.02)
        engine.updateDrag(to: CGPoint(x: 560, y: 340), dt: 0.02)
        #expect(engine.velocity.dx > 200)

        // Hold stationary in mid-air for 0.4s without moving mouse
        for _ in 0..<24 {
            engine.step(dt: 1.0 / 60.0)
        }
        #expect(abs(engine.velocity.dx) < 10)
        #expect(abs(engine.velocity.dy) < 10)

        let releaseX = engine.position.x
        engine.endDrag()
        #expect(engine.state == .falling)

        // Should fall nearly straight down rather than launching sideways
        var landed = false
        for _ in 0..<120 {
            let events = engine.step(dt: 0.02)
            if events.contains(.landed) {
                landed = true
                break
            }
        }
        #expect(landed)
        #expect(abs(engine.position.x - releaseX) < 10)
        #expect(engine.position.y == defaultBounds.minY)
    }

    @Test("Follow mouse mode stops idling instead of running against screen edge for large pets")
    func followMouseStopsAtScreenEdge() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 220,
            behaviorMode: .followMouse,
            movementSpeed: 150
        )

        // Put cursor at the extreme left edge where petCenter (x=110) cannot get within 65pt
        let edgeCursor = CGPoint(x: 5, y: 200)
        for _ in 0..<180 {
            engine.step(dt: 0.05, cursorLocation: edgeCursor)
        }

        #expect(engine.position.x == defaultBounds.minX)
        #expect(engine.state == .idle)
        #expect(engine.velocity.dx == 0)
    }

    @Test("Locomotion accelerates smoothly and advances gaitPhase strictly with horizontal distance")
    func smoothAccelerationAndDistanceDrivenGait() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 120,
            behaviorMode: .followMouse,
            movementSpeed: 140
        )

        let startX = engine.position.x
        let farRightCursor = CGPoint(x: 1350, y: 120)

        // First 60Hz tick: should accelerate gradually rather than snapping immediately to full speed
        engine.step(dt: 1.0 / 60.0, cursorLocation: farRightCursor)
        #expect(engine.state == .chasingCursor)
        #expect(engine.velocity.dx > 0)
        #expect(engine.velocity.dx < 30)

        // Advance 0.5s — should build up speed and advance gaitPhase proportionally to distance
        for _ in 0..<30 {
            engine.step(dt: 1.0 / 60.0, cursorLocation: farRightCursor)
        }
        let movedDistance = engine.position.x - startX
        #expect(movedDistance > 30)
        #expect(engine.gaitPhase > 0.25)
        #expect(engine.speedRatio > 0.8)

        // Switching to stayPut stops gaitPhase from advancing while idle
        let gaitBeforeIdle = engine.gaitPhase
        engine.behaviorMode = .stayPut
        for _ in 0..<20 {
            engine.step(dt: 1.0 / 60.0, cursorLocation: farRightCursor)
        }
        #expect(engine.gaitPhase == gaitBeforeIdle)
        #expect(engine.speedRatio < 0.05)
    }

    @Test("Turning around interpolates turnProgress smoothly from +1 to -1")
    func smoothTurnAround() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 100,
            behaviorMode: .stayPut
        )
        #expect(engine.facing == .right)
        #expect(engine.turnProgress == 1.0)

        // Put cursor to the left
        engine.step(dt: 1.0 / 60.0, cursorLocation: CGPoint(x: 10, y: 100))
        #expect(engine.facing == .left)
        // Smooth turn should be mid-transition on the first frame, not instantaneously -1
        #expect(engine.turnProgress < 1.0)
        #expect(engine.turnProgress > -1.0)

        for _ in 0..<20 {
            engine.step(dt: 1.0 / 60.0, cursorLocation: CGPoint(x: 10, y: 100))
        }
        #expect(engine.turnProgress == -1.0)
    }

    @Test("Fast direction reversal brakes before turning and never moonwalks backwards")
    func fastReversalNeverMoonwalks() {
        var engine = PetBehaviorEngine(
            screenBounds: defaultBounds,
            petSize: 120,
            behaviorMode: .followMouse,
            movementSpeed: 160
        )

        // Build high rightward velocity
        let farRight = CGPoint(x: 1380, y: 100)
        for _ in 0..<45 {
            engine.step(dt: 1.0 / 60.0, cursorLocation: farRight)
        }
        #expect(engine.velocity.dx > 150)
        #expect(engine.facing == .right)

        // Suddenly move cursor to far left
        let farLeft = CGPoint(x: 20, y: 100)
        for _ in 0..<60 {
            let prevX = engine.position.x
            let prevGait = engine.gaitPhase
            engine.step(dt: 1.0 / 60.0, cursorLocation: farLeft)
            let dx = engine.position.x - prevX
            let facingSign: CGFloat = engine.facing == .right ? 1 : -1

            // Never face left while still sliding rapidly to the right
            if engine.velocity.dx > 40 {
                #expect(engine.facing == .right)
            }
            // Never advance gaitPhase while moving opposite to facing direction
            if dx * facingSign < -0.01 {
                #expect(engine.gaitPhase == prevGait)
            }
        }

        // After braking and turning, should be chasing left cleanly
        #expect(engine.facing == .left)
        #expect(engine.velocity.dx < -100)
    }

    @Test("Toggling sleep while perched on a shelf keeps the pet sleeping on the shelf instead of teleporting to floor")
    func toggleSleepStaysOnPerch() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        let shelf = CGRect(x: 100, y: 240, width: 320, height: 20)
        engine.perchSurfaces = [shelf]
        engine.setPosition(CGPoint(x: 180, y: shelf.maxY))

        engine.toggleSleep()
        #expect(engine.state == .sleeping)
        #expect(engine.position.y == shelf.maxY)

        // Stepping while sleeping on shelf should keep it perched and emit sleepZ
        var sawSleepZ = false
        for _ in 0..<40 {
            let events = engine.step(dt: 0.05)
            if events.contains(.sleepZ) { sawSleepZ = true }
            #expect(engine.state == .sleeping)
            #expect(engine.position.y == shelf.maxY)
        }
        #expect(sawSleepZ)
    }

    @Test("Tapping a pet perched on a shelf hops happily and lands back on the shelf without tunneling through")
    func happyHopOnShelfLandsBackOnShelf() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        let shelf = CGRect(x: 100, y: 240, width: 320, height: 20)
        engine.perchSurfaces = [shelf]
        engine.setPosition(CGPoint(x: 180, y: shelf.maxY))

        let events = engine.handleClick()
        #expect(events.contains(.clicked))
        #expect(engine.state == .happy)

        // Step with 0.05s frame time (PlaygroundView's max dt) through the entire hop and happy duration
        for _ in 0..<40 {
            engine.step(dt: 0.05)
            #expect(engine.position.y >= shelf.maxY - 0.5)
        }
        #expect(engine.position.y == shelf.maxY)
        #expect(engine.state == .idle)
    }

    @Test("Toggling sleep while mid-air above a shelf settles onto that shelf instead of teleporting through it to floor")
    func toggleSleepAboveShelfSettlesOnShelf() {
        var engine = PetBehaviorEngine(screenBounds: defaultBounds, petSize: 100)
        let shelf = CGRect(x: 100, y: 240, width: 320, height: 20)
        engine.perchSurfaces = [shelf]
        engine.setPosition(CGPoint(x: 180, y: shelf.maxY + 40))

        engine.toggleSleep()
        #expect(engine.state == .sleeping)
        #expect(engine.position.y == shelf.maxY)
    }

    @Test("Treat dropped above a shelf lands and stays perched on the shelf instead of falling through")
    func treatLandsAndStaysOnShelf() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 700)
        let shelf = CGRect(x: 18, y: 200, width: 180, height: 20)
        var treat = PetToyEngine(
            kind: .treat,
            position: CGPoint(x: 90, y: 310),
            velocity: .zero,
            screenBounds: bounds,
            size: 22
        )
        treat.perchSurfaces = [shelf]

        for _ in 0..<120 {
            _ = treat.step(dt: 1.0 / 60.0)
        }

        #expect(treat.isActive)
        #expect(abs(treat.position.y - shelf.maxY) < 0.5)
        #expect(treat.size == 22)
    }

    @Test("Laser mode chases tightly to the laser dot instead of stopping 65pt away")
    func laserTightChaseAndQuickPounce() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        var engine = PetBehaviorEngine(
            screenBounds: bounds,
            petSize: 96,
            behaviorMode: .roam,
            movementSpeed: 120
        )
        engine.setPosition(CGPoint(x: 40, y: 0))

        let laser = CGPoint(x: 310, y: 24)
        for _ in 0..<180 {
            engine.step(dt: 1.0 / 60.0, laserLocation: laser)
        }

        // Must get much closer than cursorStopDistance (65pt)
        #expect(abs(engine.petCenter.x - laser.x) <= 24)
        #expect(engine.facing == .right)

        // Trigger quick pounce, move laser to left side, and verify pet resumes chasing quickly
        engine.triggerQuickPounce(towardX: laser.x)
        #expect(engine.state == .happy)

        let nextLaser = CGPoint(x: 70, y: 24)
        for _ in 0..<180 {
            engine.step(dt: 1.0 / 60.0, laserLocation: nextLaser)
        }
        #expect(abs(engine.petCenter.x - nextLaser.x) <= 24)
        #expect(engine.facing == .left)
    }

    @Test("Pet perched on a shelf hops down to chase a laser dot off the shelf")
    func laserDropsFromShelfWhenOffShelf() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        let shelf = CGRect(x: 18, y: 170, width: 180, height: 20)
        var engine = PetBehaviorEngine(
            screenBounds: bounds,
            petSize: 96,
            behaviorMode: .roam,
            movementSpeed: 120
        )
        engine.perchSurfaces = [shelf]
        engine.setPosition(CGPoint(x: 60, y: shelf.maxY))

        // Laser is on the right side of the room, only 40pt below shelf (previously ignored by -70pt threshold!)
        let laser = CGPoint(x: 330, y: shelf.maxY - 40)
        var reachedFloor = false
        for _ in 0..<180 {
            engine.step(dt: 1.0 / 60.0, laserLocation: laser)
            if engine.position.y == bounds.minY {
                reachedFloor = true
            }
        }

        #expect(reachedFloor)
        #expect(engine.position.y < shelf.maxY)
        #expect(abs(engine.petCenter.x - laser.x) <= 50)
    }

    @Test("Pet actively chases and leaps toward floating bubbles in roam mode")
    func bubbleChaseAndLeap() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        var engine = PetBehaviorEngine(
            screenBounds: bounds,
            petSize: 96,
            behaviorMode: .roam,
            movementSpeed: 120
        )
        engine.setPosition(CGPoint(x: 30, y: 0))

        // Overhead floating bubble on the right side
        let bubble = CGPoint(x: 260, y: 145)
        var sawChase = false
        var sawLeapAboveFloor = false
        for _ in 0..<180 {
            engine.step(dt: 1.0 / 60.0, bubbleLocation: bubble)
            if engine.state == .chasingCursor {
                sawChase = true
            }
            if engine.position.y > 20 {
                sawLeapAboveFloor = true
            }
        }

        #expect(sawChase)
        #expect(sawLeapAboveFloor)
        #expect(abs(engine.petCenter.x - bubble.x) <= 75)
    }

    @Test("Pet perched on lower left shelf drops down to chase laser on upper right shelf instead of getting stuck")
    func lowerShelfToUpperShelfLaserChase() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        let leftShelf = CGRect(x: 18, y: 170, width: 180, height: 20)
        let rightShelf = CGRect(x: 192, y: 320, width: 180, height: 20)
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .followMouse, movementSpeed: 130, seed: 7)
        engine.perchSurfaces = [leftShelf, rightShelf]
        engine.perchOnWindows = true
        engine.setPosition(CGPoint(x: 60, y: leftShelf.maxY))

        let upperLaser = CGPoint(x: 310, y: rightShelf.maxY + 12)
        var droppedFromLeftShelf = false
        for _ in 0..<240 {
            _ = engine.step(dt: 1.0 / 60.0, laserLocation: upperLaser)
            if engine.position.y < leftShelf.maxY - 10 {
                droppedFromLeftShelf = true
            }
        }

        #expect(droppedFromLeftShelf)
        #expect(engine.petCenter.x > leftShelf.maxX)
    }

    @Test("Pet perched on lower left shelf drops down to chase high bubble on right side")
    func lowerShelfToHighRightBubbleChase() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        let leftShelf = CGRect(x: 18, y: 170, width: 180, height: 20)
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 130, seed: 11)
        engine.perchSurfaces = [leftShelf]
        engine.perchOnWindows = true
        engine.setPosition(CGPoint(x: 60, y: leftShelf.maxY))

        let highRightBubble = CGPoint(x: 320, y: 360)
        var droppedFromLeftShelf = false
        for _ in 0..<180 {
            _ = engine.step(dt: 1.0 / 60.0, bubbleLocation: highRightBubble)
            if engine.position.y < leftShelf.maxY - 10 {
                droppedFromLeftShelf = true
            }
        }

        #expect(droppedFromLeftShelf)
        #expect(engine.petCenter.x > leftShelf.maxX)
    }
}
