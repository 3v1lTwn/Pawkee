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
        guard !data.isEmpty,
              let archive = try? JSONDecoder().decode(MacPetArchive.self, from: data)
        else {
            throw MacPetArchiveError.invalidArchiveData
        }
        guard archive.formatVersion <= currentVersion else {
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
        for (key, bytes) in archive.poses {
            if let pose = PetPose(rawValue: key), !bytes.isEmpty {
                typedPoses[pose] = bytes
            }
        }

        if typedPoses.isEmpty {
            return created
        }
        return try storage.savePosePack(for: created.id, poses: typedPoses)
    }
}
