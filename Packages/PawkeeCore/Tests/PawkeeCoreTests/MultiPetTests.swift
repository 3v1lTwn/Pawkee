import CoreGraphics
import Foundation
import Testing
@testable import PawkeeCore

@Suite("Multi-Pet Architecture Tests")
struct MultiPetTests {
    private func makeTempStorage() -> (PetStorage, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PawkeeMultiPetTests-\(UUID().uuidString)", isDirectory: true)
        return (PetStorage(baseDirectory: dir), dir)
    }

    // MARK: - PetSettings Multi-Pet Invariants

    @Test("PetSettings enforces selectedPetID membership in activePetIDs on init and sanitize")
    func settingsSelectedPetConsistency() {
        let a = UUID()
        let b = UUID()
        let c = UUID()

        let initialized = PetSettings(selectedPetID: c, activePetIDs: [a, b])
        #expect(initialized.resolvedActivePetIDs == [a, b])
        #expect(initialized.selectedPetID == a)

        var mutated = PetSettings(selectedPetID: a, activePetIDs: [a, b])
        mutated.selectedPetID = c
        mutated.sanitize()
        #expect(mutated.resolvedActivePetIDs == [a, b])
        #expect(mutated.selectedPetID == a)
    }

    @Test("PetSettings reconcile removes stale/deleted IDs, deduplicates, and preserves valid order")
    func settingsReconcileStaleIDs() {
        let valid1 = PetProfile.builtInDefaultID
        let valid2 = UUID()
        let deleted1 = UUID()
        let deleted2 = UUID()

        var settings = PetSettings(selectedPetID: deleted1, activePetIDs: [deleted1, valid2, deleted2, valid2])
        settings.reconcile(validPetIDs: [valid1, valid2])

        #expect(settings.resolvedActivePetIDs == [valid2])
        #expect(settings.selectedPetID == valid2)

        // When all active IDs are deleted, falls back cleanly to builtInDefaultID
        settings = PetSettings(selectedPetID: deleted1, activePetIDs: [deleted1, deleted2])
        settings.reconcile(validPetIDs: [valid1, valid2])
        #expect(settings.resolvedActivePetIDs == [valid1])
        #expect(settings.selectedPetID == valid1)
    }

    @Test("PetSettings toggleActivePet, selectPet, and removePet respect maxActivePets and non-empty invariant")
    func settingsToggleSelectRemove() {
        let p1 = PetProfile.builtInDefaultID
        let p2 = PetProfile.builtInBiscuitID
        let p3 = PetProfile.builtInPipID
        let p4 = UUID()

        var settings = PetSettings(selectedPetID: p1, activePetIDs: [p1])

        // Cannot deactivate the last remaining pet
        #expect(settings.toggleActivePet(p1) == false)
        #expect(settings.resolvedActivePetIDs == [p1])

        // Activate up to 3 pets
        #expect(settings.toggleActivePet(p2) == true)
        #expect(settings.resolvedActivePetIDs == [p1, p2])
        #expect(settings.selectedPetID == p2)

        #expect(settings.toggleActivePet(p3) == true)
        #expect(settings.resolvedActivePetIDs == [p1, p2, p3])
        #expect(settings.selectedPetID == p3)

        // 4th activation is blocked at maxActivePets (3)
        #expect(settings.toggleActivePet(p4) == false)
        #expect(settings.resolvedActivePetIDs == [p1, p2, p3])

        // selectPet when full replaces the last slot and updates selectedPetID
        settings.selectPet(p4)
        #expect(settings.resolvedActivePetIDs == [p1, p2, p4])
        #expect(settings.selectedPetID == p4)

        // Deactivating primary pet reassigns selectedPetID to first remaining active pet
        #expect(settings.toggleActivePet(p4) == true)
        #expect(settings.resolvedActivePetIDs == [p1, p2])
        #expect(settings.selectedPetID == p1)

        // removePet removes active pet and falls back when removing the last pet
        settings.removePet(p1)
        #expect(settings.resolvedActivePetIDs == [p2])
        #expect(settings.selectedPetID == p2)

        settings.removePet(p2)
        #expect(settings.resolvedActivePetIDs == [PetProfile.builtInDefaultID])
        #expect(settings.selectedPetID == PetProfile.builtInDefaultID)
    }

    // MARK: - PetStorage Many-Pet Scale, Cleanup & Concurrency

    @Test("PetStorage handles 16 custom multi-pose pets, batch care states, and full cleanup on delete")
    func storageManyPetsAndBatchCareStates() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        var created: [PetProfile] = []
        for i in 1...16 {
            let base = Data([0x89, 0x50, 0x4E, 0x47, UInt8(i)])
            let pet = try storage.addPet(name: "Pet \(i)", pngData: base, backgroundRemoved: true)
            let withPoses = try storage.savePosePack(for: pet.id, poses: [
                .idle: Data([0x89, 0x50, UInt8(i), 1]),
                .walk1: Data([0x89, 0x50, UInt8(i), 2]),
                .sleeping: Data([0x89, 0x50, UInt8(i), 3])
            ])
            created.append(withPoses)
        }

