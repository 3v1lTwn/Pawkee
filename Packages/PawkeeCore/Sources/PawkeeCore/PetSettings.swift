import Foundation

public enum PetBehaviorMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case roam
    case followMouse
    case stayPut

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .roam:
            return "Roam Freely"
        case .followMouse:
            return "Follow Mouse"
        case .stayPut:
            return "Stay Put"
        }
    }
}

public struct PetSettings: Codable, Equatable, Sendable {
    public var selectedPetID: UUID
    /// Multiple active pets shown on desktop simultaneously (defaults to `[selectedPetID]`).
    public var activePetIDs: [UUID]?
    /// Rendered square dimension of the pet in points (clamped 64...280).
    public var petSize: Double
    /// Base horizontal walking speed in points per second (clamped 30...300).
    public var movementSpeed: Double
    public var behaviorMode: PetBehaviorMode
    public var autoRemoveBackground: Bool
    public var showParticles: Bool
    public var isVisible: Bool
    /// Allow pets to land and walk on top of open application windows.
    public var perchOnWindows: Bool?
    /// Autonomous living mode: pets occasionally hop onto open windows and pull out a ball to play on their own.
    public var autonomousLivingMode: Bool?
    /// Trigger subtle MacBook trackpad haptics on petting, clicking, and landing.
    public var enableHaptics: Bool?
    /// Play subtle offline procedural sound effects (hop, bounce, crunch, pop, purr chime).
    public var soundEffectsEnabled: Bool?
    /// Enable CoreMotion tilt gravity & shake-to-play physics on iOS.
    public var motionPhysicsEnabled: Bool?

    public static let minPetSize: Double = 64
    public static let maxPetSize: Double = 280
    public static let minSpeed: Double = 30
    public static let maxSpeed: Double = 300
    public static let maxActivePets: Int = 3

    public init(
        selectedPetID: UUID = PetProfile.builtInDefaultID,
        activePetIDs: [UUID]? = nil,
        petSize: Double = 140,
        movementSpeed: Double = 150,
        behaviorMode: PetBehaviorMode = .roam,
        autoRemoveBackground: Bool = true,
        showParticles: Bool = true,
        isVisible: Bool = true,
        perchOnWindows: Bool = true,
        autonomousLivingMode: Bool = true,
        enableHaptics: Bool = true,
        soundEffectsEnabled: Bool = true,
        motionPhysicsEnabled: Bool = true
    ) {
        self.selectedPetID = selectedPetID
        self.activePetIDs = Self.normalizeActivePetIDs(activePetIDs, fallback: selectedPetID)
        self.petSize = Self.clamp(petSize, min: Self.minPetSize, max: Self.maxPetSize)
        self.movementSpeed = Self.clamp(movementSpeed, min: Self.minSpeed, max: Self.maxSpeed)
        self.behaviorMode = behaviorMode
        self.autoRemoveBackground = autoRemoveBackground
        self.showParticles = showParticles
        self.isVisible = isVisible
        self.perchOnWindows = perchOnWindows
        self.autonomousLivingMode = autonomousLivingMode
        self.enableHaptics = enableHaptics
        self.soundEffectsEnabled = soundEffectsEnabled
        self.motionPhysicsEnabled = motionPhysicsEnabled
    }

    /// Resolved list of active pet IDs on desktop (always at least 1, capped at `maxActivePets`).
    public var resolvedActivePetIDs: [UUID] {
        Self.normalizeActivePetIDs(activePetIDs, fallback: selectedPetID)
    }

    public var isPerchOnWindowsEnabled: Bool {
        get { perchOnWindows ?? true }
        set { perchOnWindows = newValue }
    }

    public var isAutonomousLivingEnabled: Bool {
        get { autonomousLivingMode ?? true }
        set { autonomousLivingMode = newValue }
    }

    public var isHapticsEnabled: Bool {
        get { enableHaptics ?? true }
        set { enableHaptics = newValue }
    }

    public var isSoundEffectsEnabled: Bool {
        get { soundEffectsEnabled ?? true }
        set { soundEffectsEnabled = newValue }
    }

    public var isMotionPhysicsEnabled: Bool {
        get { motionPhysicsEnabled ?? true }
        set { motionPhysicsEnabled = newValue }
    }

    public mutating func sanitize() {
        petSize = Self.clamp(petSize, min: Self.minPetSize, max: Self.maxPetSize)
        movementSpeed = Self.clamp(movementSpeed, min: Self.minSpeed, max: Self.maxSpeed)
        activePetIDs = Self.normalizeActivePetIDs(activePetIDs, fallback: selectedPetID)
        if perchOnWindows == nil {
            perchOnWindows = true
        }
        if autonomousLivingMode == nil {
            autonomousLivingMode = true
        }
        if enableHaptics == nil {
            enableHaptics = true
        }
        if soundEffectsEnabled == nil {
            soundEffectsEnabled = true
        }
        if motionPhysicsEnabled == nil {
            motionPhysicsEnabled = true
        }
    }

    private static func normalizeActivePetIDs(_ ids: [UUID]?, fallback: UUID) -> [UUID] {
        guard let ids, !ids.isEmpty else {
            return [fallback]
        }
        var seen = Set<UUID>()
        var result: [UUID] = []
        for id in ids {
            if seen.insert(id).inserted {
                result.append(id)
                if result.count >= maxActivePets {
                    break
                }
            }
        }
        return result.isEmpty ? [fallback] : result
    }

    private static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        guard value.isFinite else { return lower }
        return Swift.min(Swift.max(value, lower), upper)
    }
}
