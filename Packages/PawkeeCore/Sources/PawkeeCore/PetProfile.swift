import Foundation

/// Discrete character animation poses sliced from a user's multi-pose sprite sheet.
public enum PetPose: String, CaseIterable, Codable, Sendable, Identifiable {
    case idle
    case idle2
    case walk1
    case walk2
    case walk3
    case walk4
    case run1
    case run2
    case jump
    case happy
    case petted
    case sleeping

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .idle: return "Idle"
        case .idle2: return "Idle Alert"
        case .walk1: return "Walk 1"
        case .walk2: return "Walk 2"
        case .walk3: return "Walk 3"
        case .walk4: return "Walk 4"
        case .run1: return "Run 1"
        case .run2: return "Run 2"
        case .jump: return "Jump / Air"
        case .happy: return "Play / Happy"
        case .petted: return "Eat / Treat"
        case .sleeping: return "Sleeping"
        }
    }

    /// Ordered walk-cycle poses (up to 4 frames for smooth quadruped/biped locomotion).
    public static let walkCyclePoses: [PetPose] = [.walk1, .walk2, .walk3, .walk4]

    /// Ordered fast-run / gallop poses (available in 4×3 Cinema sprite sheets).
    public static let runCyclePoses: [PetPose] = [.run1, .run2]
}

/// Represents a pet saved in MacPet.
public struct PetProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Primary thumbnail/base PNG file name stored in the MacPet images directory. `nil` for the built-in default pet.
    public var imageFileName: String?
    /// Sliced animation pose PNG filenames keyed by `PetPose.rawValue`.
    public var poseFileNames: [String: String]?
    public var createdAt: Date
    public var isBuiltIn: Bool
    public var backgroundRemoved: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        imageFileName: String? = nil,
        poseFileNames: [String: String]? = nil,
        createdAt: Date = Date(),
        isBuiltIn: Bool = false,
        backgroundRemoved: Bool = true
    ) {
        self.id = id
        self.name = name
        self.imageFileName = imageFileName
        self.poseFileNames = poseFileNames
        self.createdAt = createdAt
        self.isBuiltIn = isBuiltIn
        self.backgroundRemoved = backgroundRemoved
    }

    public var hasPosePack: Bool {
        guard let poseFileNames else { return false }
        return !poseFileNames.isEmpty
    }

    public func fileName(for pose: PetPose) -> String? {
        poseFileNames?[pose.rawValue]
    }

    public static let builtInDefaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let builtInBiscuitID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    public static let builtInPipID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    public static let builtInIDs: Set<UUID> = [
        builtInDefaultID,
        builtInBiscuitID,
        builtInPipID
    ]

    public static var builtInDefault: PetProfile {
        PetProfile(
            id: builtInDefaultID,
            name: "Mochi",
            imageFileName: nil,
            poseFileNames: nil,
            createdAt: Date(timeIntervalSince1970: 0),
            isBuiltIn: true,
            backgroundRemoved: true
        )
    }

    public static var builtInBiscuit: PetProfile {
        PetProfile(
            id: builtInBiscuitID,
            name: "Biscuit",
            imageFileName: nil,
            poseFileNames: nil,
            createdAt: Date(timeIntervalSince1970: 1),
            isBuiltIn: true,
            backgroundRemoved: true
        )
    }

    public static var builtInPip: PetProfile {
        PetProfile(
            id: builtInPipID,
            name: "Pip",
            imageFileName: nil,
            poseFileNames: nil,
            createdAt: Date(timeIntervalSince1970: 2),
            isBuiltIn: true,
            backgroundRemoved: true
        )
    }

    public static var builtInProfiles: [PetProfile] {
        [builtInDefault, builtInBiscuit, builtInPip]
    }
}