        let allProfiles = storage.loadProfiles()
        #expect(allProfiles.count == 3 + 16)

        // Batch save care states for all 16 pets in one atomic write
        var careBatch: [UUID: PetCareState] = [:]
        for (idx, pet) in created.enumerated() {
            var state = PetCareState(bondXP: idx * 25)
            state.equipAccessory(idx >= 2 ? .bowTie : .none)
            careBatch[pet.id] = state
        }
        try storage.saveCareStates(careBatch)

        let loadedBatch = storage.loadCareStates(for: created.map(\.id))
        #expect(loadedBatch.count == 16)
        for (idx, pet) in created.enumerated() {
            #expect(loadedBatch[pet.id]?.bondXP == idx * 25)
        }

        // Activate 3 custom pets in settings, then delete the primary one
        let activeThree = [created[0].id, created[1].id, created[2].id]
        try storage.saveSettings(PetSettings(selectedPetID: created[0].id, activePetIDs: activeThree))
        try storage.deletePet(id: created[0].id)

        // Verify profiles, images, care state, AND settings were all cleaned up
        #expect(storage.loadProfiles().count == 3 + 15)
        #expect(storage.loadImageData(for: created[0]) == nil)
        #expect(storage.loadPoseImageData(for: created[0], pose: .walk1) == nil)
        #expect(storage.loadAllCareStates()[created[0].id] == nil)

