import CoreGraphics
import Foundation
import ImageIO
import Observation
import PawkeeCore
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

enum PawkeeTab: Hashable {
    case playground
    case studio
    case settings
}

@MainActor
@Observable
final class PawkeeStore {
    let storage: PetStorage

    var profiles: [PetProfile] = []
    var settings: PetSettings = PetSettings()
    var careState: PetCareState = PetCareState()
    var selectedTab: PawkeeTab = .playground
    var pendingToySpawn: PetToyKind?
    var pendingToggleSleep = false
    var isImporting = false
    var statusMessage: String?
    var errorMessage: String?

    private var imageCache: [String: CGImage] = [:]
    private var anchorCache: [String: PetAccessoryAnchor] = [:]
    private var accessoryCache: [UUID: PetAccessory] = [:]
    private var fitOffsetCache: [UUID: AccessoryFitOffset] = [:]

    var wallpaperURL: URL {
        storage.baseDirectory.appendingPathComponent("wallpaper.png")
    }

    init(storage: PetStorage = PetStorage()) {
        self.storage = storage
        try? storage.ensureDirectoriesExist()
        self.profiles = storage.loadProfiles()
        self.settings = storage.loadSettings()
        if !profiles.contains(where: { $0.id == settings.selectedPetID }) {
            settings.selectedPetID = PetProfile.builtInDefaultID
            saveSettings()
        }
        let validIDs = Set(profiles.map(\.id))
        let filteredActive = settings.resolvedActivePetIDs.filter { validIDs.contains($0) }
        var needsSave = false
        if filteredActive.isEmpty || filteredActive != settings.activePetIDs {
            settings.activePetIDs = filteredActive.isEmpty ? [settings.selectedPetID] : filteredActive
            needsSave = true
        }
        if let firstActive = settings.resolvedActivePetIDs.first, !settings.resolvedActivePetIDs.contains(settings.selectedPetID) {
            settings.selectedPetID = firstActive
            needsSave = true
        }
        if needsSave {
            saveSettings()
        }
        SoundAndHapticsEngine.shared.applySettings(
            soundEnabled: settings.isSoundEffectsEnabled,
            hapticsEnabled: settings.isHapticsEnabled
        )
        loadCareStateForSelectedPet()
        refreshAccessoryCache()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
    }

    var selectedProfile: PetProfile {
        profiles.first(where: { $0.id == settings.selectedPetID }) ?? PetProfile.builtInDefault
    }

    var activeProfiles: [PetProfile] {
        let byID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        let resolved = settings.resolvedActivePetIDs.compactMap { byID[$0] }
        return resolved.isEmpty ? [selectedProfile] : resolved
    }

    func isPetActive(_ id: UUID) -> Bool {
        settings.resolvedActivePetIDs.contains(id)
    }

    func equippedAccessory(for petID: UUID) -> PetAccessory {
        if petID == settings.selectedPetID {
            return careState.equippedAccessory
        }
        return accessoryCache[petID] ?? .none
    }

    func accessoryFitOffset(for petID: UUID) -> AccessoryFitOffset {
        if petID == settings.selectedPetID {
            return careState.accessoryFitOffset
        }
        return fitOffsetCache[petID] ?? .zero
    }

    func accessoryAnchor(for profile: PetProfile, pose: PetPose, image: CGImage) -> PetAccessoryAnchor {
        let key = "\(profile.id.uuidString)|\(pose.rawValue)|\(image.width)x\(image.height)"
        if let cached = anchorCache[key] {
            return cached
        }
        let detected = PetAccessoryAnchors.detect(
            in: image,
            isSideProfileFacingRight: profile.hasPosePack,
            pose: profile.hasPosePack ? pose : nil
        )
        anchorCache[key] = detected
        return detected
    }

    private func refreshAccessoryCache() {
        var next: [UUID: PetAccessory] = [:]
        var nextOffsets: [UUID: AccessoryFitOffset] = [:]
        for id in settings.resolvedActivePetIDs {
            if id == settings.selectedPetID {
                next[id] = careState.equippedAccessory
                nextOffsets[id] = careState.accessoryFitOffset
            } else {
                let loaded = storage.loadCareState(for: id)
                next[id] = loaded.equippedAccessory
                nextOffsets[id] = loaded.accessoryFitOffset
            }
        }
        accessoryCache = next
        fitOffsetCache = nextOffsets
    }

