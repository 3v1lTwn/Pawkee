import Foundation

public enum MacPetArchiveError: Error, LocalizedError, Equatable {
    case invalidArchiveData
    case unsupportedVersion(Int)
    case missingPetImage
    case cannotExportBuiltInPet

    public var errorDescription: String? {
        switch self {
        case .invalidArchiveData:
            return "The selected .macpet file is invalid or corrupted."
        case let .unsupportedVersion(version):
            return "This .macpet file uses unsupported format version \(version)."
        case .missingPetImage:
            return "This .macpet archive does not contain any pet image."
        case .cannotExportBuiltInPet:
            return "The built-in default pet does not need to be exported."
        }
    }
}

/// Shareable single-file `.macpet` character package containing a pet's name and all sliced pose PNGs.
public struct MacPetArchive: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let formatVersion: Int
    public let name: String
    public let idlePNGData: Data
    /// Pose PNG bytes keyed by `PetPose.rawValue`.
    public let poses: [String: Data]
    public let exportedAt: Date

    public init(
        formatVersion: Int = MacPetArchive.currentVersion,
        name: String,
        idlePNGData: Data,
        poses: [String: Data],
        exportedAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.name = name
        self.idlePNGData = idlePNGData
        self.poses = poses
        self.exportedAt = exportedAt
    }

    public static func exportData(for profile: PetProfile, storage: PetStorage) throws -> Data {
        guard !profile.isBuiltIn else {
            throw MacPetArchiveError.cannotExportBuiltInPet
        }
        guard let idleData = storage.loadImageData(for: profile), !idleData.isEmpty else {
            throw MacPetArchiveError.missingPetImage
        }

        var poseMap: [String: Data] = [:]
        for pose in PetPose.allCases {
            if let data = storage.loadPoseImageData(for: profile, pose: pose), !data.isEmpty {
                poseMap[pose.rawValue] = data
            }
        }

        let archive = MacPetArchive(
            name: profile.name,
            idlePNGData: idleData,
            poses: poseMap
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(archive)
    }

    public static func importData(_ data: Data, into storage: PetStorage) throws -> PetProfile {
        guard !data.isEmpty else {
            throw MacPetArchiveError.invalidArchiveData
        }

        // 1. Native MacPet / Pawkee JSON format
        if let archive = try? JSONDecoder().decode(MacPetArchive.self, from: data) {
            guard archive.formatVersion >= 1, archive.formatVersion <= currentVersion else {
                throw MacPetArchiveError.unsupportedVersion(archive.formatVersion)
            }
            guard !archive.idlePNGData.isEmpty else {
                throw MacPetArchiveError.missingPetImage
            }

            let created = try storage.addPet(
                name: archive.name,
                pngData: archive.idlePNGData,
                backgroundRemoved: true
            )

            var typedPoses: [PetPose: Data] = [:]
            var exactMatchedPoses: Set<PetPose> = []
            for key in archive.poses.keys.sorted() {
                guard let bytes = archive.poses[key], !bytes.isEmpty,
                      let pose = matchPose(key) else { continue }
                let isExact = PetPose(rawValue: key) != nil
                if isExact || !exactMatchedPoses.contains(pose) {
                    typedPoses[pose] = bytes
                    if isExact { exactMatchedPoses.insert(pose) }
                }
            }

            if typedPoses.isEmpty {
                return created
            }
            do {
                return try storage.savePosePack(for: created.id, poses: typedPoses)
            } catch {
                try? storage.deletePet(id: created.id)
                throw error
            }
        }

        // 2. WinPet (.winpet) PascalCase JSON format
        if let winPet = try? JSONDecoder().decode(WinPetArchivePayload.self, from: data),
           winPet.hasPayload {
            return try importCrossPlatform(
                name: winPet.Name ?? "My Pet",
                backgroundRemoved: winPet.BackgroundRemoved ?? true,
                baseImageBase64: winPet.BaseImageBase64,
                posesBase64: winPet.PosesBase64,
                into: storage
            )
        }

        // 3. BrowserPet (.browserpet) camelCase JSON format
        if let browserPet = try? JSONDecoder().decode(BrowserPetArchivePayload.self, from: data),
           browserPet.hasPayload {
            return try importCrossPlatform(
                name: browserPet.name ?? "My Pet",
                backgroundRemoved: browserPet.backgroundRemoved ?? true,
                baseImageBase64: browserPet.baseImageBase64,
                posesBase64: browserPet.posesBase64,
                into: storage
            )
        }

        throw MacPetArchiveError.invalidArchiveData
    }

    private struct WinPetArchivePayload: Decodable {
        let Name: String?
        let BackgroundRemoved: Bool?
        let BaseImageBase64: String?
        let PosesBase64: [String: String]?

        var hasPayload: Bool {
            BaseImageBase64 != nil || PosesBase64 != nil
        }
    }

    private struct BrowserPetArchivePayload: Decodable {
        let name: String?
        let backgroundRemoved: Bool?
        let baseImageBase64: String?
        let posesBase64: [String: String]?

        var hasPayload: Bool {
            baseImageBase64 != nil || posesBase64 != nil
        }
    }

    private static func importCrossPlatform(
        name: String,
        backgroundRemoved: Bool,
        baseImageBase64: String?,
        posesBase64: [String: String]?,
        into storage: PetStorage
    ) throws -> PetProfile {
        var typedPoses: [PetPose: Data] = [:]
        var exactMatchedPoses: Set<PetPose> = []
        if let posesBase64 {
            for key in posesBase64.keys.sorted() {
                guard let encoded = posesBase64[key],
                      let pose = matchPose(key),
                      let bytes = decodeBase64Image(encoded) else { continue }
                let isExact = PetPose(rawValue: key) != nil
                if isExact || !exactMatchedPoses.contains(pose) {
                    typedPoses[pose] = bytes
                    if isExact { exactMatchedPoses.insert(pose) }
                }
            }
        }

        let fallbackPoseData = typedPoses[.idle]
            ?? PetPose.allCases.compactMap { typedPoses[$0] }.first
        guard let baseData = decodeBase64Image(baseImageBase64) ?? fallbackPoseData,
              !baseData.isEmpty
        else {
            throw MacPetArchiveError.missingPetImage
        }

        let created = try storage.addPet(
            name: name,
            pngData: baseData,
            backgroundRemoved: backgroundRemoved
        )

        if typedPoses.isEmpty {
            return created
        }
        do {
            return try storage.savePosePack(for: created.id, poses: typedPoses)
        } catch {
            try? storage.deletePet(id: created.id)
            throw error
        }
    }

    private static func decodeBase64Image(_ raw: String?) -> Data? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let payload: String
        if let commaIndex = trimmed.firstIndex(of: ","),
           trimmed[..<commaIndex].lowercased().contains("base64") {
            payload = String(trimmed[trimmed.index(after: commaIndex)...])
        } else {
            payload = trimmed
        }

        guard let decoded = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
              !decoded.isEmpty
        else {
            return nil
        }
        return decoded
    }

    /// Case-insensitive, separator-tolerant pose matcher across MacPet, Pawkee, WinPet, and BrowserPet naming conventions.
    public static func matchPose(_ rawKey: String) -> PetPose? {
        if let exact = PetPose(rawValue: rawKey) {
            return exact
        }
        let normalized = rawKey
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }

        switch normalized {
        case "idle", "stand", "standing", "sit", "sitting":
            return .idle
        case "idle2", "idlealert", "alert", "curious":
            return .idle2
        case "groom", "grooming", "lick", "licking", "wash":
            return .groom
        case "stretch", "stretching", "yawn", "bow":
            return .stretch
        case "walk1", "walk", "walka", "walkcontacta":
            return .walk1
        case "walk2", "walkb", "walkpassinga":
            return .walk2
        case "walk3", "walkc", "walkcontactb":
            return .walk3
        case "walk4", "walkd", "walkpassingb":
            return .walk4
        case "run1", "run", "runa", "runreach", "runextended":
            return .run1
        case "run2", "runb", "rungathered":
            return .run2
        case "run3", "runc", "runcontact":
            return .run3
        case "run4", "rund", "runpushoff", "runairborne", "runleap":
            return .run4
        case "jump", "jumping", "air", "midair", "leap", "fall", "falling":
            return .jump
        case "pounce", "pouncing", "swat", "bat", "attack":
            return .pounce
        case "climb", "climbing", "wallclimb":
            return .climb
        case "dragged", "drag", "held", "dangle", "dangling", "pickedup":
            return .dragged
        case "happy", "play", "playing", "excited", "joy":
            return .happy
        case "love", "purr", "purring", "bliss", "cuddle":
            return .love
        case "petted", "eat", "eating", "treat", "pet", "petting":
            return .petted
        case "sleeping", "sleep", "nap", "napping":
            return .sleeping
        default:
            return nil
        }
    }
}
