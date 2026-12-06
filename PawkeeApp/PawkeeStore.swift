import CoreGraphics
import Foundation
import ImageIO
import Observation
import PawkeeCore
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif
#if os(iOS)
import UIKit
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
    var careStates: [UUID: PetCareState] = [:]
    var selectedTab: PawkeeTab = .playground
    var pendingToySpawn: PetToyKind?
    var pendingToggleSleep = false
    var isImporting = false
    var statusMessage: String?
    var errorMessage: String?

    // All rendering/lookup caches MUST be @ObservationIgnored so 60fps Canvas reads
    // and lazy cache fills never trigger SwiftUI Observation invalidations.
    @ObservationIgnored private var imageCache: [String: CGImage] = [:]
    @ObservationIgnored private var imageCacheOrder: [String] = []
    @ObservationIgnored private var thumbnailCache: [String: CGImage] = [:]
    @ObservationIgnored private var thumbnailCacheOrder: [String] = []
    @ObservationIgnored private var anchorCache: [String: PetAccessoryAnchor] = [:]
    @ObservationIgnored private var anchorCacheOrder: [String] = []
    @ObservationIgnored private var availablePosesCache: [UUID: Set<PetPose>] = [:]
    @ObservationIgnored private var memoryWarningTask: Task<Void, Never>?

    private static let maxImageCacheEntries = 64
    private static let maxThumbnailCacheEntries = 48
    private static let maxAnchorCacheEntries = 128

    var wallpaperURL: URL {
        storage.baseDirectory.appendingPathComponent("wallpaper.png")
    }

    /// Care state for the currently selected (primary) pet.
    var careState: PetCareState {
        careState(for: settings.selectedPetID)
    }

    init(storage: PetStorage = PetStorage()) {
        self.storage = storage
        try? storage.ensureDirectoriesExist()
        self.profiles = storage.loadProfiles()
        self.settings = storage.loadSettings()
        let validIDs = Set(profiles.map(\.id))
        let beforeReconcile = settings
        settings.reconcile(validPetIDs: validIDs)
        if settings != beforeReconcile {
            saveSettings()
        }
        SoundAndHapticsEngine.shared.applySettings(
            soundEnabled: settings.isSoundEffectsEnabled,
            hapticsEnabled: settings.isHapticsEnabled
        )
        loadCareStatesForActivePets()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
        #if os(iOS)
        memoryWarningTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) {
                self?.handleMemoryWarning()
            }
        }
        #endif
    }

    deinit {
        memoryWarningTask?.cancel()
    }

    var selectedProfile: PetProfile {
        profiles.first(where: { $0.id == settings.selectedPetID }) ?? PetProfile.builtInDefault
    }

    var activeProfiles: [PetProfile] {
        let activeIDs = settings.resolvedActivePetIDs
        var resolved: [PetProfile] = []
        resolved.reserveCapacity(activeIDs.count)
        for id in activeIDs {
            if let match = profiles.first(where: { $0.id == id }) {
                resolved.append(match)
            }
        }
        return resolved.isEmpty ? [selectedProfile] : resolved
    }

    func isPetActive(_ id: UUID) -> Bool {
        settings.resolvedActivePetIDs.contains(id)
    }

    func careState(for petID: UUID) -> PetCareState {
        careStates[petID] ?? PetCareState()
    }

    func equippedAccessory(for petID: UUID) -> PetAccessory {
        careStates[petID]?.equippedAccessory ?? .none
    }

    func accessoryFitOffset(for petID: UUID) -> AccessoryFitOffset {
        careStates[petID]?.accessoryFitOffset ?? .zero
    }

    func availablePoses(for profile: PetProfile) -> Set<PetPose> {
        if let cached = availablePosesCache[profile.id] {
            return cached
        }
        let poses = Set(PetPose.allCases.filter { profile.fileName(for: $0) != nil })
        availablePosesCache[profile.id] = poses
        return poses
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
        cacheAnchor(detected, forKey: key)
        return detected
    }

    func saveSettings() {
        try? storage.saveSettings(settings)
        settings = storage.loadSettings()
        SoundAndHapticsEngine.shared.applySettings(
            soundEnabled: settings.isSoundEffectsEnabled,
            hapticsEnabled: settings.isHapticsEnabled
        )
    }

    func loadCareStatesForActivePets(now: Date = Date()) {
        var idsToLoad = settings.resolvedActivePetIDs
        if !idsToLoad.contains(settings.selectedPetID) {
            idsToLoad.append(settings.selectedPetID)
        }
        let missingIDs = idsToLoad.filter { careStates[$0] == nil }
        let loadedFromDisk = missingIDs.isEmpty ? [:] : storage.loadCareStates(for: missingIDs)

        var nextStates: [UUID: PetCareState] = [:]
        nextStates.reserveCapacity(idsToLoad.count)
        for id in idsToLoad {
            var state = careStates[id] ?? loadedFromDisk[id] ?? PetCareState()
            state.applyTimeDecay(since: state.effectiveDecayAnchor, now: now)
            nextStates[id] = state
        }
        careStates = nextStates
        try? storage.saveCareStates(nextStates)
    }

    func refreshCareStateForElapsedTime(now: Date = Date()) {
        var idsToRefresh = settings.resolvedActivePetIDs
        if !idsToRefresh.contains(settings.selectedPetID) {
            idsToRefresh.append(settings.selectedPetID)
        }
        let missingIDs = idsToRefresh.filter { careStates[$0] == nil }
        let loadedFromDisk = missingIDs.isEmpty ? [:] : storage.loadCareStates(for: missingIDs)

        var updated: [UUID: PetCareState] = [:]
        updated.reserveCapacity(idsToRefresh.count)
        for id in idsToRefresh {
            var state = careStates[id] ?? loadedFromDisk[id] ?? PetCareState()
            state.applyTimeDecay(since: state.effectiveDecayAnchor, now: now)
            careStates[id] = state
            updated[id] = state
        }
        try? storage.saveCareStates(updated)
    }

    private func mutateCareState(for petID: UUID?, _ mutation: (inout PetCareState) -> Void) {
        let resolvedID = petID ?? settings.selectedPetID
        var state = careStates[resolvedID] ?? storage.loadCareState(for: resolvedID)
        mutation(&state)
        careStates[resolvedID] = state
        try? storage.saveCareState(state, for: resolvedID)
    }

    func recordPetted(for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordPetted() }
    }

    func recordTreatEaten(for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordTreatEaten() }
    }

    func recordBallCaught(for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordBallCaught() }
    }

    func recordBubblePopped(for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordBubblePopped() }
    }

    func recordLaserPounced(for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordLaserPounced() }
    }

    func recordNap(seconds: TimeInterval, for petID: UUID? = nil) {
        mutateCareState(for: petID) { $0.recordNap(seconds: seconds) }
    }

    @discardableResult
    func equipAccessory(_ accessory: PetAccessory, for petID: UUID? = nil) -> Bool {
        let resolvedID = petID ?? settings.selectedPetID
        var state = careStates[resolvedID] ?? storage.loadCareState(for: resolvedID)
        guard state.equipAccessory(accessory) else { return false }
        careStates[resolvedID] = state
        try? storage.saveCareState(state, for: resolvedID)
        return true
    }

    func updateAccessoryFitOffset(_ offset: AccessoryFitOffset, for petID: UUID? = nil) {
        var sanitized = offset
        sanitized.sanitize()
        mutateCareState(for: petID) { $0.accessoryFitOffset = sanitized }
    }

    func setPrimaryPet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }), isPetActive(id) else { return }
        guard settings.selectedPetID != id else { return }
        settings.selectedPetID = id
        saveSettings()
        loadCareStatesForActivePets()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
        let profile = selectedProfile
        Task { @MainActor in
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
        }
    }

    func toggleActivePet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        guard settings.toggleActivePet(id) else { return }
        saveSettings()
        loadCareStatesForActivePets()
        trimInactiveImageCaches()
        syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
        let profile = selectedProfile
        Task { @MainActor in
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
        }
    }

    func selectPet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        settings.selectPet(id)
        saveSettings()
        loadCareStatesForActivePets()
        trimInactiveImageCaches()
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
        let deletedProfile = profiles.first(where: { $0.id == id })
        do {
            try storage.deletePet(id: id)
            profiles = storage.loadProfiles()
            if let deletedProfile {
                evictCaches(for: deletedProfile)
            } else {
                availablePosesCache.removeValue(forKey: id)
                careStates.removeValue(forKey: id)
            }
            settings.removePet(id)
            settings.reconcile(validPetIDs: Set(profiles.map(\.id)))
            saveSettings()
            loadCareStatesForActivePets()
            trimInactiveImageCaches()
            syncWidgetSnapshot(status: careState.moodLabel, emoji: "🐾", reloadWidgets: true)
            let profile = selectedProfile
            Task { @MainActor in
                await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Downsampled thumbnail for Studio pet lists so 20+ saved pets stay lightweight in memory.
    func thumbnailImage(for profile: PetProfile, maxPixelSize: Int = 128) -> CGImage? {
        guard !profile.isBuiltIn else { return nil }
        guard let fileName = profile.fileName(for: .idle) ?? profile.imageFileName else { return nil }
        let cacheKey = "\(fileName)|\(maxPixelSize)"
        if let cached = thumbnailCache[cacheKey] {
            touchOrder(&thumbnailCacheOrder, key: cacheKey)
            return cached
        }
        let url = storage.imagesDirectory.appendingPathComponent(fileName)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        cacheThumbnail(thumb, forKey: cacheKey)
        return thumb
    }

    func cgImage(for profile: PetProfile, pose: PetPose) -> CGImage? {
        guard !profile.isBuiltIn else { return nil }
        if let fileName = profile.fileName(for: pose) {
            if let cached = imageCache[fileName] {
                touchOrder(&imageCacheOrder, key: fileName)
                return cached
            }
            if let data = storage.loadPoseImageData(for: profile, pose: pose),
               let src = CGImageSourceCreateWithData(data as CFData, nil),
               let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                cacheImage(img, forKey: fileName)
                return img
            }
        }
        // Single-photo pets have no poseFileNames; also fall back for missing .idle pose.
        if (!profile.hasPosePack || pose == .idle), let baseFileName = profile.imageFileName {
            if let cached = imageCache[baseFileName] {
                touchOrder(&imageCacheOrder, key: baseFileName)
                return cached
            }
            if let data = storage.loadImageData(for: profile),
               let src = CGImageSourceCreateWithData(data as CFData, nil),
               let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                cacheImage(img, forKey: baseFileName)
                return img
            }
        }
        return nil
    }

    private func touchOrder(_ order: inout [String], key: String) {
        if order.last == key { return }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }

    private func cacheImage(_ image: CGImage, forKey key: String) {
        imageCache[key] = image
        touchOrder(&imageCacheOrder, key: key)
        while imageCache.count > Self.maxImageCacheEntries, let oldest = imageCacheOrder.first {
            imageCacheOrder.removeFirst()
            imageCache.removeValue(forKey: oldest)
        }
    }

    private func cacheThumbnail(_ image: CGImage, forKey key: String) {
        thumbnailCache[key] = image
        touchOrder(&thumbnailCacheOrder, key: key)
        while thumbnailCache.count > Self.maxThumbnailCacheEntries, let oldest = thumbnailCacheOrder.first {
            thumbnailCacheOrder.removeFirst()
            thumbnailCache.removeValue(forKey: oldest)
        }
    }

    private func cacheAnchor(_ anchor: PetAccessoryAnchor, forKey key: String) {
        anchorCache[key] = anchor
        touchOrder(&anchorCacheOrder, key: key)
        while anchorCache.count > Self.maxAnchorCacheEntries, let oldest = anchorCacheOrder.first {
            anchorCacheOrder.removeFirst()
            anchorCache.removeValue(forKey: oldest)
        }
    }

    private func evictCaches(for profile: PetProfile) {
        var fileNames = Set<String>()
        if let base = profile.imageFileName {
            fileNames.insert(base)
        }
        if let poses = profile.poseFileNames {
            for fileName in poses.values {
                fileNames.insert(fileName)
            }
        }
        if !fileNames.isEmpty {
            for name in fileNames {
                imageCache.removeValue(forKey: name)
            }
            imageCacheOrder.removeAll { fileNames.contains($0) }

            let thumbKeysToRemove = thumbnailCache.keys.filter { key in
                guard let name = key.split(separator: "|", maxSplits: 1).first else { return false }
                return fileNames.contains(String(name))
            }
            for key in thumbKeysToRemove {
                thumbnailCache.removeValue(forKey: key)
            }
            let thumbRemoveSet = Set(thumbKeysToRemove)
            thumbnailCacheOrder.removeAll { thumbRemoveSet.contains($0) }
        }

        let anchorPrefix = "\(profile.id.uuidString)|"
        let anchorKeysToRemove = anchorCache.keys.filter { $0.hasPrefix(anchorPrefix) }
        for key in anchorKeysToRemove {
            anchorCache.removeValue(forKey: key)
        }
        let anchorRemoveSet = Set(anchorKeysToRemove)
        anchorCacheOrder.removeAll { anchorRemoveSet.contains($0) }

        availablePosesCache.removeValue(forKey: profile.id)
        careStates.removeValue(forKey: profile.id)
    }

    func trimInactiveImageCaches() {
        var activeFileNames = Set<String>()
        var activeIDPrefixes = Set<String>()
        for profile in activeProfiles {
            activeIDPrefixes.insert("\(profile.id.uuidString)|")
            if let base = profile.imageFileName {
                activeFileNames.insert(base)
            }
            if let poses = profile.poseFileNames {
                for name in poses.values {
                    activeFileNames.insert(name)
                }
            }
        }
        let staleImageKeys = imageCache.keys.filter { !activeFileNames.contains($0) }
        for key in staleImageKeys {
            imageCache.removeValue(forKey: key)
        }
        if !staleImageKeys.isEmpty {
            let staleSet = Set(staleImageKeys)
            imageCacheOrder.removeAll { staleSet.contains($0) }
        }

        let staleAnchorKeys = anchorCache.keys.filter { key in
            !activeIDPrefixes.contains(where: { key.hasPrefix($0) })
        }
        for key in staleAnchorKeys {
            anchorCache.removeValue(forKey: key)
        }
        if !staleAnchorKeys.isEmpty {
            let staleSet = Set(staleAnchorKeys)
            anchorCacheOrder.removeAll { staleSet.contains($0) }
        }
    }

    private func handleMemoryWarning() {
        trimInactiveImageCaches()
        thumbnailCache.removeAll()
        thumbnailCacheOrder.removeAll()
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
            availablePosesCache.removeValue(forKey: profile.id)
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
            let profile: PetProfile
            do {
                profile = try storage.savePosePack(for: created.id, poses: sliced.poses)
            } catch {
                try? storage.deletePet(id: created.id)
                throw error
            }
            profiles = storage.loadProfiles()
            availablePosesCache.removeValue(forKey: profile.id)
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
            availablePosesCache.removeValue(forKey: profile.id)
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