    func saveSettings() {
        try? storage.saveSettings(settings)
        settings = storage.loadSettings()
        SoundAndHapticsEngine.shared.applySettings(
            soundEnabled: settings.isSoundEffectsEnabled,
            hapticsEnabled: settings.isHapticsEnabled
        )
    }

    func loadCareStateForSelectedPet() {
        var loaded = storage.loadCareState(for: settings.selectedPetID)
        let now = Date()
        loaded.applyTimeDecay(since: loaded.effectiveDecayAnchor, now: now)
        careState = loaded
        try? storage.saveCareState(careState, for: settings.selectedPetID)
    }

    func refreshCareStateForElapsedTime(now: Date = Date()) {
        careState.applyTimeDecay(since: careState.effectiveDecayAnchor, now: now)
        saveCareState()
    }

    func saveCareState() {
        try? storage.saveCareState(careState, for: settings.selectedPetID)
    }

    func recordPetted() {
        careState.recordPetted()
        saveCareState()
    }

    func recordTreatEaten() {
        careState.recordTreatEaten()
        saveCareState()
    }

    func recordBallCaught() {
        careState.recordBallCaught()
        saveCareState()
    }

    func recordBubblePopped() {
        careState.recordBubblePopped()
        saveCareState()
    }

    func recordLaserPounced() {
        careState.recordLaserPounced()
        saveCareState()
    }

    func recordNap(seconds: TimeInterval) {
        careState.recordNap(seconds: seconds)
        saveCareState()
    }

    @discardableResult
    func equipAccessory(_ accessory: PetAccessory) -> Bool {
        guard careState.equipAccessory(accessory) else { return false }
        accessoryCache[settings.selectedPetID] = accessory
        saveCareState()
        return true
    }

    func updateAccessoryFitOffset(_ offset: AccessoryFitOffset) {
        var sanitized = offset
        sanitized.sanitize()
        careState.accessoryFitOffset = sanitized
        fitOffsetCache[settings.selectedPetID] = sanitized
        saveCareState()
    }