        let updatedSettings = storage.loadSettings()
        #expect(updatedSettings.resolvedActivePetIDs == [created[1].id, created[2].id])
        #expect(updatedSettings.selectedPetID == created[1].id)
    }

    @Test("PetStorage deduplicates duplicate profile IDs in profiles.json")
    func storageDeduplicatesProfiles() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        try storage.ensureDirectoriesExist()
        let customID = UUID()
        let dupA = PetProfile(id: customID, name: "First", isBuiltIn: false)
        let dupB = PetProfile(id: customID, name: "Duplicate", isBuiltIn: false)
        let encoded = try JSONEncoder().encode([
            PetProfile.builtInDefault,
            PetProfile.builtInDefault,
            dupA,
            dupB
        ])
        try encoded.write(to: storage.profilesURL, options: .atomic)

        let loaded = storage.loadProfiles()
        let ids = loaded.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(loaded.count == 4)
        #expect(loaded.first(where: { $0.id == customID })?.name == "First")
    }

    @Test("PetStorage cleanupOrphanFiles removes stray PNGs and stale care states without touching active pets")
    func storageCleanupOrphanFiles() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let validPet = try storage.addPet(name: "Keeper", pngData: Data([1, 2, 3]), backgroundRemoved: true)
        try storage.saveCareState(PetCareState(bondXP: 80), for: validPet.id)

        // Write an orphaned PNG and a stale care state entry
        let orphanPNG = storage.imagesDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try Data([9, 9, 9]).write(to: orphanPNG)
        let stalePetID = UUID()
        try storage.saveCareState(PetCareState(bondXP: 42), for: stalePetID)

        let cleaned = storage.cleanupOrphanFiles()
        #expect(cleaned == 2)
        #expect(!FileManager.default.fileExists(atPath: orphanPNG.path))
        #expect(storage.loadAllCareStates()[stalePetID] == nil)

        // Valid pet's image and care state remain untouched
        #expect(storage.loadImageData(for: validPet) == Data([1, 2, 3]))
        #expect(storage.loadCareState(for: validPet.id).bondXP == 80)
    }

    @Test("PetStorage supports concurrent multi-pet writes safely without losing updates")
    func storageConcurrentMultiPetWrites() async throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let addedIDs: [UUID] = try await withThrowingTaskGroup(of: UUID.self) { group in
            for i in 0..<10 {
                group.addTask {
                    let profile = try storage.addPet(
                        name: "Concurrent \(i)",
                        pngData: Data([0x89, 0x50, UInt8(i + 1)]),
                        backgroundRemoved: true
                    )
                    try storage.saveCareState(PetCareState(bondXP: (i + 1) * 10), for: profile.id)
                    return profile.id
                }
            }
            var ids: [UUID] = []
            for try await id in group {
                ids.append(id)
            }
            return ids
        }

        #expect(addedIDs.count == 10)
        #expect(storage.loadProfiles().count == 3 + 10)
        let allCare = storage.loadAllCareStates()
        for id in addedIDs {
            #expect(allCare[id] != nil)
        }
    }

    // MARK: - Multi-Pet Engine & Toy Contention

    @Test("PetBehaviorEngine deterministicSeed, spawnPositions, and nextSpawnPosition space pets cleanly")
    func multiPetSeedsAndSpawnSpacing() {
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 700)
        let petSize: CGFloat = 100

        let seed1 = PetBehaviorEngine.deterministicSeed(for: PetProfile.builtInDefaultID)
        let seed2 = PetBehaviorEngine.deterministicSeed(for: PetProfile.builtInBiscuitID)
        let seed3 = PetBehaviorEngine.deterministicSeed(for: PetProfile.builtInPipID)
        #expect(seed1 != 0 && seed2 != 0 && seed3 != 0)
        #expect(seed1 == PetBehaviorEngine.deterministicSeed(for: PetProfile.builtInDefaultID))
        #expect(seed1 != seed2 && seed2 != seed3 && seed1 != seed3)

        let threeSpawns = PetBehaviorEngine.spawnPositions(count: 3, in: bounds, petSize: petSize)
        #expect(threeSpawns.count == 3)
        #expect(threeSpawns[0].x < threeSpawns[1].x)
        #expect(threeSpawns[1].x < threeSpawns[2].x)
        for pt in threeSpawns {
            #expect(pt.x >= bounds.minX && pt.x <= bounds.maxX - petSize)
            #expect(pt.y == bounds.minY)
        }

        // Adding a 2nd pet when pet 1 is at center should pick a well-separated X
        let p1 = CGPoint(x: bounds.midX - petSize * 0.5, y: bounds.minY)
        let p2 = PetBehaviorEngine.nextSpawnPosition(existingPositions: [p1], in: bounds, petSize: petSize)
        #expect(abs(p2.x - p1.x) >= 80)

        let p3 = PetBehaviorEngine.nextSpawnPosition(existingPositions: [p1, p2], in: bounds, petSize: petSize)
        #expect(abs(p3.x - p1.x) >= 60)
        #expect(abs(p3.x - p2.x) >= 60)
    }

    @Test("PetBehaviorEngine avoids crowding an occupied narrow shelf when otherPetPositions is set")
    func multiPetShelfOvercrowdingAvoidance() {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 700)
        let narrowShelf = CGRect(x: 200, y: 180, width: 140, height: 20) // maxY = 200, capacity = 1 for petSize 100
        var engine = PetBehaviorEngine(
            screenBounds: bounds,
            petSize: 100,
            behaviorMode: .roam,
            movementSpeed: 140,
            seed: 99
        )
        engine.perchSurfaces = [narrowShelf]
        engine.perchOnWindows = true
        engine.autonomousLiving = true
        engine.setPosition(CGPoint(x: 150, y: 0))

        // Another pet is already perched squarely on the narrow shelf
        engine.otherPetPositions = [CGPoint(x: narrowShelf.midX, y: narrowShelf.maxY + 50)]

        for _ in 0..<600 {
            _ = engine.step(dt: 1.0 / 30.0)
            #expect(engine.position.y < narrowShelf.maxY - 10, "Second pet should not autonomously jump onto an already-full narrow shelf")
        }
    }

    @Test("PetBehaviorEngine respects toyCanBeCaught = false and does not emit phantom catches")
    func toyCanBeCaughtGating() {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 600)
        var engine = PetBehaviorEngine(screenBounds: bounds, petSize: 100, behaviorMode: .roam, movementSpeed: 150)
        engine.setPosition(CGPoint(x: 200, y: 0))

        // Toy is right on top of the pet, but cannot be caught (e.g. dragged or on cooldown from another pet)
        let events = engine.step(
            dt: 1.0 / 60.0,
            toyLocation: engine.petCenter,
            toyKind: .treat,
            toyCanBeCaught: false
        )
        #expect(!events.contains(.caughtToy))
        #expect(!events.contains(.ateTreat))
        #expect(engine.state != .eating)
    }

    @Test("PetToyEngine enforces fair multi-pet ball rally cooldowns between teammates")
    func fairMultiPetBallRally() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let petA = UUID()
        let petB = UUID()

        var ball = PetToyEngine(
            kind: .ball,
            position: CGPoint(x: 400, y: 0),
            velocity: .zero,
            screenBounds: bounds,
            maxBats: 4
        )

        #expect(ball.canBeCaught(by: petA) == true)
        #expect(ball.handlePetCatch(petFacing: .right, catcherID: petA) == true)
        #expect(ball.lastCatcherID == petA)
        #expect(ball.batCount == 1)

        // Immediately after bat: neither pet can catch on the same frame
        #expect(ball.canBeCaught(by: petA) == false)
        #expect(ball.canBeCaught(by: petB) == false)
        #expect(ball.handlePetCatch(petFacing: .left, catcherID: petB) == false)

        // After 0.30s: teammate petB can volley back, while petA is still on same-pet cooldown (0.55s)
        for _ in 0..<3 {
            _ = ball.step(dt: 0.10)
        }
        #expect(ball.canBeCaught(by: petA) == false)
        #expect(ball.canBeCaught(by: petB) == true)

        #expect(ball.handlePetCatch(petFacing: .left, catcherID: petB) == true)
        #expect(ball.lastCatcherID == petB)
        #expect(ball.batCount == 2)
    }
}
