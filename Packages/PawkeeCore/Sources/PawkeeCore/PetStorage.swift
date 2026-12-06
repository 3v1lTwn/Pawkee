import Foundation

public enum PetStorageError: Error, LocalizedError, Equatable {
    case invalidImageData
    case cannotDeleteBuiltInPet
    case petNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidImageData:
            return "The selected file could not be read as a valid image."
        case .cannotDeleteBuiltInPet:
            return "The built-in default pet cannot be deleted."
        case .petNotFound:
            return "The requested pet could not be found."
        }
    }
}

/// Manages local persistence of pet profiles, processed cutout PNGs, and user settings.
public final class PetStorage: Sendable {
    public let baseDirectory: URL
    public let imagesDirectory: URL
    public let profilesURL: URL
    public let settingsURL: URL
    public let careStatesURL: URL

    public init(baseDirectory: URL? = nil) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else if let sharedContainer = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: PawkeeWidgetSnapshot.appGroupIdentifier
        ) {
            root = sharedContainer.appendingPathComponent("Pawkee", isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            root = appSupport.appendingPathComponent("Pawkee", isDirectory: true)
        }
        self.baseDirectory = root
        self.imagesDirectory = root.appendingPathComponent("images", isDirectory: true)
        self.profilesURL = root.appendingPathComponent("profiles.json")
        self.settingsURL = root.appendingPathComponent("settings.json")
        self.careStatesURL = root.appendingPathComponent("care_states.json")
    }

    public func ensureDirectoriesExist() throws {
        try FileManager.default.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true
        )
    }

    public func loadProfiles() -> [PetProfile] {
        guard let data = try? Data(contentsOf: profilesURL),
              let decoded = try? JSONDecoder().decode([PetProfile].self, from: data)
        else {
            return PetProfile.builtInProfiles
        }

        return ensureBuiltInProfiles(in: decoded)
    }

    public func saveProfiles(_ profiles: [PetProfile]) throws {
        try ensureDirectoriesExist()
        let normalized = ensureBuiltInProfiles(in: profiles)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try data.write(to: profilesURL, options: .atomic)
    }

    private func ensureBuiltInProfiles(in profiles: [PetProfile]) -> [PetProfile] {
        var result = profiles
        var insertIndex = 0
        for builtIn in PetProfile.builtInProfiles {
            if let existingIdx = result.firstIndex(where: { $0.id == builtIn.id }) {
                insertIndex = max(insertIndex, existingIdx + 1)
            } else {
                result.insert(builtIn, at: min(insertIndex, result.count))
                insertIndex += 1
            }
        }
        return result
    }

    public func loadSettings() -> PetSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              var decoded = try? JSONDecoder().decode(PetSettings.self, from: data)
        else {
            return PetSettings()
        }
        decoded.sanitize()
        return decoded
    }

    public func saveSettings(_ settings: PetSettings) throws {
        try ensureDirectoriesExist()
        var sanitized = settings
        sanitized.sanitize()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sanitized)
        try data.write(to: settingsURL, options: .atomic)
    }

    public func loadCareState(for petID: UUID) -> PetCareState {
        let all = loadAllCareStates()
        if var existing = all[petID.uuidString] {
            existing.sanitize()
            return existing
        }
        return PetCareState()
    }

    public func saveCareState(_ state: PetCareState, for petID: UUID) throws {
        try ensureDirectoriesExist()
        var sanitized = state
        sanitized.sanitize()
        var all = loadAllCareStates()
        all[petID.uuidString] = sanitized
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(all)
        try data.write(to: careStatesURL, options: .atomic)
    }

    private func loadAllCareStates() -> [String: PetCareState] {
        guard let data = try? Data(contentsOf: careStatesURL),
              let decoded = try? JSONDecoder().decode([String: PetCareState].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    /// Saves a new custom pet profile and its PNG image bytes.
    public func addPet(
        name: String,
        pngData: Data,
        backgroundRemoved: Bool
    ) throws -> PetProfile {
        guard !pngData.isEmpty else {
            throw PetStorageError.invalidImageData
        }
        try ensureDirectoriesExist()

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "My Pet" : trimmedName
        let id = UUID()
        let fileName = "\(id.uuidString).png"
        let imageURL = imagesDirectory.appendingPathComponent(fileName)
        try pngData.write(to: imageURL, options: .atomic)

        let profile = PetProfile(
            id: id,
            name: finalName,
            imageFileName: fileName,
            poseFileNames: nil,
            createdAt: Date(),
            isBuiltIn: false,
            backgroundRemoved: backgroundRemoved
        )

        var profiles = loadProfiles()
        profiles.append(profile)
        try saveProfiles(profiles)
        return profile
    }

    /// Saves sliced animation poses for an existing custom pet.
    public func savePosePack(
        for petID: UUID,
        poses: [PetPose: Data]
    ) throws -> PetProfile {
        try ensureDirectoriesExist()
        var profiles = loadProfiles()
        guard let index = profiles.firstIndex(where: { $0.id == petID }) else {
            throw PetStorageError.petNotFound
        }

        var updatedMap = profiles[index].poseFileNames ?? [:]
        for (pose, data) in poses where !data.isEmpty {
            let fileName = "\(petID.uuidString)_\(pose.rawValue).png"
            let url = imagesDirectory.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            updatedMap[pose.rawValue] = fileName
        }

        profiles[index].poseFileNames = updatedMap.isEmpty ? nil : updatedMap
        try saveProfiles(profiles)
        return profiles[index]
    }

    public func loadImageData(for profile: PetProfile) -> Data? {
        guard let fileName = profile.imageFileName else { return nil }
        let url = imagesDirectory.appendingPathComponent(fileName)
        return try? Data(contentsOf: url)
    }

    public func loadPoseImageData(for profile: PetProfile, pose: PetPose) -> Data? {
        guard let fileName = profile.fileName(for: pose) else { return nil }
        let url = imagesDirectory.appendingPathComponent(fileName)
        return try? Data(contentsOf: url)
    }

    public func deletePet(id: UUID) throws {
        if PetProfile.builtInIDs.contains(id) {
            throw PetStorageError.cannotDeleteBuiltInPet
        }
        var profiles = loadProfiles()
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw PetStorageError.petNotFound
        }
        if profiles[index].isBuiltIn {
            throw PetStorageError.cannotDeleteBuiltInPet
        }
        let removed = profiles.remove(at: index)
        if let fileName = removed.imageFileName {
            let url = imagesDirectory.appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)
        }
        if let poseFiles = removed.poseFileNames {
            for fileName in poseFiles.values {
                let url = imagesDirectory.appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: url)
            }
        }
        try saveProfiles(profiles)
        var allCare = loadAllCareStates()
        if allCare.removeValue(forKey: id.uuidString) != nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(allCare) {
                try? data.write(to: careStatesURL, options: .atomic)
            }
        }
    }
}
