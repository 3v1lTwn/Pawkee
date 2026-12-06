import CoreGraphics
import Foundation

public enum PetToyKind: String, CaseIterable, Codable, Sendable {
    case ball
    case treat

    public var symbol: String {
        switch self {
        case .ball: return "🎾"
        case .treat: return "🦴"
        }
    }

    public var displayName: String {
        switch self {
        case .ball: return "Throw Ball"
        case .treat: return "Drop Treat"
        }
    }
}

public enum PetToyEvent: Equatable, Sendable {
    case bounced
    case expired
}

/// Deterministic 2D physics engine for interactive desktop toys (throwable bouncing ball & pet treat).
public struct PetToyEngine: Sendable {
    public let kind: PetToyKind
    public var position: CGPoint
    public var velocity: CGVector
    public var screenBounds: CGRect
    public var perchSurfaces: [CGRect] = []
    public var size: CGFloat
    public private(set) var age: Double = 0
    public let maxLifetime: Double
    public private(set) var isActive: Bool = true
    public private(set) var isDragged: Bool = false
    public private(set) var rotation: CGFloat = 0
    /// Vertical squash/stretch factor for realistic bounce compression (1.0 = neutral).
    public private(set) var squashY: CGFloat = 1.0
    public private(set) var batCount: Int = 0
    public let maxBats: Int
    /// Identifier of the pet that most recently caught/batted this toy (used for fair multi-pet rallies).
    public private(set) var lastCatcherID: UUID?

    private var catchCooldown: Double = 0
    private var samePetCooldown: Double = 0
    private var dragIdleTime: Double = 0

    public static let gravity: CGFloat = 1350
    public static let maxTossSpeed: CGFloat = 1100

    public init(
        kind: PetToyKind,
        position: CGPoint,
        velocity: CGVector,
        screenBounds: CGRect,
        size: CGFloat = 34,
        maxLifetime: Double = 22.0,
        maxBats: Int = 4
    ) {
        self.kind = kind
        self.position = position
        self.velocity = velocity
        self.screenBounds = screenBounds
        self.size = max(16, size)
        self.maxLifetime = maxLifetime
        self.maxBats = max(1, maxBats)
    }

    public var center: CGPoint {
        CGPoint(x: position.x + size / 2, y: position.y + size / 2)
    }

    public var heightAboveFloor: CGFloat {
        max(0, position.y - screenBounds.minY)
    }

    public var canBeCaughtByPet: Bool {
        isActive && !isDragged && catchCooldown <= 0
    }

    /// Returns whether `petID` can currently catch or bat the toy.
    /// In multi-pet play, the pet that just batted a ball has a slightly longer cooldown than teammates
    /// so multiple pets rally the ball back and forth fairly instead of one pet hogging every hit.
    public func canBeCaught(by petID: UUID?) -> Bool {
        guard canBeCaughtByPet else { return false }
        if let petID, let lastCatcherID, petID == lastCatcherID, samePetCooldown > 0 {
            return false
        }
        return true
    }

    public mutating func beginDrag() {
        guard isActive else { return }
        isDragged = true
        velocity = .zero
        dragIdleTime = 0
        squashY = 1.06
        batCount = 0
        lastCatcherID = nil
        samePetCooldown = 0
        age = max(0, age - 4.0)
    }

    public mutating func updateDrag(to newPosition: CGPoint, dt: Double) {
        guard isDragged else { return }
        dragIdleTime = 0
        if dt.isFinite, dt > 0.001 {
            let cdt = CGFloat(min(dt, 0.1))
            let vx = max(-Self.maxTossSpeed, min(Self.maxTossSpeed, (newPosition.x - position.x) / cdt))
            let vy = max(-Self.maxTossSpeed, min(Self.maxTossSpeed, (newPosition.y - position.y) / cdt))
            velocity = CGVector(
                dx: velocity.dx * 0.35 + vx * 0.65,
                dy: velocity.dy * 0.35 + vy * 0.65
            )
        }
        position = newPosition
        clampToBounds()
    }

    public mutating func endDrag() {
        guard isDragged else { return }
        isDragged = false
        squashY = 1.12
    }

