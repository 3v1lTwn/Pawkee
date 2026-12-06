import Foundation
import Testing
@testable import PawkeeCore

@Suite("PetCareState Tests")
struct PetCareStateTests {
    private func makeTempStorage() -> (PetStorage, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PawkeeCareTests-\(UUID().uuidString)", isDirectory: true)
        return (PetStorage(baseDirectory: dir), dir)
    }

    @Test("Bond level increases every 50 XP")
    func bondLevelProgression() {
        var state = PetCareState(bondXP: 0)
        #expect(state.bondLevel == 1)
        #expect(state.xpProgressInCurrentLevel == 0.0)

        state.bondXP = 49
        #expect(state.bondLevel == 1)
        #expect(abs(state.xpProgressInCurrentLevel - (49.0 / 50.0)) < 0.0001)

        state.bondXP = 50
        #expect(state.bondLevel == 2)
        #expect(state.xpProgressInCurrentLevel == 0.0)

        state.bondXP = 225
        #expect(state.bondLevel == 5)
        #expect(abs(state.xpProgressInCurrentLevel - 0.5) < 0.0001)
    }

    @Test("Time decay is gentle and never drops below cozy resting floors")
    func gentleNonPunishingTimeDecay() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var state = PetCareState(
            energy: 0.90,
            happiness: 0.85,
            fullness: 0.80,
            lastInteractionDate: start
        )

        // 2 hours later: gentle reduction
        let twoHoursLater = start.addingTimeInterval(2 * 3600)
        state.applyTimeDecay(since: start, now: twoHoursLater)
        #expect(state.energy < 0.90 && state.energy > 0.70)
        #expect(state.fullness < 0.80 && state.fullness > 0.55)
        #expect(state.happiness < 0.85 && state.happiness > 0.70)

