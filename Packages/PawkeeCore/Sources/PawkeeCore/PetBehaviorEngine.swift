import CoreGraphics
import Foundation

public enum PetState: String, Equatable, Sendable {
    case idle
    case walking
    case chasingCursor
    case dragged
    case falling
    case climbing
    case happy
    case eating
    case sleeping
}

public enum PetHappyStyle: String, Equatable, Sendable {
    case joyful
    case pounce
    case purr
}

public enum PetFacing: String, Codable, Equatable, Sendable {
    case left
    case right
}

public enum PetInteractionEvent: Equatable, Sendable {
    case heart
    case sleepZ
    case landed
    case clicked
    case caughtToy
    case ateTreat
}

/// Deterministic, UI-independent state machine and 2D physics engine for the desktop pet.
/// Coordinates follow macOS AppKit screen space (bottom-left origin, `screenBounds.minY` is the floor).
public struct PetBehaviorEngine: Sendable {
    public private(set) var position: CGPoint
    public private(set) var velocity: CGVector = .zero
    public private(set) var state: PetState = .idle
    public private(set) var happyStyle: PetHappyStyle = .joyful
    public private(set) var facing: PetFacing = .right
    public private(set) var animationPhase: Double = 0
    /// Distance-driven gait cycle phase (1.0 = one complete walk/run cycle), preventing foot-sliding at any speed.
    public private(set) var gaitPhase: Double = 0
    /// Normalized horizontal speed (`abs(velocity.dx) / movementSpeed`), smoothly ramps during start/stop.
    public private(set) var speedRatio: CGFloat = 0
    /// Smoothly interpolated facing scale from `-1.0` (left) to `+1.0` (right) for natural turns.
    public private(set) var turnProgress: CGFloat = 1.0
    /// Smoothed horizontal acceleration (pt/s²) for subtle forward lean on start and lean-back on braking.
    public private(set) var horizontalAcceleration: CGFloat = 0
    /// Vertical stretch factor: 1.0 = neutral, < 1.0 = squashed, > 1.0 = stretched.
    public private(set) var squashY: CGFloat = 1.0

    public var petSize: CGFloat {
        didSet {
            petSize = max(32, petSize.isFinite ? petSize : 128)
            clampToScreen()
        }
    }

    public var screenBounds: CGRect {
        didSet {
            clampToScreen()
        }
    }

    public var behaviorMode: PetBehaviorMode
    public var movementSpeed: CGFloat
    /// Visible window rectangles in AppKit screen space whose top edges (`maxY`) can act as perch surfaces.
    public var perchSurfaces: [CGRect] = []
    /// Optional center positions of other active pets (used to prevent shelf overcrowding and stacking).
    public var otherPetPositions: [CGPoint] = []
    public var perchOnWindows: Bool = true
    /// When enabled in Roam mode, the pet can spontaneously hop up onto reachable open windows.
    public var autonomousLiving: Bool = true

    private var stateTimer: Double = 0
    private var stateDuration: Double = 2.5
    private var sleepParticleTimer: Double = 0
    private var dragIdleTime: Double = 0
    private var dropThroughTimer: Double = 0
    private var windowLeapCooldown: Double = 0
    private var climbingTargetY: CGFloat?
    private var climbingLandingX: CGFloat?
    private var pendingClimbSurface: CGRect?
    private var pendingClimbFromLeft: Bool = true
    private var pendingClimbLatchY: CGFloat = 0
    private var walkTargetX: CGFloat?
    private var roamSpeedMultiplier: CGFloat = 1.0
    private var idleStreak: Int = 0
    private var rngState: UInt64

    public static let gravity: CGFloat = 1500
    public static let cursorStopDistance: CGFloat = 65
    public static let maxTossSpeed: CGFloat = 900
    public static let walkAcceleration: CGFloat = 420
    public static let walkDeceleration: CGFloat = 520
    public static let chaseAcceleration: CGFloat = 680

    public init(
        screenBounds: CGRect,
        petSize: CGFloat = 128,
        behaviorMode: PetBehaviorMode = .roam,
        movementSpeed: CGFloat = 110,
        seed: UInt64 = 0x5EED_CAFE_1234
    ) {
        let safeSize = max(32, petSize.isFinite ? petSize : 128)
        self.screenBounds = screenBounds
        self.petSize = safeSize
        self.behaviorMode = behaviorMode
        self.movementSpeed = max(20, movementSpeed.isFinite ? movementSpeed : 110)
        self.rngState = seed == 0 ? 1 : seed

        let startX = screenBounds.midX - safeSize / 2
        let startY = screenBounds.minY
        self.position = CGPoint(x: startX, y: startY)
        self.stateDuration = 1.4 + nextUnitRandom() * 2.2
        clampToScreen()
    }

