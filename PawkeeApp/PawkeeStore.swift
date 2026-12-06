import CoreGraphics
import Foundation
import ImageIO
import Observation
import PawkeeCore
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
@Observable
final class PawkeeStore {
    let storage: PetStorage

    var profiles: [PetProfile] = []
    var settings: PetSettings = PetSettings()
    var isImporting = false
    var statusMessage: String?
    var errorMessage: String?

    private var imageCache: [String: CGImage] = [:]

    init(storage: PetStorage = PetStorage()) {
        self.storage = storage
        try? storage.ensureDirectoriesExist()
        self.profiles = storage.loadProfiles()
        self.settings = storage.loadSettings()
        if !profiles.contains(where: { $0.id == settings.selectedPetID }) {
            settings.selectedPetID = PetProfile.builtInDefaultID
            saveSettings()
        }
        syncWidgetSnapshot(status: "Ready to play", emoji: "🐾")
    }

    var selectedProfile: PetProfile {
        profiles.first(where: { $0.id == settings.selectedPetID }) ?? PetProfile.builtInDefault
    }

    func saveSettings() {
        try? storage.saveSettings(settings)
        settings = storage.loadSettings()
    }

    func selectPet(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        settings.selectedPetID = id
        saveSettings()
        syncWidgetSnapshot(status: "Ready to play", emoji: "🐾")
        let profile = selectedProfile
        Task { @MainActor in
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: self)
        }
    }

    func deletePet(_ id: UUID) {
        do {
            try storage.deletePet(id: id)
            profiles = storage.loadProfiles()
            if settings.selectedPetID == id {
                settings.selectedPetID = PetProfile.builtInDefaultID
                saveSettings()
            }
            imageCache.removeAll()
            syncWidgetSnapshot(status: "Ready to play", emoji: "🐾")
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
        guard let fileName = profile.fileName(for: pose) else { return nil }
        if let cached = imageCache[fileName] { return cached }
        guard let data = storage.loadPoseImageData(for: profile, pose: pose),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        imageCache[fileName] = img
        return img
    }

    func importSpriteSheet(data: Data, name: String) async {
        isImporting = true
        errorMessage = nil
        statusMessage = "Slicing 12 poses on-device with Apple Vision..."
        defer { isImporting = false }

        do {
            let sliced = try await Task.detached(priority: .userInitiated) {
                try SpriteSheetSlicer().slice(imageData: data, layout: .grid4x3)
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
            selectPet(profile.id)
            statusMessage = "Imported \"\(profile.name)\" archive!"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportArchiveData(for profile: PetProfile) -> Data? {
        try? MacPetArchive.exportData(for: profile, storage: storage)
    }

    func syncWidgetSnapshot(status: String, emoji: String) {
        let p = selectedProfile
        let snapshot = PawkeeWidgetSnapshot(
            petName: p.name,
            statusText: status,
            emoji: emoji,
            idlePoseFileName: p.fileName(for: .idle),
            updatedAt: Date()
        )
        PawkeeWidgetSnapshot.save(snapshot)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