        // 100 hours later: hits soft resting floors, never 0
        let fourDaysLater = start.addingTimeInterval(100 * 3600)
        state.applyTimeDecay(since: twoHoursLater, now: fourDaysLater)
        #expect(state.energy == PetCareState.minRestingEnergy)
        #expect(state.fullness == PetCareState.minRestingFullness)
        #expect(state.happiness == PetCareState.minRestingHappiness)
        #expect(state.moodLabel == "Sleepy")
    }

    @Test("Negative or zero elapsed time does not alter stats")
    func nonPositiveTimeDecayIsNoOp() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var state = PetCareState(energy: 0.7, happiness: 0.7, fullness: 0.7, lastInteractionDate: now)
        let snapshot = state
        state.applyTimeDecay(since: now, now: now.addingTimeInterval(-3600))
        #expect(state == snapshot)
    }

    @Test("Petting, treats, ball catches, bubbles, and naps update stats and XP")
    func careInteractionsUpdateStats() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        var state = PetCareState(
            energy: 0.50,
            happiness: 0.50,
            fullness: 0.50,
            bondXP: 0,
            lastInteractionDate: base
        )

        state.recordPetted(now: base)
        #expect(state.happiness > 0.50)
        #expect(state.bondXP == 8)

        let fullnessBeforeTreat = state.fullness
        state.recordTreatEaten(now: base)
        #expect(state.fullness > fullnessBeforeTreat)
        #expect(state.bondXP == 20)

        let energyBeforeBall = state.energy
        state.recordBallCaught(now: base)
        #expect(state.energy < energyBeforeBall)
        #expect(state.bondXP == 30)

        state.recordBubblePopped(now: base)
        #expect(state.bondXP == 35)

        let energyBeforeNap = state.energy
        state.recordNap(seconds: 60, now: base.addingTimeInterval(60))
        #expect(state.energy > energyBeforeNap)
        #expect(state.energy <= 1.0)
    }

    @Test("Daily streak increments on consecutive days and resets after a gap")
    func dailyStreakTracking() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 12))!
        let day1Later = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 18))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: 10))!
        let day5 = cal.date(from: DateComponents(year: 2026, month: 5, day: 5, hour: 10))!

        var state = PetCareState(dailyStreak: 1, lastInteractionDate: day1)

        // Same day keeps streak at 1
        state.recordPetted(now: day1Later, calendar: cal)
        #expect(state.dailyStreak == 1)

        // Next day increments streak to 2
        state.recordTreatEaten(now: day2, calendar: cal)
        #expect(state.dailyStreak == 2)

        // Skipping days resets streak cleanly to 1
        state.recordBallCaught(now: day5, calendar: cal)
        #expect(state.dailyStreak == 1)
    }

    @Test("Accessories unlock progressively by Bond Level and reject locked equip attempts")
    func accessoryUnlockAndEquip() {
        var state = PetCareState(bondXP: 0)
        #expect(state.bondLevel == 1)
        #expect(state.unlockedAccessories == [.none])
        #expect(state.equipAccessory(.bowTie) == false)
        #expect(state.equippedAccessory == .none)

        // Reach Level 2 -> bowTie unlocks
        state.bondXP = 50
        #expect(state.bondLevel == 2)
        #expect(state.equipAccessory(.bowTie) == true)
        #expect(state.equippedAccessory == .bowTie)
        #expect(state.equipAccessory(.crown) == false)

        // Reach Level 5 -> all accessories unlocked
        state.bondXP = 200
        #expect(state.bondLevel == 5)
        #expect(state.unlockedAccessories.count == PetAccessory.allCases.count)
        #expect(state.equipAccessory(.crown) == true)
        #expect(state.equippedAccessory == .crown)
    }

    @Test("Mood labels reflect cozy states")
    func moodLabels() {
        #expect(PetCareState(energy: 0.9, happiness: 0.9, fullness: 0.8).moodLabel == "Ecstatic")
        #expect(PetCareState(energy: 0.2, happiness: 0.9, fullness: 0.8).moodLabel == "Sleepy")
        #expect(PetCareState(energy: 0.6, happiness: 0.6, fullness: 0.2).moodLabel == "Snacky")
        #expect(PetCareState(energy: 0.6, happiness: 0.7, fullness: 0.6).moodLabel == "Happy")
        #expect(PetCareState(energy: 0.6, happiness: 0.5, fullness: 0.6).moodLabel == "Cozy")
    }

    @Test("PetStorage persists care state independently per petID and cleans up on delete")
    func storagePersistencePerPet() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let custom = try storage.addPet(name: "Biscuit", pngData: fakePNG, backgroundRemoved: true)

        var mochiState = PetCareState(energy: 0.65, happiness: 0.92, fullness: 0.77, bondXP: 120, dailyStreak: 4)
        mochiState.equipAccessory(.partyHat)
        try storage.saveCareState(mochiState, for: PetProfile.builtInDefaultID)

        var biscuitState = PetCareState(energy: 0.88, happiness: 0.70, fullness: 0.60, bondXP: 55, dailyStreak: 2)
        biscuitState.equipAccessory(.bowTie)
        try storage.saveCareState(biscuitState, for: custom.id)

        let loadedMochi = storage.loadCareState(for: PetProfile.builtInDefaultID)
        let loadedBiscuit = storage.loadCareState(for: custom.id)

        #expect(loadedMochi.bondXP == 120)
        #expect(loadedMochi.equippedAccessory == .partyHat)
        #expect(loadedMochi.dailyStreak == 4)

        #expect(loadedBiscuit.bondXP == 55)
        #expect(loadedBiscuit.equippedAccessory == .bowTie)
        #expect(loadedBiscuit.dailyStreak == 2)

        try storage.deletePet(id: custom.id)
        let reloadedAfterDelete = storage.loadCareState(for: custom.id)
        #expect(reloadedAfterDelete.bondXP == 0)
        #expect(reloadedAfterDelete.equippedAccessory == .none)
    }

    @Test("PetSettings soundEffectsEnabled defaults to true and round-trips")
    func soundEffectsSettingRoundTrip() throws {
        let (storage, dir) = makeTempStorage()
        defer { try? FileManager.default.removeItem(at: dir) }

        var settings = storage.loadSettings()
        #expect(settings.isSoundEffectsEnabled == true)

        settings.isSoundEffectsEnabled = false
        try storage.saveSettings(settings)

        let reloaded = storage.loadSettings()
        #expect(reloaded.isSoundEffectsEnabled == false)
    }

    @Test("Repeated time decay using effectiveDecayAnchor is idempotent and does not double-decay")
    func repeatedTimeDecayDoesNotDoubleDecay() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var state = PetCareState(
            energy: 0.90,
            happiness: 0.85,
            fullness: 0.80,
            lastInteractionDate: t0
        )

        let t4h = t0.addingTimeInterval(4 * 3600)
        state.applyTimeDecay(since: state.effectiveDecayAnchor, now: t4h)
        let energyAfterFirstLoad = state.energy
        let fullnessAfterFirstLoad = state.fullness
        let happinessAfterFirstLoad = state.happiness
        #expect(abs(energyAfterFirstLoad - (0.90 - 4 * 0.06)) < 0.0001)

        // Simulating a second app launch or pet switch 5 seconds later without interacting:
        // must NOT re-apply the 4 hours of decay!
        let t4hPlus5s = t4h.addingTimeInterval(5)
        state.applyTimeDecay(since: state.effectiveDecayAnchor, now: t4hPlus5s)
        #expect(abs(state.energy - energyAfterFirstLoad) < 0.001)
        #expect(abs(state.fullness - fullnessAfterFirstLoad) < 0.001)
        #expect(abs(state.happiness - happinessAfterFirstLoad) < 0.001)
        // lastInteractionDate itself remains t0 so dailyStreak is not falsified
        #expect(state.lastInteractionDate == t0)
    }

    @Test("Napping on the next day preserves consecutive dailyStreak when user later interacts")
    func napDoesNotBreakConsecutiveDailyStreak() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 12))!
        let day2Morning = cal.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: 9))!
        let day2Later = cal.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: 10))!

        var state = PetCareState(energy: 0.4, dailyStreak: 1, lastInteractionDate: day1)
        state.recordNap(seconds: 60, now: day2Morning)
        #expect(state.energy > 0.4)
        #expect(state.lastInteractionDate == day1)
        #expect(state.effectiveDecayAnchor == day2Morning)

        state.recordPetted(now: day2Later, calendar: cal)
        #expect(state.dailyStreak == 2)
    }

    @Test("Laser pounce awards Bond XP and updates mood stats gently")
    func laserPounceUpdatesStats() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        var state = PetCareState(energy: 0.60, happiness: 0.60, fullness: 0.60, bondXP: 0, lastInteractionDate: base)
        state.recordLaserPounced(now: base)
        #expect(state.bondXP == 6)
        #expect(state.happiness > 0.60)
        #expect(state.energy < 0.60)
        #expect(state.energy >= PetCareState.minRestingEnergy)
    }
}