    /// Deterministic non-zero 64-bit FNV-1a seed derived from a pet's UUID.
    public static func deterministicSeed(for id: UUID) -> UInt64 {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in bytes {
            hash ^= UInt64(b)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash == 0 ? 0x5EED_CAFE_1234 : hash
    }

    /// Computes evenly spaced floor spawn positions for `count` simultaneous pets inside `screenBounds`.
    public static func spawnPositions(
        count: Int,
        in screenBounds: CGRect,
        petSize: CGFloat
    ) -> [CGPoint] {
        guard count > 0 else { return [] }
        let safeSize = max(32, petSize.isFinite ? petSize : 128)
        let minX = screenBounds.minX
        let maxX = max(minX, screenBounds.maxX - safeSize)
        let y = screenBounds.minY
        if count == 1 {
            let x = min(max(screenBounds.midX - safeSize * 0.5, minX), maxX)
            return [CGPoint(x: x, y: y)]
        }
        return (0..<count).map { idx in
            let fraction = CGFloat(idx + 1) / CGFloat(count + 1)
            let rawX = screenBounds.minX + screenBounds.width * fraction - safeSize * 0.5
            let clampedX = min(max(rawX, minX), maxX)
            return CGPoint(x: clampedX, y: y)
        }
    }

    /// Picks a floor spawn position for a newly added pet that maximizes horizontal clearance from `existingPositions`.
    public static func nextSpawnPosition(
        existingPositions: [CGPoint],
        in screenBounds: CGRect,
        petSize: CGFloat
    ) -> CGPoint {
        let safeSize = max(32, petSize.isFinite ? petSize : 128)
        let minX = screenBounds.minX
        let maxX = max(minX, screenBounds.maxX - safeSize)
        let y = screenBounds.minY
        let centerX = min(max(screenBounds.midX - safeSize * 0.5, minX), maxX)
        guard !existingPositions.isEmpty, maxX > minX + 1 else {
            return CGPoint(x: centerX, y: y)
        }

        let span = maxX - minX
        let sampleCount = 13
        var bestX = centerX
        var bestMinDist: CGFloat = -1
        var bestCenterBias: CGFloat = .greatestFiniteMagnitude

        for i in 0..<sampleCount {
            let t = 0.08 + 0.84 * (CGFloat(i) / CGFloat(sampleCount - 1))
            let candidateX = minX + span * t
            let minDist = existingPositions.reduce(CGFloat.greatestFiniteMagnitude) { acc, pt in
                min(acc, abs(candidateX - pt.x))
            }
            let centerBias = abs(candidateX - centerX)
            if minDist > bestMinDist + 1.0 || (abs(minDist - bestMinDist) <= 1.0 && centerBias < bestCenterBias) {
                bestMinDist = minDist
                bestCenterBias = centerBias
                bestX = candidateX
            }
        }
        return CGPoint(x: min(max(bestX, minX), maxX), y: y)
    }

    /// Floor Y coordinate in AppKit screen space.
    public var floorY: CGFloat {
        screenBounds.minY
    }

    /// Maximum allowed X coordinate so the pet stays inside `screenBounds`.
    public var maxX: CGFloat {
        max(screenBounds.minX, screenBounds.maxX - petSize)
    }

    /// Maximum allowed Y coordinate so the pet stays inside `screenBounds`.
    public var maxY: CGFloat {
        max(screenBounds.minY, screenBounds.maxY - petSize)
    }

    public var petCenter: CGPoint {
        CGPoint(x: position.x + petSize / 2, y: position.y + petSize / 2)
    }

    /// Advances simulation by `dt` seconds.
    @discardableResult
    public mutating func step(
        dt rawDt: Double,
        cursorLocation: CGPoint? = nil,
        toyLocation: CGPoint? = nil,
        toyKind: PetToyKind = .ball,
        toyCanBeCaught: Bool = true,
        laserLocation: CGPoint? = nil,
        bubbleLocation: CGPoint? = nil
    ) -> [PetInteractionEvent] {
        guard rawDt.isFinite, rawDt > 0 else { return [] }
        // Cap dt so sleep/wake or frame drops never cause teleportation
        let dt = min(rawDt, 0.1)
        var events: [PetInteractionEvent] = []
        let prevX = position.x
        let prevVx = velocity.dx

        animationPhase += dt
        if dropThroughTimer > 0 {
            dropThroughTimer = max(0, dropThroughTimer - dt)
        }
        if windowLeapCooldown > 0 {
            windowLeapCooldown = max(0, windowLeapCooldown - dt)
        }
        // Smoothly recover squash/stretch toward 1.0
        squashY += (1.0 - squashY) * min(1.0, CGFloat(dt) * 10.0)

        switch state {
        case .dragged:
            // Position is driven directly by `updateDrag`, but decay stale toss velocity if held stationary.
            squashY = 1.08
            dragIdleTime += dt
            if dragIdleTime > 0.06 {
                let decay = max(0, 1.0 - CGFloat(dt) * 18.0)
                velocity.dx *= decay
                velocity.dy *= decay
                if hypot(velocity.dx, velocity.dy) < 5 {
                    velocity = .zero
                }
            }
            updateMotionTelemetry(dt: dt, prevX: prevX, prevVx: prevVx)
            return events

        case .falling:
            stepFalling(dt: dt, events: &events)

        case .climbing:
            stepClimbing(dt: dt, events: &events)

        case .sleeping:
            velocity = .zero
            if let perch = activePerchSurface() {
                position.y = perch.maxY
            } else if position.y > floorY + 1 {
                state = .falling
                stepFalling(dt: dt, events: &events)
            } else {
                position.y = floorY
            }
            sleepParticleTimer += dt
            if sleepParticleTimer >= 1.8 {
                sleepParticleTimer = 0
                events.append(.sleepZ)
            }

        case .happy:
            stepHappy(dt: dt)

        case .eating:
            stateTimer += dt
            velocity = .zero
            if stateTimer >= stateDuration {
                state = .idle
                stateTimer = 0
                stateDuration = 2.0
            }

        case .idle, .walking, .chasingCursor:
            let support = activePerchSurface()
            let supportY = support?.maxY ?? floorY
            if position.y > supportY + 2 {
                state = .falling
                stepFalling(dt: dt, events: &events)
            } else {
                position.y = supportY
                if let laser = laserLocation {
                    stepChasingLaser(dt: dt, laserLocation: laser, support: support)
                } else if let toy = toyLocation {
                    stepChasingToy(
                        dt: dt,
                        toyLocation: toy,
                        toyKind: toyKind,
                        toyCanBeCaught: toyCanBeCaught,
                        support: support,
                        events: &events
                    )
                } else if let bubble = bubbleLocation {
                    stepChasingBubble(dt: dt, bubbleLocation: bubble, support: support)
                } else {
                    stepGrounded(dt: dt, cursorLocation: cursorLocation, support: support)
                }
            }
        }

        clampToScreen()
        updateMotionTelemetry(dt: dt, prevX: prevX, prevVx: prevVx)
        return events
    }

    @discardableResult
    public mutating func handleClick() -> [PetInteractionEvent] {
        if state == .sleeping {
            wakeUp()
        }
        state = .happy
        happyStyle = .joyful
        stateTimer = 0
        stateDuration = 1.4
        velocity = CGVector(dx: 0, dy: 260)
        squashY = 1.22
        return [.clicked, .heart]
    }

    /// Snappy, short playful pounce (used when catching a laser dot) so the pet immediately resumes chasing.
    public mutating func triggerQuickPounce(towardX: CGFloat? = nil) {
        if state == .sleeping {
            wakeUp()
        }
        var dxVel: CGFloat = 0
        if let targetX = towardX {
            let delta = targetX - petCenter.x
            if abs(delta) > 4 {
                facing = delta >= 0 ? .right : .left
                dxVel = max(-movementSpeed * 0.7, min(movementSpeed * 0.7, delta * 2.0))
            }
        }
        state = .happy
        happyStyle = .pounce
        stateTimer = 0
        stateDuration = 0.38
        velocity = CGVector(dx: dxVel, dy: 225)
        squashY = 1.20
    }

    @discardableResult
    public mutating func handlePetted() -> [PetInteractionEvent] {
        if state == .sleeping {
            wakeUp()
        }
        state = .happy
        happyStyle = .purr
        stateTimer = 0
        stateDuration = 1.6
        velocity.dx = 0
        squashY = 0.86
        return [.heart]
    }

    public mutating func beginDrag() {
        state = .dragged
        velocity = .zero
        dragIdleTime = 0
        walkTargetX = nil
        climbingTargetY = nil
        climbingLandingX = nil
        pendingClimbSurface = nil
        squashY = 1.08
    }

    public mutating func updateDrag(to newPosition: CGPoint, dt: Double) {
        guard state == .dragged else { return }
        dragIdleTime = 0
        if dt.isFinite, dt > 0.001 {
            let clampedDt = CGFloat(min(dt, 0.1))
            let vx = (newPosition.x - position.x) / clampedDt
            let vy = (newPosition.y - position.y) / clampedDt
            let clampedVx = max(-Self.maxTossSpeed, min(Self.maxTossSpeed, vx))
            let clampedVy = max(-Self.maxTossSpeed, min(Self.maxTossSpeed, vy))
            // Exponential smoothing for natural toss feel
            velocity = CGVector(
                dx: velocity.dx * 0.4 + clampedVx * 0.6,
                dy: velocity.dy * 0.4 + clampedVy * 0.6
            )
            if abs(clampedVx) > 25 {
                facing = clampedVx >= 0 ? .right : .left
            }
        }
        position = newPosition
        clampToScreen()
    }

    public mutating func endDrag() {
        guard state == .dragged else { return }
        if position.y > floorY + 1 || velocity.dy > 20 {
            state = .falling
        } else {
            position.y = floorY
            velocity = .zero
            state = .idle
            stateTimer = 0
            stateDuration = 1.8
            squashY = 0.82
        }
    }

    public mutating func toggleSleep() {
        if state == .sleeping {
            wakeUp()
        } else {
            state = .sleeping
            velocity = .zero
            walkTargetX = nil
            climbingTargetY = nil
            climbingLandingX = nil
            pendingClimbSurface = nil
            if let perch = activePerchSurface() ?? highestPerchBelow(y: position.y) {
                position.y = perch.maxY
            } else {
                position.y = floorY
            }
            sleepParticleTimer = 1.5
            squashY = 0.9
        }
    }

    public mutating func wakeUp() {
        guard state == .sleeping else { return }
        state = .idle
        stateTimer = 0
        stateDuration = 1.8
        idleStreak = 0
        squashY = 1.12
    }

    public mutating func setPosition(_ point: CGPoint) {
        position = point
        clampToScreen()
    }

    public mutating func clampToScreen() {
        guard screenBounds.width > 0, screenBounds.height > 0 else { return }
        if !position.x.isFinite { position.x = screenBounds.minX }
        if !position.y.isFinite { position.y = screenBounds.minY }
        position.x = min(max(position.x, screenBounds.minX), maxX)
        position.y = min(max(position.y, screenBounds.minY), maxY)
    }

    // MARK: - Private Simulation Steps

    private mutating func stepFalling(dt: Double, events: inout [PetInteractionEvent]) {
        let fdt = CGFloat(dt)
        let prevY = position.y
        velocity.dy -= Self.gravity * fdt
        position.x += velocity.dx * fdt
        position.y += velocity.dy * fdt

        // Bounce softly off horizontal screen edges
        if position.x <= screenBounds.minX {
            position.x = screenBounds.minX
            velocity.dx = abs(velocity.dx) * 0.45
            facing = .right
        } else if position.x >= maxX {
            position.x = maxX
            velocity.dx = -abs(velocity.dx) * 0.45
            facing = .left
        }

        // Ceiling clamp
        if position.y >= maxY {
            position.y = maxY
            if velocity.dy > 0 {
                velocity.dy = -velocity.dy * 0.25
            }
        }

        // If jumping up to latch onto a floating window's side corner, transition into climbing
        // only once the pet actually reaches the window's bottom corner / latch height.
        if let targetSurface = pendingClimbSurface {
            if !perchOnWindows {
                pendingClimbSurface = nil
            } else {
                let climbX = pendingClimbFromLeft
                    ? max(screenBounds.minX, targetSurface.minX - petSize * 0.42)
                    : min(maxX, targetSurface.maxX - petSize * 0.58)
                let reachedCorner = position.y >= targetSurface.minY - 4
                let reachedLatch = position.y >= pendingClimbLatchY - 8 || velocity.dy <= 40
                if reachedCorner && reachedLatch {
                    let landX = pendingClimbFromLeft
                        ? min(maxX, targetSurface.minX + 24)
                        : max(screenBounds.minX, targetSurface.maxX - petSize - 24)
                    position.x = climbX
                    position.y = max(targetSurface.minY, position.y)
                    facing = pendingClimbFromLeft ? .right : .left
                    climbingTargetY = targetSurface.maxY
                    climbingLandingX = landX
                    pendingClimbSurface = nil
                    state = .climbing
                    velocity = CGVector(dx: 0, dy: movementSpeed * 0.90)
                    squashY = 0.88
                    return
                }
            }
        }

        // Window perch landing (only when descending across a window's top edge and not intentionally dropping down)
        if perchOnWindows && dropThroughTimer <= 0 && velocity.dy <= 0 {
            let centerX = petCenter.x
            var landedY: CGFloat?
            for surface in perchSurfaces {
                let topY = surface.maxY
                guard topY > floorY + 8, topY <= maxY else { continue }
                guard centerX >= surface.minX + 12 && centerX <= surface.maxX - 12 else { continue }
                if prevY >= topY - 4 && position.y <= topY {
                    if let existing = landedY {
                        landedY = max(existing, topY)
                    } else {
                        landedY = topY
                    }
                }
            }
            if let perchY = landedY {
                pendingClimbSurface = nil
                position.y = perchY
                velocity = .zero
                state = .idle
                stateTimer = 0
                stateDuration = 1.8
                squashY = 0.76
                events.append(.landed)
                return
            }
        }

        // Floor landing
        if position.y <= floorY {
            pendingClimbSurface = nil
            position.y = floorY
            velocity = .zero
            state = .idle
            stateTimer = 0
            stateDuration = 1.5
            squashY = 0.74
            events.append(.landed)
        }
    }

    private mutating func stepHappy(dt: Double) {
        let fdt = CGFloat(dt)
        stateTimer += dt
        let prevY = position.y
        let supportY = (activePerchSurface() ?? highestPerchBelow(y: prevY))?.maxY ?? floorY

        // Handle playful hop arc if airborne
        if position.y > supportY || velocity.dy > 0 {
            velocity.dy -= Self.gravity * fdt
            position.x += velocity.dx * fdt
            position.y += velocity.dy * fdt
            if position.y <= supportY {
                position.y = supportY
                velocity.dy = 0
                velocity.dx = 0
                squashY = 0.84
            }
        }

        if stateTimer >= stateDuration && position.y <= supportY + 0.5 {
            state = .idle
            happyStyle = .joyful
            stateTimer = 0
            stateDuration = 2.0
        }
    }

    private mutating func stepChasingLaser(
        dt: Double,
        laserLocation: CGPoint,
        support: CGRect?
    ) {
        let dx = laserLocation.x - petCenter.x
        let desiredDir: CGFloat = dx >= 0 ? 1 : -1

        // If perched on a shelf and laser is below OR horizontally off the shelf (and not directly leapable),
        // hop down immediately so the pet can run across or climb a different shelf!
        if let shelf = support {
            let offShelfX = laserLocation.x < shelf.minX - 10 || laserLocation.x > shelf.maxX + 10
            let belowShelf = laserLocation.y < position.y - 20
            let leapableOverhead = abs(dx) <= petSize * 0.52
                && laserLocation.y > position.y + petSize * 0.72
                && laserLocation.y < position.y + petSize * 2.10
            if belowShelf || (offShelfX && !leapableOverhead) {
                triggerDropFromPerch(towardX: laserLocation.x)
                return
            }
        }

        // If laser is resting on a higher shelf, run to its edge and climb up!
        if perchOnWindows,
           laserLocation.y > position.y + petSize * 0.65,
           let targetWindow = windowSupporting(point: laserLocation) {
            let nearLeftEdge = abs(petCenter.x - targetWindow.minX) <= 65
            let nearRightEdge = abs(petCenter.x - targetWindow.maxX) <= 65
            let directlyUnderWindow = petCenter.x >= targetWindow.minX && petCenter.x <= targetWindow.maxX

            if nearLeftEdge || nearRightEdge {
                startClimbingWindow(targetWindow, fromLeftSide: nearLeftEdge)
                return
            } else if directlyUnderWindow {
                let distLeft = abs(petCenter.x - targetWindow.minX)
                let distRight = abs(petCenter.x - targetWindow.maxX)
                let edgeDir: CGFloat = (distLeft <= distRight) ? -1 : 1
                let edgeX = (edgeDir < 0) ? targetWindow.minX : targetWindow.maxX
                if abs(petCenter.x - edgeX) <= 80 {
                    startClimbingWindow(targetWindow, fromLeftSide: edgeDir < 0)
                    return
                }
                state = .chasingCursor
                let targetVx = edgeDir * movementSpeed * 1.55
                velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: Self.chaseAcceleration * 1.2 * CGFloat(dt))
                velocity.dy = 0
                facing = edgeDir > 0 ? .right : .left
                position.x += velocity.dx * CGFloat(dt)
                return
            }
        }

        // Playful upward pounce if laser dot is hovering just overhead within leaping reach!
        if abs(dx) <= petSize * 0.52,
           laserLocation.y > position.y + petSize * 0.72,
           laserLocation.y < position.y + petSize * 2.10 {
            facing = desiredDir > 0 ? .right : .left
            state = .happy
            happyStyle = .pounce
            stateTimer = 0
            stateDuration = 0.45
            velocity = CGVector(dx: desiredDir * movementSpeed * 0.75, dy: 420)
            squashY = 1.24
            return
        }

        let stopDist = max(12, petSize * 0.14)
        let minBoundX = support.map { max(screenBounds.minX, $0.minX) } ?? screenBounds.minX
        let maxBoundX = support.map { min(maxX, max($0.minX, $0.maxX - petSize)) } ?? maxX
        let blockedLeft = dx < 0 && position.x <= minBoundX + 0.5
        let blockedRight = dx > 0 && position.x >= maxBoundX - 0.5
        let fdt = CGFloat(dt)

        if abs(dx) > stopDist && !blockedLeft && !blockedRight {
            state = .chasingCursor
            let distToStop = abs(dx) - stopDist
            let easeFactor = min(1.0, max(0.35, distToStop / 36.0))
            let targetVx = desiredDir * movementSpeed * 1.55 * easeFactor
            let isReversing = velocity.dx * desiredDir < -15
            let accel = isReversing ? Self.walkDeceleration * 2.4 : Self.chaseAcceleration * 1.25
            velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: accel * fdt)
            velocity.dy = 0
            if !isReversing || abs(velocity.dx) < 35 {
                facing = desiredDir > 0 ? .right : .left
            }
            position.x += velocity.dx * fdt
        } else {
            facing = desiredDir > 0 ? .right : .left
            velocity.dx = moveToward(velocity.dx, target: 0, maxDelta: Self.walkDeceleration * 2.0 * fdt)
            velocity.dy = 0
            if abs(velocity.dx) < 10 {
                velocity.dx = 0
                state = .idle
            } else {
                position.x += velocity.dx * fdt
            }
        }
    }

    private mutating func stepChasingBubble(
        dt: Double,
        bubbleLocation: CGPoint,
        support: CGRect?
    ) {
        let dx = bubbleLocation.x - petCenter.x
        let desiredDir: CGFloat = dx >= 0 ? 1 : -1

        // If perched on a shelf and the bubble is below or horizontally off the shelf (not directly leapable),
        // hop down to chase it!
        if let shelf = support {
            let offShelfX = bubbleLocation.x < shelf.minX - 10 || bubbleLocation.x > shelf.maxX + 10
            let belowShelf = bubbleLocation.y < position.y - 20
            let leapableOverhead = abs(dx) <= petSize * 0.65
                && bubbleLocation.y > position.y + petSize * 0.55
                && bubbleLocation.y < position.y + petSize * 2.45
            if belowShelf || (offShelfX && !leapableOverhead) {
                triggerDropFromPerch(towardX: bubbleLocation.x)
                return
            }
        }

        // Playful leap into the air to swat and pop an overhead floating bubble!
        if abs(dx) <= petSize * 0.65,
           bubbleLocation.y > position.y + petSize * 0.55,
           bubbleLocation.y < position.y + petSize * 2.45 {
            facing = desiredDir > 0 ? .right : .left
            state = .happy
            happyStyle = .pounce
            stateTimer = 0
            stateDuration = 0.48
            let neededRise = max(48, bubbleLocation.y - (position.y + petSize * 0.55))
            let leapVy = min(560, max(360, sqrt(2.0 * Self.gravity * neededRise) * 1.05))
            velocity = CGVector(dx: desiredDir * movementSpeed * 0.85, dy: leapVy)
            squashY = 1.26
            return
        }

        // If a bubble floats above a reachable shelf, climb up to chase it!
        if perchOnWindows,
           bubbleLocation.y > position.y + petSize * 0.90,
           let targetWindow = windowSupporting(point: bubbleLocation) {
            let nearLeftEdge = abs(petCenter.x - targetWindow.minX) <= 65
            let nearRightEdge = abs(petCenter.x - targetWindow.maxX) <= 65
            if nearLeftEdge || nearRightEdge {
                startClimbingWindow(targetWindow, fromLeftSide: nearLeftEdge)
                return
            }
        }

        let minBoundX = support.map { max(screenBounds.minX, $0.minX) } ?? screenBounds.minX
        let maxBoundX = support.map { min(maxX, max($0.minX, $0.maxX - petSize)) } ?? maxX
        let blockedLeft = dx < 0 && position.x <= minBoundX + 0.5
        let blockedRight = dx > 0 && position.x >= maxBoundX - 0.5
        let fdt = CGFloat(dt)

        if abs(dx) > max(14, petSize * 0.16) && !blockedLeft && !blockedRight {
            state = .chasingCursor
            let targetVx = desiredDir * movementSpeed * 1.42
            let isReversing = velocity.dx * desiredDir < -15
            let accel = isReversing ? Self.walkDeceleration * 2.0 : Self.chaseAcceleration
            velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: accel * fdt)
            velocity.dy = 0
            if !isReversing || abs(velocity.dx) < 35 {
                facing = desiredDir > 0 ? .right : .left
            }
            position.x += velocity.dx * fdt
        } else {
            facing = desiredDir > 0 ? .right : .left
            state = .idle
            velocity = .zero
        }
    }

    private mutating func stepChasingToy(
        dt: Double,
        toyLocation: CGPoint,
        toyKind: PetToyKind,
        toyCanBeCaught: Bool,
        support: CGRect?,
        events: inout [PetInteractionEvent]
    ) {
        let dx = toyLocation.x - petCenter.x
        let dy = toyLocation.y - petCenter.y
        let desiredDir: CGFloat = dx >= 0 ? 1 : -1

        if abs(dx) <= petSize * 0.42 && abs(dy) <= petSize * 0.75 {
            facing = desiredDir > 0 ? .right : .left
            guard toyCanBeCaught else {
                state = .idle
                velocity = .zero
                return
            }
            stateTimer = 0
            if toyKind == .treat {
                state = .eating
                stateDuration = 1.8
                velocity = .zero
                squashY = 0.90
                events.append(.ateTreat)
                events.append(.caughtToy)
                events.append(.heart)
            } else {
                state = .happy
                happyStyle = .pounce
                stateDuration = 0.42
                velocity = CGVector(dx: desiredDir * 90, dy: 270)
                squashY = 1.24
                events.append(.caughtToy)
                events.append(.heart)
            }
            return
        }

        // Playful mid-air pounce when a bouncing ball arcs overhead within leaping reach!
        if toyKind == .ball,
           abs(dx) < petSize * 0.72,
           toyLocation.y > position.y + petSize * 0.70,
           toyLocation.y < position.y + petSize * 1.95 {
            facing = desiredDir > 0 ? .right : .left
            state = .happy
            happyStyle = .pounce
            stateTimer = 0
            stateDuration = 0.55
            velocity = CGVector(dx: desiredDir * movementSpeed * 0.9, dy: 430)
            squashY = 1.26
            return
        }

        // If perched on a window and the toy/treat is below on the floor, immediately hop down off the window!
        if support != nil && toyLocation.y < position.y - 24 {
            triggerDropFromPerch(towardX: toyLocation.x)
            return
        }

        // If the toy is resting high above on an open window:
        // First run across the floor to the window's edge; only climb once actually at the window!
        if perchOnWindows,
           toyLocation.y > position.y + petSize * 0.85,
           let targetWindow = windowSupporting(point: toyLocation) {
            let nearLeftEdge = abs(petCenter.x - targetWindow.minX) <= 65
            let nearRightEdge = abs(petCenter.x - targetWindow.maxX) <= 65
            let directlyUnderWindow = petCenter.x >= targetWindow.minX && petCenter.x <= targetWindow.maxX

            if nearLeftEdge || nearRightEdge {
                startClimbingWindow(targetWindow, fromLeftSide: nearLeftEdge)
                return
            } else if directlyUnderWindow {
                // Walk to the closer side edge of the window first so it climbs the actual window border
                let distLeft = abs(petCenter.x - targetWindow.minX)
                let distRight = abs(petCenter.x - targetWindow.maxX)
                let edgeDir: CGFloat = (distLeft <= distRight) ? -1 : 1
                let edgeX = (edgeDir < 0) ? targetWindow.minX : targetWindow.maxX
                if abs(petCenter.x - edgeX) <= 80 {
                    startClimbingWindow(targetWindow, fromLeftSide: edgeDir < 0)
                    return
                }
                state = .chasingCursor
                let targetVx = edgeDir * movementSpeed * 1.48
                velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: Self.chaseAcceleration * CGFloat(dt))
                velocity.dy = 0
                facing = edgeDir > 0 ? .right : .left
                position.x += velocity.dx * CGFloat(dt)
                return
            }
            // Otherwise fall through so the pet sprints across the floor toward the window first!
        }

        // If the pet is already directly underneath a high airborne/held toy (not on a window),
        // wait eagerly looking up instead of jittering left and right underneath it!
        if abs(dx) <= petSize * 0.45 && toyLocation.y > position.y + petSize * 0.75 {
            facing = desiredDir > 0 ? .right : .left
            state = .idle
            velocity = .zero
            return
        }

        let minBoundX = support.map { max(screenBounds.minX, $0.minX) } ?? screenBounds.minX
        let maxBoundX = support.map { min(maxX, max($0.minX, $0.maxX - petSize)) } ?? maxX
        let blockedLeft = dx < 0 && position.x <= minBoundX + 0.5
        let blockedRight = dx > 0 && position.x >= maxBoundX - 0.5

        if !blockedLeft && !blockedRight {
            state = .chasingCursor
            let targetVx = desiredDir * movementSpeed * 1.48
            let isReversing = velocity.dx * desiredDir < -15
            let accel = isReversing ? Self.walkDeceleration * 2.0 : Self.chaseAcceleration
            velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: accel * CGFloat(dt))
            velocity.dy = 0
            if !isReversing || abs(velocity.dx) < 35 {
                facing = desiredDir > 0 ? .right : .left
            }
            position.x += velocity.dx * CGFloat(dt)
        } else if support != nil && toyLocation.y < position.y - 20 {
            // Hop off the window ledge to chase a toy on the floor!
            facing = desiredDir > 0 ? .right : .left
            position.x += desiredDir * 18
            state = .falling
            velocity = CGVector(dx: desiredDir * 120, dy: 140)
        } else {
            facing = desiredDir > 0 ? .right : .left
            state = .idle
            velocity = .zero
        }
    }

    private mutating func stepGrounded(dt: Double, cursorLocation: CGPoint?, support: CGRect?) {
        let minBoundX = support.map { max(screenBounds.minX, $0.minX) } ?? screenBounds.minX
        let maxBoundX = support.map { min(maxX, max($0.minX, $0.maxX - petSize)) } ?? maxX

        switch behaviorMode {
        case .stayPut:
            state = .idle
            velocity = .zero
            walkTargetX = nil
            if let cursor = cursorLocation {
                facing = cursor.x >= petCenter.x ? .right : .left
            }

        case .followMouse:
            guard let cursor = cursorLocation else {
                state = .idle
                velocity = .zero
                return
            }
            if support != nil && cursor.y < position.y - 70 {
                triggerDropFromPerch(towardX: cursor.x)
                return
            }
            let dx = cursor.x - petCenter.x
            let desiredDir: CGFloat = dx >= 0 ? 1 : -1
            let blockedLeft = dx < 0 && position.x <= minBoundX + 0.5
            let blockedRight = dx > 0 && position.x >= maxBoundX - 0.5
            let fdt = CGFloat(dt)
            if abs(dx) > Self.cursorStopDistance && !blockedLeft && !blockedRight {
                state = .chasingCursor
                let distToStop = abs(dx) - Self.cursorStopDistance
                let easeFactor = min(1.0, max(0.28, distToStop / 55.0))
                let targetVx = desiredDir * movementSpeed * 1.35 * easeFactor
                let isReversing = velocity.dx * desiredDir < -15
                let accel: CGFloat
                if isReversing {
                    accel = Self.walkDeceleration * 2.0
                } else if abs(targetVx) > abs(velocity.dx) {
                    accel = Self.chaseAcceleration
                } else {
                    accel = Self.walkDeceleration
                }
                velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: accel * fdt)
                velocity.dy = 0
                if !isReversing || abs(velocity.dx) < 35 {
                    facing = desiredDir > 0 ? .right : .left
                }
                position.x += velocity.dx * fdt
            } else if blockedLeft || blockedRight {
                facing = desiredDir > 0 ? .right : .left
                state = .idle
                velocity = .zero
            } else {
                // Smoothly coast to a gentle stop inside the polite cursor zone
                velocity.dx = moveToward(velocity.dx, target: 0, maxDelta: Self.walkDeceleration * 1.35 * fdt)
                velocity.dy = 0
                if abs(velocity.dx) < 8 {
                    velocity.dx = 0
                    state = .idle
                    facing = desiredDir > 0 ? .right : .left
                } else {
                    if abs(velocity.dx) < 25 {
                        facing = desiredDir > 0 ? .right : .left
                    }
                    position.x += velocity.dx * fdt
                }
            }

        case .roam:
            stepRoaming(dt: dt, minBoundX: minBoundX, maxBoundX: maxBoundX)
        }
    }

    private mutating func stepRoaming(dt: Double, minBoundX: CGFloat, maxBoundX: CGFloat) {
        stateTimer += dt

        if state == .walking {
            guard let targetX = walkTargetX else {
                enterIdle()
                return
            }
            let fdt = CGFloat(dt)
            let clampedTarget = min(max(targetX, minBoundX), maxBoundX)
            let dx = clampedTarget - position.x
            let distanceRemaining = abs(dx)
            let arrivalThreshold = max(3.0, abs(velocity.dx) * fdt * 1.15)

            if distanceRemaining <= arrivalThreshold {
                position.x = clampedTarget
                squashY = 0.96
                enterIdle()
            } else {
                let dir: CGFloat = dx > 0 ? 1 : -1
                facing = dir > 0 ? .right : .left
                let cruiseSpeed = movementSpeed * roamSpeedMultiplier
                // Physically grounded braking curve: v = sqrt(2 * a * d)
                let brakingSpeed = sqrt(2.0 * Self.walkDeceleration * distanceRemaining)
                let desiredSpeed = min(cruiseSpeed, max(20.0, brakingSpeed))
                let targetVx = dir * desiredSpeed
                let rate = (abs(targetVx) >= abs(velocity.dx) && velocity.dx * targetVx >= 0)
                    ? Self.walkAcceleration
                    : Self.walkDeceleration
                velocity.dx = moveToward(velocity.dx, target: targetVx, maxDelta: rate * fdt)
                velocity.dy = 0
                position.x += velocity.dx * fdt

                // If walking right up to the side of an open window on the floor, either climb its edge or leap onto its top!
                if autonomousLiving,
                   perchOnWindows,
                   windowLeapCooldown <= 0,
                   position.y <= floorY + 2,
                   let approaching = approachingWindowEdge(movingDir: dir) {
                    if nextUnitRandom() < 0.55 {
                        startClimbingWindow(approaching, fromLeftSide: dir > 0)
                    } else {
                        leapOntoWindow(approaching)
                    }
                    return
                }
            }
        } else {
            state = .idle
            velocity = .zero
            if stateTimer >= stateDuration {
                // If perched on a window, occasionally hop back down to the desktop floor
                if position.y > floorY + 2 && (idleStreak >= 2 || nextUnitRandom() < 0.30) {
                    let targetX = position.x + CGFloat(nextUnitRandom() - 0.5) * 260
                    triggerDropFromPerch(towardX: targetX)
                    return
                }

                // In autonomous living mode, occasionally hop up onto a reachable open window ledge!
                if autonomousLiving,
                   perchOnWindows,
                   windowLeapCooldown <= 0,
                   position.y <= floorY + 2,
                   let targetSurface = reachableWindowPerch(),
                   nextUnitRandom() < 0.42 {
                    leapOntoWindow(targetSurface)
                    return
                }

                // Occasionally take a nap after several idle cycles, otherwise pick a new walk target
                if idleStreak >= 4 && nextUnitRandom() < 0.25 {
                    state = .sleeping
                    sleepParticleTimer = 1.2
                    idleStreak = 0
                } else {
                    pickNewWalkTarget(minBoundX: minBoundX, maxBoundX: maxBoundX)
                }
            }
        }
    }

    /// Starts climbing vertically up the left or right edge of an open window until reaching its top title bar.
    /// If the window floats above the pet's current elevation, the pet first leaps up to latch onto the
    /// window's lower side corner (or slightly above it) and only begins climbing once touching the window.
    private mutating func startClimbingWindow(_ surface: CGRect, fromLeftSide: Bool) {
        let climbX = fromLeftSide
            ? max(screenBounds.minX, surface.minX - petSize * 0.42)
            : min(maxX, surface.maxX - petSize * 0.58)
        let landX = fromLeftSide
            ? min(maxX, surface.minX + 24)
            : max(screenBounds.minX, surface.maxX - petSize - 24)

        let latchOffset = min(44, max(16, surface.height * 0.14))
        let latchY = min(surface.maxY - 24, surface.minY + latchOffset)

        if position.y < surface.minY - 8 {
            let peakY = min(maxY, max(latchY + 26, position.y + 60))
            let riseH = max(24, peakY - position.y)
            let vy = sqrt(2.0 * Self.gravity * riseH)
            let tUp = vy / Self.gravity
            let remH = max(0, peakY - latchY)
            let tLatch = max(0.12, tUp - sqrt(2.0 * remH / Self.gravity))
            let vx = max(-420, min(420, (climbX - position.x) / tLatch))

            pendingClimbSurface = surface
            pendingClimbFromLeft = fromLeftSide
            pendingClimbLatchY = latchY
            climbingTargetY = nil
            climbingLandingX = nil
            facing = fromLeftSide ? .right : .left
            velocity = CGVector(dx: vx, dy: vy)
            state = .falling
            squashY = 1.28
            walkTargetX = nil
            idleStreak = 0
            windowLeapCooldown = 7.5
            return
        }

        pendingClimbSurface = nil
        position.x = climbX
        facing = fromLeftSide ? .right : .left
        climbingTargetY = surface.maxY
        climbingLandingX = landX
        state = .climbing
        velocity = CGVector(dx: 0, dy: movementSpeed * 0.90)
        walkTargetX = nil
        idleStreak = 0
        windowLeapCooldown = 7.5
    }

    private mutating func stepClimbing(dt: Double, events: inout [PetInteractionEvent]) {
        guard perchOnWindows,
              let targetY = climbingTargetY,
              let landX = climbingLandingX,
              perchSurfaces.contains(where: { abs($0.maxY - targetY) <= 18 })
        else {
            climbingTargetY = nil
            climbingLandingX = nil
            state = .falling
            return
        }

        let climbSpeed = max(55, movementSpeed * 0.90)
        let fdt = CGFloat(dt)
        velocity = CGVector(dx: 0, dy: climbSpeed)
        position.y += climbSpeed * fdt
        // Drive gaitPhase smoothly with vertical climbing distance so paws visibly climb!
        let stridePixels = max(60, petSize * 0.95)
        gaitPhase = (gaitPhase + Double(climbSpeed * fdt / stridePixels)).truncatingRemainder(dividingBy: 1.0)

        if position.y >= targetY {
            position.y = targetY
            position.x = min(max(landX, screenBounds.minX), maxX)
            climbingTargetY = nil
            climbingLandingX = nil
            velocity = .zero
            state = .idle
            stateTimer = 0
            stateDuration = 1.6
            squashY = 0.80
            events.append(.landed)
        }
    }

    /// Launches the pet in an exact parabolic jump arc so it clears the window's top edge and lands cleanly on it.
    private mutating func leapOntoWindow(_ surface: CGRect) {
        let minLandX = surface.minX + 20
        let maxLandX = max(minLandX, surface.maxX - petSize - 20)
        let preferredX: CGFloat
        if let occupant = otherPetPositions.first(where: { isPosition($0, perchedOn: surface) }) {
            // Land on the opposite side of a wide shelf from an already-perched pet
            preferredX = occupant.x < surface.midX ? maxLandX : minLandX
        } else {
            preferredX = (petCenter.x < surface.midX)
                ? min(maxLandX, minLandX + 45)
                : max(minLandX, maxLandX - 45)
        }
        let landingX = min(max(preferredX, minLandX), maxLandX)

        let targetTopY = surface.maxY
        let peakY = min(maxY, max(targetTopY + 65, position.y + 90))
        let riseH = max(20, peakY - position.y)
        let fallH = max(10, peakY - targetTopY)

        let vy = sqrt(2.0 * Self.gravity * riseH)
        let tUp = vy / Self.gravity
        let tDown = sqrt(2.0 * fallH / Self.gravity)
        let totalTime = max(0.25, tUp + tDown)
        let vx = max(-520, min(520, (landingX - position.x) / totalTime))

        facing = vx >= 0 ? .right : .left
        velocity = CGVector(dx: vx, dy: vy)
        state = .falling
        squashY = 1.26
        walkTargetX = nil
        idleStreak = 0
        windowLeapCooldown = 7.5
    }

    private func windowSupporting(point: CGPoint) -> CGRect? {
        var best: CGRect?
        for surface in perchSurfaces {
            let topY = surface.maxY
            guard topY > position.y + 30, topY <= maxY + 20 else { continue }
            guard point.x >= surface.minX - 40 && point.x <= surface.maxX + 40 else { continue }
            if point.y >= topY - 60 && point.y <= topY + 180 {
                if let existing = best {
                    if topY < existing.maxY { best = surface }
                } else {
                    best = surface
                }
            }
        }
        return best
    }

    private func isPosition(_ center: CGPoint, perchedOn surface: CGRect) -> Bool {
        let footY = center.y - petSize * 0.5
        return center.x >= surface.minX - 10
            && center.x <= surface.maxX + 10
            && abs(footY - surface.maxY) <= petSize * 0.65
    }

    private func isPerchCrowded(_ surface: CGRect) -> Bool {
        guard !otherPetPositions.isEmpty else { return false }
        let occupants = otherPetPositions.reduce(0) { count, center in
            count + (isPosition(center, perchedOn: surface) ? 1 : 0)
        }
        let capacity = max(1, Int(floor(surface.width / max(1, petSize * 1.35))))
        return occupants >= capacity
    }

    private func approachingWindowEdge(movingDir: CGFloat) -> CGRect? {
        let centerX = petCenter.x
        for surface in perchSurfaces {
            let topY = surface.maxY
            guard topY > floorY + 35, topY <= maxY - 12 else { continue }
            guard surface.width >= petSize * 1.15 else { continue }
            guard !isPerchCrowded(surface) else { continue }
            // Walking right toward the window's left edge
            if movingDir > 0 && centerX >= surface.minX - 110 && centerX <= surface.minX + 20 {
                return surface
            }
            // Walking left toward the window's right edge
            if movingDir < 0 && centerX >= surface.maxX - 20 && centerX <= surface.maxX + 110 {
                return surface
            }
        }
        return nil
    }

    private func reachableWindowPerch() -> CGRect? {
        let centerX = petCenter.x
        var best: CGRect?
        var bestDist: CGFloat = .greatestFiniteMagnitude
        for surface in perchSurfaces {
            let topY = surface.maxY
            guard topY > floorY + 35, topY <= maxY - 12 else { continue }
            guard surface.width >= petSize * 1.15 else { continue }
            guard !isPerchCrowded(surface) else { continue }
            if centerX >= surface.minX - 260 && centerX <= surface.maxX + 260 {
                let dist = abs(centerX - surface.midX)
                if dist < bestDist {
                    bestDist = dist
                    best = surface
                }
            }
        }
        return best
    }

    private mutating func triggerDropFromPerch(towardX targetX: CGFloat) {
        let dx = targetX - petCenter.x
        let vx = max(-240, min(240, dx * 1.1))
        facing = dx >= 0 ? .right : .left
        dropThroughTimer = 0.65
        state = .falling
        velocity = CGVector(dx: vx, dy: 170)
        squashY = 1.20
        walkTargetX = nil
        idleStreak = 0
    }

    private func activePerchSurface() -> CGRect? {
        guard perchOnWindows, dropThroughTimer <= 0 else { return nil }
        let centerX = petCenter.x
        var best: CGRect?
        for surface in perchSurfaces {
            let topY = surface.maxY
            guard topY > floorY + 8, topY <= maxY else { continue }
            guard centerX >= surface.minX + 10 && centerX <= surface.maxX - 10 else { continue }
            if abs(position.y - topY) <= 6 {
                if let existing = best {
                    if topY > existing.maxY { best = surface }
                } else {
                    best = surface
                }
            }
        }
        return best
    }

    private func highestPerchBelow(y referenceY: CGFloat) -> CGRect? {
        guard perchOnWindows, dropThroughTimer <= 0 else { return nil }
        let centerX = petCenter.x
        var best: CGRect?
        for surface in perchSurfaces {
            let topY = surface.maxY
            guard topY > floorY + 8, topY <= maxY else { continue }
            guard centerX >= surface.minX + 10 && centerX <= surface.maxX - 10 else { continue }
            if topY <= referenceY + 6 {
                if let existing = best {
                    if topY > existing.maxY { best = surface }
                } else {
                    best = surface
                }
            }
        }
        return best
    }

    private mutating func enterIdle() {
        state = .idle
        velocity = .zero
        walkTargetX = nil
        stateTimer = 0
        stateDuration = 1.5 + nextUnitRandom() * 3.5
        idleStreak += 1
    }

    private mutating func pickNewWalkTarget(minBoundX: CGFloat, maxBoundX: CGFloat) {
        let span = maxBoundX - minBoundX
        guard span > 20 else {
            enterIdle()
            return
        }
        // Pick a destination at least 80pt away when space permits; when other pets share the same elevation,
        // prefer a spot with comfortable horizontal clearance so pets naturally spread out.
        let sameLevelOthers = otherPetPositions.filter { abs($0.y - petCenter.y) <= petSize * 0.75 }
        let attempts = sameLevelOthers.isEmpty ? 1 : 4
        var bestCandidate = minBoundX + CGFloat(nextUnitRandom()) * span
        var bestClearance: CGFloat = -1

        for _ in 0..<attempts {
            var candidate = minBoundX + CGFloat(nextUnitRandom()) * span
            if abs(candidate - position.x) < min(80, span * 0.4) {
                let midX = (minBoundX + maxBoundX) * 0.5
                candidate = position.x < midX ? maxBoundX - 10 : minBoundX + 10
                candidate = min(max(candidate, minBoundX), maxBoundX)
            }
            if sameLevelOthers.isEmpty {
                bestCandidate = candidate
                break
            }
            let candidateCenterX = candidate + petSize * 0.5
            let clearance = sameLevelOthers.reduce(CGFloat.greatestFiniteMagnitude) { acc, other in
                min(acc, abs(candidateCenterX - other.x))
            }
            if clearance > bestClearance {
                bestClearance = clearance
                bestCandidate = candidate
            }
            if clearance >= petSize * 0.75 {
                break
            }
        }

        walkTargetX = bestCandidate
        // Natural pace variation: leisurely stroll (0.78×) to brisk curious trot (1.18×)
        roamSpeedMultiplier = CGFloat(0.78 + nextUnitRandom() * 0.40)
        facing = bestCandidate >= position.x ? .right : .left
        state = .walking
        stateTimer = 0
    }

    private mutating func updateMotionTelemetry(dt: Double, prevX: CGFloat, prevVx: CGFloat) {
        let fdt = CGFloat(dt)
        let deltaX = position.x - prevX
        let actualDeltaX = abs(deltaX)
        let facingSign: CGFloat = (facing == .right) ? 1.0 : -1.0

        if (state == .walking || state == .chasingCursor) && actualDeltaX > 0.0001 && (deltaX * facingSign >= 0) {
            let strideLength = max(36, petSize * (state == .chasingCursor ? 0.96 : 0.82))
            gaitPhase = (gaitPhase + Double(actualDeltaX / strideLength))
                .truncatingRemainder(dividingBy: 10_000.0)
        }

        let targetSpeedRatio = min(2.0, abs(velocity.dx) / max(1, movementSpeed))
        speedRatio += (targetSpeedRatio - speedRatio) * min(1.0, fdt * 14.0)
        if speedRatio < 0.005 { speedRatio = 0 }

        let rawAccel = (velocity.dx - prevVx) / max(0.001, fdt)
        let clampedAccel = max(-1200, min(1200, rawAccel))
        horizontalAcceleration += (clampedAccel - horizontalAcceleration) * min(1.0, fdt * 12.0)
        if abs(horizontalAcceleration) < 1.0 && abs(velocity.dx) < 0.5 {
            horizontalAcceleration = 0
        }

        let targetTurn: CGFloat = (facing == .right) ? 1.0 : -1.0
        turnProgress = moveToward(turnProgress, target: targetTurn, maxDelta: fdt * 16.0)
    }

    private func moveToward(_ current: CGFloat, target: CGFloat, maxDelta: CGFloat) -> CGFloat {
        if abs(target - current) <= maxDelta {
            return target
        }
        return current + (target > current ? maxDelta : -maxDelta)
    }

    /// Selects the best animation pose for the current engine state given the poses available in a profile.
    /// Gracefully falls back for smaller packs (4×3, 4×2, 3×2, 2×2) and single-photo pets.
    public func preferredPose(availablePoses: Set<PetPose>) -> PetPose {
        switch state {
        case .sleeping:
            return .sleeping
        case .eating:
            return .petted
        case .dragged:
            return availablePoses.contains(.dragged) ? .dragged : .jump
        case .falling:
            return .jump
        case .climbing:
            if availablePoses.contains(.climb) {
                return .climb
            }
            let walkPoses = PetPose.walkCyclePoses.filter { availablePoses.contains($0) }
            if !walkPoses.isEmpty {
                let frac = max(0, gaitPhase.truncatingRemainder(dividingBy: 1.0))
                let idx = Int(frac * Double(walkPoses.count)) % walkPoses.count
                return walkPoses[idx]
            }
            return .idle
        case .happy:
            switch happyStyle {
            case .pounce:
                return availablePoses.contains(.pounce) ? .pounce : .happy
            case .purr:
                return availablePoses.contains(.love) ? .love : .happy
            case .joyful:
                return .happy
            }
        case .walking, .chasingCursor:
            let runPoses = PetPose.runCyclePoses.filter { availablePoses.contains($0) }
            let walkPoses = PetPose.walkCyclePoses.filter { availablePoses.contains($0) }
            if state == .chasingCursor && speedRatio > 1.15 && !runPoses.isEmpty {
                let frac = max(0, gaitPhase.truncatingRemainder(dividingBy: 1.0))
                let idx = Int(frac * Double(runPoses.count)) % runPoses.count
                return runPoses[idx]
            } else if !walkPoses.isEmpty {
                let frac = max(0, gaitPhase.truncatingRemainder(dividingBy: 1.0))
                let idx = Int(frac * Double(walkPoses.count)) % walkPoses.count
                return walkPoses[idx]
            }
            return .idle
        case .idle:
            let hasIdle2 = availablePoses.contains(.idle2)
            let hasGroom = availablePoses.contains(.groom)
            let hasStretch = availablePoses.contains(.stretch)
            if hasGroom || hasStretch {
                let cycle = max(0, animationPhase.truncatingRemainder(dividingBy: 12.0))
                if cycle >= 3.0 && cycle < 4.5, hasIdle2 {
                    return .idle2
                } else if cycle >= 6.5 && cycle < 8.4, hasGroom {
                    return .groom
                } else if cycle >= 10.0 && cycle < 11.4, hasStretch {
                    return .stretch
                }
                return .idle
            } else {
                let cycle = max(0, animationPhase.truncatingRemainder(dividingBy: 5.0))
                return (cycle >= 3.2 && cycle < 4.6 && hasIdle2) ? .idle2 : .idle
            }
        }
    }

    private mutating func nextUnitRandom() -> Double {
        // xorshift64*
        rngState ^= rngState >> 12
        rngState ^= rngState << 25
        rngState ^= rngState >> 27
        let result = rngState &* 2685821657736338717
        return Double(result >> 11) / Double(1 << 53)
    }
}
