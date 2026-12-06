import Foundation
import PawkeeCore
import Testing

@Suite("Cross-Platform Archive Tests (.winpet / .browserpet / .pawkee)")
struct CrossPlatformArchiveTests {
    private func makeTempStorage(prefix: String) -> (PetStorage, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        return (PetStorage(baseDirectory: dir), dir)
    }

    @Test("Imports .winpet PascalCase archive and maps pose aliases accurately")
    func importWinPetArchive() throws {
        let (storage, dir) = makeTempStorage(prefix: "WinPetImport")
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let idleAlertBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x02])
        let walk1Bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x03])
        let eatBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x04])
        let sleepBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x05])
        let jumpBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x06])

        let winPetJSON: [String: Any] = [
            "Version": 1,
            "Name": "Biscuit",
            "BackgroundRemoved": true,
            "BaseImageBase64": baseBytes.base64EncodedString(),
            "PosesBase64": [
                "Idle": baseBytes.base64EncodedString(),
                "IdleAlert": idleAlertBytes.base64EncodedString(),
                "Walk1": walk1Bytes.base64EncodedString(),
                "Eating": eatBytes.base64EncodedString(),
                "Sleep": sleepBytes.base64EncodedString(),
                "Jump": jumpBytes.base64EncodedString(),
                "UnknownPose": baseBytes.base64EncodedString()
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: winPetJSON)
        let imported = try MacPetArchive.importData(jsonData, into: storage)

        #expect(imported.name == "Biscuit")
        #expect(imported.backgroundRemoved == true)
        #expect(imported.hasPosePack)
        #expect(storage.loadImageData(for: imported) == baseBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .idle) == baseBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .idle2) == idleAlertBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .walk1) == walk1Bytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .petted) == eatBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .sleeping) == sleepBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .jump) == jumpBytes)

        // Round-trip re-export as native .pawkee/.macpet and import into fresh storage
        let (storage2, dir2) = makeTempStorage(prefix: "WinPetRoundTrip")
        defer { try? FileManager.default.removeItem(at: dir2) }
        let reExported = try MacPetArchive.exportData(for: imported, storage: storage)
        let roundTripped = try MacPetArchive.importData(reExported, into: storage2)

        #expect(roundTripped.name == "Biscuit")
        #expect(storage2.loadPoseImageData(for: roundTripped, pose: .idle2) == idleAlertBytes)
        #expect(storage2.loadPoseImageData(for: roundTripped, pose: .petted) == eatBytes)
        #expect(storage2.loadPoseImageData(for: roundTripped, pose: .sleeping) == sleepBytes)
    }

    @Test("Imports .browserpet camelCase archive including data URL base64 prefixes")
    func importBrowserPetArchive() throws {
        let (storage, dir) = makeTempStorage(prefix: "BrowserPetImport")
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x10])
        let idle2Bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x11])
        let eatBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x12])
        let run1Bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x13])
        let happyBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x14])

        let browserPetJSON: [String: Any] = [
            "version": 1,
            "name": "Nori",
            "backgroundRemoved": false,
            "baseImageBase64": "data:image/png;base64,\(baseBytes.base64EncodedString())",
            "posesBase64": [
                "idleAlert": "data:image/png;base64,\(idle2Bytes.base64EncodedString())",
                "eat": eatBytes.base64EncodedString(),
                "run_1": run1Bytes.base64EncodedString(),
                "play": happyBytes.base64EncodedString()
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: browserPetJSON)
        let imported = try MacPetArchive.importData(jsonData, into: storage)

        #expect(imported.name == "Nori")
        #expect(imported.backgroundRemoved == false)
        #expect(imported.hasPosePack)
        #expect(storage.loadImageData(for: imported) == baseBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .idle2) == idle2Bytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .petted) == eatBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .run1) == run1Bytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .happy) == happyBytes)

        // Round-trip re-export to native archive and re-import
        let (storage2, dir2) = makeTempStorage(prefix: "BrowserPetRoundTrip")
        defer { try? FileManager.default.removeItem(at: dir2) }
        let reExported = try MacPetArchive.exportData(for: imported, storage: storage)
        let roundTripped = try MacPetArchive.importData(reExported, into: storage2)

        #expect(roundTripped.name == "Nori")
        #expect(storage2.loadImageData(for: roundTripped) == baseBytes)
        #expect(storage2.loadPoseImageData(for: roundTripped, pose: .idle2) == idle2Bytes)
        #expect(storage2.loadPoseImageData(for: roundTripped, pose: .petted) == eatBytes)
    }

    @Test("Imports single-photo .winpet archive without posesBase64")
    func importSinglePhotoWinPet() throws {
        let (storage, dir) = makeTempStorage(prefix: "WinPetSingle")
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x22])
        let json: [String: Any] = [
            "Version": 1,
            "Name": "Pebble",
            "BackgroundRemoved": true,
            "BaseImageBase64": baseBytes.base64EncodedString()
        ]

        let imported = try MacPetArchive.importData(
            try JSONSerialization.data(withJSONObject: json),
            into: storage
        )
        #expect(imported.name == "Pebble")
        #expect(!imported.hasPosePack)
        #expect(storage.loadImageData(for: imported) == baseBytes)
    }

    @Test("Rejects empty or missing-image cross-platform archives")
    func rejectsInvalidCrossPlatformArchives() throws {
        let (storage, dir) = makeTempStorage(prefix: "InvalidCrossPlatform")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: MacPetArchiveError.invalidArchiveData) {
            _ = try MacPetArchive.importData(Data(), into: storage)
        }

        let emptyImageJSON = """
        {
          "version": 1,
          "name": "Ghost",
          "baseImageBase64": "",
          "posesBase64": {}
        }
        """.data(using: .utf8)!

        #expect(throws: MacPetArchiveError.missingPetImage) {
            _ = try MacPetArchive.importData(emptyImageJSON, into: storage)
        }
    }

    @Test("Case-insensitive pose matcher resolves aliases cleanly")
    func poseMatcherAliases() {
        #expect(MacPetArchive.matchPose("eat") == .petted)
        #expect(MacPetArchive.matchPose("Eating") == .petted)
        #expect(MacPetArchive.matchPose("TREAT") == .petted)
        #expect(MacPetArchive.matchPose("idleAlert") == .idle2)
        #expect(MacPetArchive.matchPose("Idle_Alert") == .idle2)
        #expect(MacPetArchive.matchPose("IDLE-2") == .idle2)
        #expect(MacPetArchive.matchPose("Sleep") == .sleeping)
        #expect(MacPetArchive.matchPose("Walk4") == .walk4)
        #expect(MacPetArchive.matchPose("Run2") == .run2)
        #expect(MacPetArchive.matchPose("Run3") == .run3)
        #expect(MacPetArchive.matchPose("Run4") == .run4)
        #expect(MacPetArchive.matchPose("run_push_off") == .run4)
        #expect(MacPetArchive.matchPose("Pounce") == .pounce)
        #expect(MacPetArchive.matchPose("swat") == .pounce)
        #expect(MacPetArchive.matchPose("Climbing") == .climb)
        #expect(MacPetArchive.matchPose("Held") == .dragged)
        #expect(MacPetArchive.matchPose("Dangling") == .dragged)
        #expect(MacPetArchive.matchPose("Purr") == .love)
        #expect(MacPetArchive.matchPose("Grooming") == .groom)
        #expect(MacPetArchive.matchPose("Stretch") == .stretch)
        #expect(MacPetArchive.matchPose("nonexistent_pose") == nil)
    }

    @Test("Prefers exact pose key over alias, tolerates string version, and falls back to non-idle pose when base image is omitted")
    func edgeCasesCrossPlatformImport() throws {
        let (storage, dir) = makeTempStorage(prefix: "EdgeCasesCrossPlatform")
        defer { try? FileManager.default.removeItem(at: dir) }

        let exactPettedBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x31])
        let aliasEatBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x32])
        let walkBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x33])

        let json: [String: Any] = [
            "version": "1.0",
            "name": "Miso",
            "posesBase64": [
                "petted": exactPettedBytes.base64EncodedString(),
                "eat": aliasEatBytes.base64EncodedString(),
                "Walk1": walkBytes.base64EncodedString()
            ]
        ]

        let imported = try MacPetArchive.importData(
            try JSONSerialization.data(withJSONObject: json),
            into: storage
        )

        #expect(imported.name == "Miso")
        #expect(storage.loadPoseImageData(for: imported, pose: .petted) == exactPettedBytes)
        #expect(storage.loadPoseImageData(for: imported, pose: .walk1) == walkBytes)
        #expect(storage.loadImageData(for: imported) == walkBytes)
    }
}
