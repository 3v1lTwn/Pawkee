import Foundation
import Testing
@testable import PawkeeCore

@Suite("PetStorage Tests")
struct PetStorageTests {
    private func makeTempStorage() -> (PetStorage, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPetTests-\(UUID().uuidString)", isDirectory: true)
        return (PetStorage(baseDirectory: dir), dir)
    }

    @Test("Empty storage returns all 3 built-in pets (Mochi, Biscuit, Pip) and default settings")
    func emptyStorageDefaults() {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let profiles = storage.loadProfiles()
        #expect(profiles.count == 3)
        #expect(profiles.map(\.id) == [
            PetProfile.builtInDefaultID,
            PetProfile.builtInBiscuitID,
            PetProfile.builtInPipID
        ])
        #expect(profiles.map(\.name) == ["Mochi", "Biscuit", "Pip"])
        #expect(profiles.allSatisfy { $0.isBuiltIn })

        let settings = storage.loadSettings()
        #expect(settings.selectedPetID == PetProfile.builtInDefaultID)
        #expect(settings.resolvedActivePetIDs == [PetProfile.builtInDefaultID])
        #expect(settings.petSize == 140)
        #expect(settings.movementSpeed == 150)
        #expect(settings.isMotionPhysicsEnabled == true)
    }

    @Test("Add, load, and delete custom pet round-trip")
    func addLoadDeletePet() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let added = try storage.addPet(name: "  Luna  ", pngData: fakePNG, backgroundRemoved: true)

        #expect(added.name == "Luna")
        #expect(!added.isBuiltIn)
        #expect(storage.loadImageData(for: added) == fakePNG)

        let profiles = storage.loadProfiles()
        #expect(profiles.count == 4)
        #expect(profiles.contains(where: { $0.id == added.id }))

        try storage.deletePet(id: added.id)
        #expect(storage.loadProfiles().count == 3)
        #expect(storage.loadImageData(for: added) == nil)
    }

    @Test("Rejects empty image data and protects all built-in pets from deletion")
    func errorPaths() {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: PetStorageError.invalidImageData) {
            try storage.addPet(name: "Empty", pngData: Data(), backgroundRemoved: false)
        }

        for builtInID in [PetProfile.builtInDefaultID, PetProfile.builtInBiscuitID, PetProfile.builtInPipID] {
            #expect(throws: PetStorageError.cannotDeleteBuiltInPet) {
                try storage.deletePet(id: builtInID)
            }
        }

        #expect(throws: PetStorageError.petNotFound) {
            try storage.deletePet(id: UUID())
        }
    }

    @Test("Recovers gracefully from corrupted JSON files and clamps settings")
    func corruptFilesAndClamping() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        try storage.ensureDirectoriesExist()
        try Data("not valid json".utf8).write(to: storage.profilesURL)
        try Data("{broken".utf8).write(to: storage.settingsURL)

        #expect(storage.loadProfiles().count == 3)
        #expect(storage.loadSettings().selectedPetID == PetProfile.builtInDefaultID)

        var extreme = PetSettings(petSize: 9999, movementSpeed: -50)
        extreme.petSize = 9999
        extreme.movementSpeed = -50
        try storage.saveSettings(extreme)

        let reloaded = storage.loadSettings()
        #expect(reloaded.petSize == PetSettings.maxPetSize)
        #expect(reloaded.movementSpeed == PetSettings.minSpeed)
    }

    @Test("Multi-pet activePetIDs persists, deduplicates, caps at 3, and motionPhysicsEnabled round-trips")
    func multiPetActiveIDsAndMotionPhysics() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let extraID = UUID()
        var settings = PetSettings(
            selectedPetID: PetProfile.builtInDefaultID,
            activePetIDs: [
                PetProfile.builtInDefaultID,
                PetProfile.builtInBiscuitID,
                PetProfile.builtInBiscuitID,
                PetProfile.builtInPipID,
                extraID
            ],
            motionPhysicsEnabled: false
        )
        try storage.saveSettings(settings)

        let reloaded = storage.loadSettings()
        #expect(reloaded.resolvedActivePetIDs == [
            PetProfile.builtInDefaultID,
            PetProfile.builtInBiscuitID,
            PetProfile.builtInPipID
        ])
        #expect(reloaded.isMotionPhysicsEnabled == false)

        // Empty activePetIDs falls back to selectedPetID on sanitize
        settings.activePetIDs = []
        settings.selectedPetID = PetProfile.builtInPipID
        try storage.saveSettings(settings)
        #expect(storage.loadSettings().resolvedActivePetIDs == [PetProfile.builtInPipID])
    }

    @Test("Upgrades legacy single-built-in profiles.json to include Biscuit and Pip")
    func upgradesLegacyProfilesWithNewBuiltIns() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        try storage.ensureDirectoriesExist()
        let legacyOnlyMochi = try JSONEncoder().encode([PetProfile.builtInDefault])
        try legacyOnlyMochi.write(to: storage.profilesURL)

        let loaded = storage.loadProfiles()
        #expect(loaded.count == 3)
        #expect(loaded.contains(where: { $0.id == PetProfile.builtInDefaultID && $0.name == "Mochi" }))
        #expect(loaded.contains(where: { $0.id == PetProfile.builtInBiscuitID && $0.name == "Biscuit" }))
        #expect(loaded.contains(where: { $0.id == PetProfile.builtInPipID && $0.name == "Pip" }))
    }
}
