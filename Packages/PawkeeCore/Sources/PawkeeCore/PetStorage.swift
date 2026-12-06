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

    private let ioLock = NSLock()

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

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        ioLock.lock()
        defer { ioLock.unlock() }
        return try body()
    }

    public func ensureDirectoriesExist() throws {
        try withLock {
            try ensureDirectoriesExistLocked()
        }
    }

    private func ensureDirectoriesExistLocked() throws {
        try FileManager.default.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true
        )
    }

    public func loadProfiles() -> [PetProfile] {
        withLock {
            loadProfilesLocked()
        }
    }

    private func loadProfilesLocked() -> [PetProfile] {
        guard let data = try? Data(contentsOf: profilesURL),
              let decoded = try? JSONDecoder().decode([PetProfile].self, from: data)
        else {
            return PetProfile.builtInProfiles
        }

        return ensureBuiltInProfiles(in: decoded)
    }

    public func saveProfiles(_ profiles: [PetProfile]) throws {
        try withLock {
            try saveProfilesLocked(profiles)
        }
    }

    private func saveProfilesLocked(_ profiles: [PetProfile]) throws {
        try ensureDirectoriesExistLocked()
        let normalized = ensureBuiltInProfiles(in: profiles)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try data.write(to: profilesURL, options: .atomic)
    }

    private func ensureBuiltInProfiles(in profiles: [PetProfile]) -> [PetProfile] {
        var seen = Set<UUID>()
        var result: [PetProfile] = []
        result.reserveCapacity(profiles.count + PetProfile.builtInProfiles.count)
        for profile in profiles {
            if seen.insert(profile.id).inserted {
                result.append(profile)
            }
        }
        var insertIndex = 0
        for builtIn in PetProfile.builtInProfiles {
            if let existingIdx = result.firstIndex(where: { $0.id == builtIn.id }) {
                result[existingIdx].isBuiltIn = true
                insertIndex = max(insertIndex, existingIdx + 1)
            } else {
                result.insert(builtIn, at: min(insertIndex, result.count))
                insertIndex += 1
            }
        }
        return result
    }

    public func loadSettings() -> PetSettings {
        withLock {
            loadSettingsLocked()
        }
    }

    private func loadSettingsLocked() -> PetSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              var decoded = try? JSONDecoder().decode(PetSettings.self, from: data)
        else {
            return PetSettings()
        }
        decoded.sanitize()
        return decoded
    }

    public func saveSettings(_ settings: PetSettings) throws {
        try withLock {
            try saveSettingsLocked(settings)
        }
    }

    private func saveSettingsLocked(_ settings: PetSettings) throws {
        try ensureDirectoriesExistLocked()
        var sanitized = settings
        sanitized.sanitize()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sanitized)
        try data.write(to: settingsURL, options: .atomic)
    }

    public func loadCareState(for petID: UUID) -> PetCareState {
        withLock {
            let all = loadAllRawCareStatesLocked()
            if var existing = all[petID.uuidString] {
                existing.sanitize()
                return existing
            }
            return PetCareState()
        }
    }

    /// Loads all persisted care states in a single disk read, keyed by pet UUID.
    public func loadAllCareStates() -> [UUID: PetCareState] {
        withLock {
            let raw = loadAllRawCareStatesLocked()
            var result: [UUID: PetCareState] = [:]
            result.reserveCapacity(raw.count)
            for (key, value) in raw {
                guard let id = UUID(uuidString: key) else { continue }
                var sanitized = value
                sanitized.sanitize()
                result[id] = sanitized
            }
            return result
        }
    }

    /// Loads care states for a batch of pet IDs in a single disk read, filling defaults for any unsaved pet.
    public func loadCareStates(for petIDs: [UUID]) -> [UUID: PetCareState] {
        withLock {
            let raw = loadAllRawCareStatesLocked()
            var result: [UUID: PetCareState] = [:]
            result.reserveCapacity(petIDs.count)
            for id in petIDs {
                if var existing = raw[id.uuidString] {
                    existing.sanitize()
                    result[id] = existing
                } else {
                    result[id] = PetCareState()
                }
            }
            return result
        }
    }

    public func saveCareState(_ state: PetCareState, for petID: UUID) throws {
        try withLock {
            try ensureDirectoriesExistLocked()
            var sanitized = state
            sanitized.sanitize()
            var all = loadAllRawCareStatesLocked()
            all[petID.uuidString] = sanitized
            try saveAllRawCareStatesLocked(all)
        }
    }

    /// Merges and saves care states for multiple pets in a single atomic disk write.
    public func saveCareStates(_ states: [UUID: PetCareState]) throws {
        guard !states.isEmpty else { return }
        try withLock {
            try ensureDirectoriesExistLocked()
            var all = loadAllRawCareStatesLocked()
            for (id, state) in states {
                var sanitized = state
                sanitized.sanitize()
                all[id.uuidString] = sanitized
            }
            try saveAllRawCareStatesLocked(all)
        }
    }

    private func loadAllRawCareStatesLocked() -> [String: PetCareState] {
        guard let data = try? Data(contentsOf: careStatesURL),
              let decoded = try? JSONDecoder().decode([String: PetCareState].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    private func saveAllRawCareStatesLocked(_ all: [String: PetCareState]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(all)
        try data.write(to: careStatesURL, options: .atomic)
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
        return try withLock {
            try ensureDirectoriesExistLocked()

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

            var profiles = loadProfilesLocked()
            profiles.append(profile)
            do {
                try saveProfilesLocked(profiles)
            } catch {
                try? FileManager.default.removeItem(at: imageURL)
                throw error
            }
            return profile
        }
    }

    /// Saves sliced animation poses for an existing custom pet.
    public func savePosePack(
        for petID: UUID,
        poses: [PetPose: Data]
    ) throws -> PetProfile {
        try withLock {
            try ensureDirectoriesExistLocked()
            var profiles = loadProfilesLocked()
            guard let index = profiles.firstIndex(where: { $0.id == petID }) else {
                throw PetStorageError.petNotFound
            }

            let previousFiles = Set((profiles[index].poseFileNames ?? [:]).values)
            var updatedMap = profiles[index].poseFileNames ?? [:]
            var newlyWrittenURLs: [URL] = []

            do {
                for (pose, data) in poses where !data.isEmpty {
                    let fileName = "\(petID.uuidString)_\(pose.rawValue).png"
                    let url = imagesDirectory.appendingPathComponent(fileName)
                    try data.write(to: url, options: .atomic)
                    if !previousFiles.contains(fileName) {
                        newlyWrittenURLs.append(url)
                    }
                    updatedMap[pose.rawValue] = fileName
                }

                profiles[index].poseFileNames = updatedMap.isEmpty ? nil : updatedMap
                try saveProfilesLocked(profiles)
                return profiles[index]
            } catch {
                for url in newlyWrittenURLs {
                    try? FileManager.default.removeItem(at: url)
                }
                throw error
            }
        }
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
        try withLock {
            var profiles = loadProfilesLocked()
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
            // Also sweep any stray files matching this pet's UUID prefix in imagesDirectory
            let prefix = "\(id.uuidString)_"
            let baseName = "\(id.uuidString).png"
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path) {
                for name in contents where name == baseName || name.hasPrefix(prefix) {
                    try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(name))
                }
            }

            try saveProfilesLocked(profiles)

            var allCare = loadAllRawCareStatesLocked()
            if allCare.removeValue(forKey: id.uuidString) != nil {
                try? saveAllRawCareStatesLocked(allCare)
            }

            // Keep settings.json consistent so deleted IDs never remain active or selected
            if FileManager.default.fileExists(atPath: settingsURL.path) {
                var settings = loadSettingsLocked()
                let referencesDeleted = settings.selectedPetID == id
                    || settings.resolvedActivePetIDs.contains(id)
                if referencesDeleted {
                    settings.removePet(id)
                    try? saveSettingsLocked(settings)
                }
            }
        }
    }

    /// Removes orphaned image files in `imagesDirectory` and stale entries in `care_states.json`
    /// that no longer belong to any saved profile. Returns the total number of cleaned items.
    @discardableResult
    public func cleanupOrphanFiles() -> Int {
        withLock {
            // Do not delete anything if profiles.json exists but is unreadable/corrupted.
            if FileManager.default.fileExists(atPath: profilesURL.path) {
                guard let data = try? Data(contentsOf: profilesURL),
                      (try? JSONDecoder().decode([PetProfile].self, from: data)) != nil
                else {
                    return 0
                }
            }

            let profiles = loadProfilesLocked()
            let validIDs = Set(profiles.map(\.id))
            var referencedFiles = Set<String>()
            for profile in profiles {
                if let base = profile.imageFileName {
                    referencedFiles.insert(base)
                }
                if let poses = profile.poseFileNames {
                    for file in poses.values {
                        referencedFiles.insert(file)
                    }
                }
            }

            var removedCount = 0
            if let files = try? FileManager.default.contentsOfDirectory(
                at: imagesDirectory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for fileURL in files {
                    let isRegular = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                    guard isRegular else { continue }
                    if !referencedFiles.contains(fileURL.lastPathComponent) {
                        if (try? FileManager.default.removeItem(at: fileURL)) != nil {
                            removedCount += 1
                        }
                    }
                }
            }

            var allCare = loadAllRawCareStatesLocked()
            let staleKeys = allCare.keys.filter { key in
                guard let id = UUID(uuidString: key) else { return true }
                return !validIDs.contains(id)
            }
            if !staleKeys.isEmpty {
                for key in staleKeys {
                    allCare.removeValue(forKey: key)
                    removedCount += 1
                }
                try? saveAllRawCareStatesLocked(allCare)
            }

            return removedCount
        }
    }
}