    func toggleActivePet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        var active = settings.resolvedActivePetIDs
        if let idx = active.firstIndex(of: id) {
            guard active.count > 1 else { return }
            active.remove(at: idx)
            settings.activePetIDs = active
            if settings.selectedPetID == id {
                settings.selectedPetID = active.first ?? PetProfile.builtInDefaultID
            }
        } else {
            guard active.count < PetSettings.maxActivePets else { return }
            active.append(id)
            settings.activePetIDs = active
            settings.selectedPetID = id
        }
        saveSettings()
        loadCareStateForSelectedPet()
        refreshAccessoryCache()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
        let profile = selectedProfile
        Task { @MainActor in
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
        }
    }

    func selectPet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        settings.selectedPetID = id
        var active = settings.resolvedActivePetIDs
        if !active.contains(id) {
            if active.count < PetSettings.maxActivePets {
                active.append(id)
            } else {
                active[active.count - 1] = id
            }
            settings.activePetIDs = active
        }
        saveSettings()
        loadCareStateForSelectedPet()
        refreshAccessoryCache()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
        let profile = selectedProfile
        Task { @MainActor in
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
        }
    }

    func renamePet(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !PetProfile.builtInIDs.contains(id) else { return }
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = trimmed
        do {
            try storage.saveProfiles(profiles)
            profiles = storage.loadProfiles()
            if settings.selectedPetID == id {
                syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
                let profile = selectedProfile
                Task { @MainActor in
                    await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deletePet(_ id: UUID) {
        do {
            try storage.deletePet(id: id)
            profiles = storage.loadProfiles()
            var active = settings.resolvedActivePetIDs.filter { $0 != id }
            if active.isEmpty {
                active = [PetProfile.builtInDefaultID]
            }
            settings.activePetIDs = active
            if settings.selectedPetID == id {
                settings.selectedPetID = active.first ?? PetProfile.builtInDefaultID
            }
            saveSettings()
            loadCareStateForSelectedPet()
            refreshAccessoryCache()
            imageCache.removeAll()
            anchorCache.removeAll()
            syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
            let profile = selectedProfile
            Task { @MainActor in
                await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cgImage(for profile: PetProfile, pose: PetPose) -> CGImage? {
        guard !profile.isBuiltIn else { return nil }
        if let fileName = profile.fileName(for: pose) {
            if let cached = imageCache[fileName] { return cached }
            if let data = storage.loadPoseImageData(for: profile, pose: pose),
               let src = CGImageSourceCreateWithData(data as CFData, nil),
               let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                imageCache[fileName] = img
                return img
            }
        }
        // Single-photo pets have no poseFileNames; also fall back for missing .idle pose.
        if (!profile.hasPosePack || pose == .idle), let baseFileName = profile.imageFileName {
            if let cached = imageCache[baseFileName] { return cached }
            if let data = storage.loadImageData(for: profile),
               let src = CGImageSourceCreateWithData(data as CFData, nil),
               let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                imageCache[baseFileName] = img
                return img
            }
        }
        return nil
    }

    func importSinglePhoto(data: Data, name: String) async {
        isImporting = true
        errorMessage = nil
        statusMessage = "Removing background on-device with Apple Vision..."
        defer { isImporting = false }

        do {
            let processed = try await Task.detached(priority: .userInitiated) {
                try PetImageProcessor().process(imageData: data, removeBackground: true)
            }.value

            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmedName.isEmpty ? "My Pet" : trimmedName
            let profile = try storage.addPet(
                name: finalName,
                pngData: processed.pngData,
                backgroundRemoved: processed.backgroundRemoved
            )
            profiles = storage.loadProfiles()
            imageCache.removeAll()
            anchorCache.removeAll()
            selectPet(profile.id)
            statusMessage = "Imported \"\(profile.name)\" from photo!"
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    func importSpriteSheet(data: Data, name: String, layout: SpriteSheetLayout = .grid4x3) async {
        isImporting = true
        errorMessage = nil
        statusMessage = "Slicing \(layout.posesInOrder.count) poses on-device with Apple Vision..."
        defer { isImporting = false }

        do {
            let sliced = try await Task.detached(priority: .userInitiated) {
                try SpriteSheetSlicer().slice(imageData: data, layout: layout)
            }.value

            guard !sliced.poses.isEmpty else {
                throw PetStorageError.invalidImageData
            }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmedName.isEmpty ? "My Pet" : trimmedName
            let created = try storage.addPet(name: finalName, pngData: sliced.idlePNGData, backgroundRemoved: true)
            let profile = try storage.savePosePack(for: created.id, poses: sliced.poses)
            profiles = storage.loadProfiles()
            imageCache.removeAll()
            anchorCache.removeAll()
            selectPet(profile.id)
            statusMessage = "Imported \"\(profile.name)\" with \(sliced.poses.count) animated poses!"
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    func importArchive(data: Data) async {
        isImporting = true
        errorMessage = nil
        defer { isImporting = false }

        do {
            let profile = try MacPetArchive.importData(data, into: storage)
            profiles = storage.loadProfiles()
            imageCache.removeAll()
            anchorCache.removeAll()
            selectPet(profile.id)
            statusMessage = "Imported \"\(profile.name)\" archive!"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportArchiveData(for profile: PetProfile) -> Data? {
        try? MacPetArchive.exportData(for: profile, storage: storage)
    }

    func exportArchiveURL(for profile: PetProfile) -> URL? {
        guard let data = exportArchiveData(for: profile) else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let safeName = profile.name
            .components(separatedBy: allowed.inverted)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (safeName.isEmpty ? "PawkeePet" : safeName) + ".pawkee"
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PawkeeExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    func syncWidgetSnapshot(status: String, emoji: String, reloadWidgets: Bool = false) {
        let p = selectedProfile
        let snapshot = PawkeeWidgetSnapshot(
            petName: p.name,
            statusText: status,
            emoji: emoji,
            idlePoseFileName: p.fileName(for: .idle) ?? p.imageFileName,
            updatedAt: Date()
        )
        PawkeeWidgetSnapshot.save(snapshot)
        if reloadWidgets {
            reloadWidgetTimelines()
        }
    }

    func reloadWidgetTimelines() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
