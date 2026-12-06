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

    @Test("Empty storage returns built-in default pet and default settings")
    func emptyStorageDefaults() {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let profiles = storage.loadProfiles()
        #expect(profiles.count == 1)
        #expect(profiles.first?.id == PetProfile.builtInDefaultID)

        let settings = storage.loadSettings()
        #expect(settings.selectedPetID == PetProfile.builtInDefaultID)
        #expect(settings.petSize == 140)
        #expect(settings.movementSpeed == 150)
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
        #expect(profiles.count == 2)
        #expect(profiles.contains(where: { $0.id == added.id }))

        try storage.deletePet(id: added.id)
        #expect(storage.loadProfiles().count == 1)
        #expect(storage.loadImageData(for: added) == nil)
    }

    @Test("Rejects empty image data and protects built-in pet from deletion")
    func errorPaths() {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: PetStorageError.invalidImageData) {
            try storage.addPet(name: "Empty", pngData: Data(), backgroundRemoved: false)
        }

        #expect(throws: PetStorageError.cannotDeleteBuiltInPet) {
            try storage.deletePet(id: PetProfile.builtInDefaultID)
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

        #expect(storage.loadProfiles().count == 1)
        #expect(storage.loadSettings().selectedPetID == PetProfile.builtInDefaultID)

        var extreme = PetSettings(petSize: 9999, movementSpeed: -50)
        extreme.petSize = 9999
        extreme.movementSpeed = -50
        try storage.saveSettings(extreme)

        let reloaded = storage.loadSettings()
        #expect(reloaded.petSize == PetSettings.maxPetSize)
        #expect(reloaded.movementSpeed == PetSettings.minSpeed)
    }
}