    @discardableResult
    public mutating func step(dt rawDt: Double, horizontalAcceleration: CGFloat = 0) -> [PetToyEvent] {
        guard isActive, rawDt.isFinite, rawDt > 0 else { return [] }
        let dt = min(rawDt, 0.1)
        let fdt = CGFloat(dt)
        var events: [PetToyEvent] = []

        if catchCooldown > 0 {
            catchCooldown = max(0, catchCooldown - dt)
        }
        if samePetCooldown > 0 {
            samePetCooldown = max(0, samePetCooldown - dt)
        }
        squashY += (1.0 - squashY) * min(1.0, fdt * 14.0)

        if isDragged {
            dragIdleTime += dt
            if dragIdleTime > 0.06 {
                let decay = max(0, 1.0 - fdt * 18.0)
                velocity.dx *= decay
                velocity.dy *= decay
            }
            return events
        }

        age += dt
        if age >= maxLifetime {
            isActive = false
            events.append(.expired)
            return events
        }

        let prevY = position.y
        if horizontalAcceleration.isFinite && horizontalAcceleration != 0 {
            let nextVx = velocity.dx + horizontalAcceleration * fdt
            velocity.dx = max(-Self.maxTossSpeed, min(Self.maxTossSpeed, nextVx))
        }
        velocity.dy -= Self.gravity * fdt
        position.x += velocity.dx * fdt
        position.y += velocity.dy * fdt

        if kind == .ball {
            rotation -= (velocity.dx * fdt) / max(1, size * 0.45)
        }

        let maxX = max(screenBounds.minX, screenBounds.maxX - size)
        let maxY = max(screenBounds.minY, screenBounds.maxY - size)
        let restitution: CGFloat = (kind == .ball) ? 0.72 : 0.22
        let hasHorizontalForce = horizontalAcceleration.isFinite && abs(horizontalAcceleration) >= 1.0

        if position.x <= screenBounds.minX {
            position.x = screenBounds.minX
            let impactSpeed = abs(velocity.dx)
            if impactSpeed > 65 {
                velocity.dx = impactSpeed * restitution
                squashY = 1.16
                events.append(.bounced)
            } else {
                velocity.dx = 0
            }
        } else if position.x >= maxX {
            position.x = maxX
            let impactSpeed = abs(velocity.dx)
            if impactSpeed > 65 {
                velocity.dx = -impactSpeed * restitution
                squashY = 1.16
                events.append(.bounced)
            } else {
                velocity.dx = 0
            }
        }

        if position.y >= maxY {
            position.y = maxY
            if velocity.dy > 0 {
                velocity.dy = -velocity.dy * 0.45
                squashY = 0.80
            }
        }

        // Land / bounce on shelves and open window tops for both balls and treats
        if velocity.dy <= 0 {
            let cx = center.x
            var landedTopY: CGFloat?
            for surface in perchSurfaces {
                let topY = surface.maxY
                guard topY > screenBounds.minY + 12, topY <= maxY else { continue }
                guard cx >= surface.minX + 6 && cx <= surface.maxX - 6 else { continue }
                if prevY >= topY - 4 && position.y <= topY {
                    if let existing = landedTopY {
                        landedTopY = max(existing, topY)
                    } else {
                        landedTopY = topY
                    }
                }
            }
            if let topY = landedTopY {
                position.y = topY
                if abs(velocity.dy) > 95 {
                    velocity.dy = -velocity.dy * restitution
                    squashY = (kind == .ball) ? 0.72 : 0.86
                    events.append(.bounced)
                } else {
                    velocity.dy = 0
                    let friction: CGFloat = (kind == .ball) ? 0.95 : (hasHorizontalForce ? 0.90 : 0.72)
                    velocity.dx *= pow(friction, fdt * 60)
                    if !hasHorizontalForce && abs(velocity.dx) < 8 {
                        velocity.dx = 0
                    }
                }
                return events
            }
        }

        if position.y <= screenBounds.minY {
            position.y = screenBounds.minY
            if abs(velocity.dy) > 95 {
                velocity.dy = -velocity.dy * restitution
                squashY = (kind == .ball) ? 0.70 : 0.86
                events.append(.bounced)
            } else {
                velocity.dy = 0
                let friction: CGFloat = (kind == .ball) ? 0.94 : (hasHorizontalForce ? 0.90 : 0.72)
                velocity.dx *= pow(friction, fdt * 60)
                if !hasHorizontalForce && abs(velocity.dx) < 8 {
                    velocity.dx = 0
                }
            }
        }

        return events
    }

    /// Called when a pet reaches the toy: treats are consumed; balls get playfully batted with natural arcs!
    /// Returns `true` if the catch/bat was accepted, or `false` if blocked by cooldown/drag/inactive state.
    @discardableResult
    public mutating func handlePetCatch(petFacing: PetFacing, catcherID: UUID? = nil) -> Bool {
        guard canBeCaught(by: catcherID) else { return false }

        switch kind {
        case .treat:
            lastCatcherID = catcherID
            isActive = false
            return true
        case .ball:
            batCount += 1
            lastCatcherID = catcherID
            if batCount >= maxBats {
                isActive = false
                return true
            }
            catchCooldown = 0.25
            samePetCooldown = (catcherID != nil) ? 0.55 : 0
            squashY = 0.68

            // Bat toward open space if near a screen edge, otherwise bat in the pet's facing direction
            let nearLeft = position.x < screenBounds.minX + screenBounds.width * 0.18
            let nearRight = position.x > screenBounds.maxX - screenBounds.width * 0.18
            let dir: CGFloat
            if nearLeft {
                dir = 1
            } else if nearRight {
                dir = -1
            } else {
                dir = (petFacing == .right) ? 1 : -1
            }

            // Alternate between lively high volleys and faster forward dribbles
            let isHighVolley = (batCount % 2 == 1)
            let vx: CGFloat = dir * (isHighVolley ? 310 : 440)
            let vy: CGFloat = isHighVolley ? 520 : 340
            velocity = CGVector(dx: vx, dy: vy)
            return true
        }
    }

    private mutating func clampToBounds() {
        let maxX = max(screenBounds.minX, screenBounds.maxX - size)
        let maxY = max(screenBounds.minY, screenBounds.maxY - size)
        position.x = min(max(position.x, screenBounds.minX), maxX)
        position.y = min(max(position.y, screenBounds.minY), maxY)
    }
}
