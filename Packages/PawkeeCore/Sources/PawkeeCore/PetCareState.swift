import Foundation

/// Unlockable cozy cosmetic accessories rendered on top of the pet.
public enum PetAccessory: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case bowTie
    case partyHat
    case sunglasses
    case crown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .bowTie: return "Bow Tie"
        case .partyHat: return "Party Hat"
        case .sunglasses: return "Sunglasses"
        case .crown: return "Royal Crown"
        }
    }

    public var emoji: String {
        switch self {
        case .none: return "✨"
        case .bowTie: return "🎀"
        case .partyHat: return "🥳"
        case .sunglasses: return "🕶️"
        case .crown: return "👑"
        }
    }

    /// Bond level required to unlock this accessory.
    public var requiredBondLevel: Int {
        switch self {
        case .none: return 1
        case .bowTie: return 2
        case .partyHat: return 3
        case .sunglasses: return 4
        case .crown: return 5
        }
    }

    public func isUnlocked(at bondLevel: Int) -> Bool {
        bondLevel >= requiredBondLevel
    }
}

/// Non-punishing cozy care, mood, daily streak, and Bond XP state persisted per pet.
/// Pets never die or get sick — they simply get sleepy or snacky over time.
public struct PetCareState: Codable, Equatable, Sendable {
    public var energy: Double
    public var happiness: Double
    public var fullness: Double
    public var bondXP: Int
    public var dailyStreak: Int
    public var lastInteractionDate: Date
    public var lastDecayDate: Date?
    public var equippedAccessory: PetAccessory
    public var accessoryFitOffset: AccessoryFitOffset

    public static let minRestingEnergy: Double = 0.15
    public static let minRestingHappiness: Double = 0.25
    public static let minRestingFullness: Double = 0.20

    public init(
        energy: Double = 0.90,
        happiness: Double = 0.85,
        fullness: Double = 0.80,
        bondXP: Int = 0,
        dailyStreak: Int = 1,
        lastInteractionDate: Date = Date(),
        lastDecayDate: Date? = nil,
        equippedAccessory: PetAccessory = .none,
        accessoryFitOffset: AccessoryFitOffset = .zero
    ) {
        self.energy = Self.clamp01(energy)
        self.happiness = Self.clamp01(happiness)
        self.fullness = Self.clamp01(fullness)
        self.bondXP = max(0, bondXP)
        self.dailyStreak = max(1, dailyStreak)
        self.lastInteractionDate = lastInteractionDate
        self.lastDecayDate = lastDecayDate
        self.equippedAccessory = equippedAccessory
        self.accessoryFitOffset = accessoryFitOffset
        self.accessoryFitOffset.sanitize()
        if !self.equippedAccessory.isUnlocked(at: self.bondLevel) {
            self.equippedAccessory = .none
        }
    }

    private enum CodingKeys: String, CodingKey {
        case energy
        case happiness
        case fullness
        case bondXP
        case dailyStreak
        case lastInteractionDate
        case lastDecayDate
        case equippedAccessory
        case accessoryFitOffset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let energy = try c.decodeIfPresent(Double.self, forKey: .energy) ?? 0.90
        let happiness = try c.decodeIfPresent(Double.self, forKey: .happiness) ?? 0.85
        let fullness = try c.decodeIfPresent(Double.self, forKey: .fullness) ?? 0.80
        let bondXP = try c.decodeIfPresent(Int.self, forKey: .bondXP) ?? 0
        let dailyStreak = try c.decodeIfPresent(Int.self, forKey: .dailyStreak) ?? 1
        let lastInteractionDate = try c.decodeIfPresent(Date.self, forKey: .lastInteractionDate) ?? Date()
        let lastDecayDate = try c.decodeIfPresent(Date.self, forKey: .lastDecayDate)
        let equippedAccessory = try c.decodeIfPresent(PetAccessory.self, forKey: .equippedAccessory) ?? .none
        let fitOffset = try c.decodeIfPresent(AccessoryFitOffset.self, forKey: .accessoryFitOffset) ?? .zero
        self.init(
            energy: energy,
            happiness: happiness,
            fullness: fullness,
            bondXP: bondXP,
            dailyStreak: dailyStreak,
            lastInteractionDate: lastInteractionDate,
            lastDecayDate: lastDecayDate,
            equippedAccessory: equippedAccessory,
            accessoryFitOffset: fitOffset
        )
    }

    /// Reference timestamp for the next `applyTimeDecay` call so repeated loads never double-decay.
    public var effectiveDecayAnchor: Date {
        if let lastDecayDate, lastDecayDate > lastInteractionDate {
            return lastDecayDate
        }
        return lastInteractionDate
    }

    /// Bond level starts at 1 and increases every 50 XP.
    public var bondLevel: Int {
        1 + max(0, bondXP) / 50
    }

    /// Fractional progress (0...1) toward the next Bond Level.
    public var xpProgressInCurrentLevel: Double {
        Double(max(0, bondXP) % 50) / 50.0
    }

    /// All accessories currently unlocked for this pet's Bond Level.
    public var unlockedAccessories: [PetAccessory] {
        PetAccessory.allCases.filter { $0.isUnlocked(at: bondLevel) }
    }

    /// Gentle, non-punishing mood label derived from current care stats.
    public var moodLabel: String {
        if energy < 0.28 {
            return "Sleepy"
        }
        if happiness >= 0.85 && energy >= 0.65 {
            return "Ecstatic"
        }
        if fullness < 0.30 {
            return "Snacky"
        }
        if happiness >= 0.65 {
            return "Happy"
        }
        return "Cozy"
    }

    /// Applies gentle time-based decay between `previous` and `now`.
    /// Never drops below soft cozy floors so pets never feel punished.
    public mutating func applyTimeDecay(since previous: Date, now: Date = Date()) {
        let elapsed = now.timeIntervalSince(previous)
        guard elapsed.isFinite, elapsed > 0 else { return }
        let hours = elapsed / 3600.0

        energy = max(Self.minRestingEnergy, Self.clamp01(energy - hours * 0.06))
        fullness = max(Self.minRestingFullness, Self.clamp01(fullness - hours * 0.08))
        happiness = max(Self.minRestingHappiness, Self.clamp01(happiness - hours * 0.04))
        if let existing = lastDecayDate {
            lastDecayDate = max(existing, now)
        } else {
            lastDecayDate = now
        }
    }

    public mutating func recordPetted(now: Date = Date(), calendar: Calendar = .current) {
        happiness = Self.clamp01(happiness + 0.12)
        energy = Self.clamp01(energy + 0.02)
        bondXP += 8
        touchInteraction(at: now, calendar: calendar)
    }

    public mutating func recordTreatEaten(now: Date = Date(), calendar: Calendar = .current) {
        fullness = Self.clamp01(fullness + 0.28)
        happiness = Self.clamp01(happiness + 0.10)
        energy = Self.clamp01(energy + 0.08)
        bondXP += 12
        touchInteraction(at: now, calendar: calendar)
    }

    public mutating func recordBallCaught(now: Date = Date(), calendar: Calendar = .current) {
        happiness = Self.clamp01(happiness + 0.14)
        energy = max(Self.minRestingEnergy, Self.clamp01(energy - 0.04))
        fullness = max(Self.minRestingFullness, Self.clamp01(fullness - 0.02))
        bondXP += 10
        touchInteraction(at: now, calendar: calendar)
    }

    public mutating func recordBubblePopped(now: Date = Date(), calendar: Calendar = .current) {
        happiness = Self.clamp01(happiness + 0.07)
        energy = max(Self.minRestingEnergy, Self.clamp01(energy - 0.01))
        bondXP += 5
        touchInteraction(at: now, calendar: calendar)
    }

    public mutating func recordLaserPounced(now: Date = Date(), calendar: Calendar = .current) {
        happiness = Self.clamp01(happiness + 0.08)
        energy = max(Self.minRestingEnergy, Self.clamp01(energy - 0.02))
        bondXP += 6
        touchInteraction(at: now, calendar: calendar)
    }

    public mutating func recordNap(seconds: TimeInterval, now: Date = Date()) {
        guard seconds.isFinite, seconds > 0 else { return }
        let minutes = seconds / 60.0
        energy = Self.clamp01(energy + minutes * 0.20)
        happiness = Self.clamp01(happiness + min(0.06, minutes * 0.02))
        if let existing = lastDecayDate {
            lastDecayDate = max(existing, now)
        } else {
            lastDecayDate = now
        }
    }

    /// Equips an accessory if unlocked at the current Bond Level. Returns `true` on success.
    @discardableResult
    public mutating func equipAccessory(_ accessory: PetAccessory) -> Bool {
        guard accessory.isUnlocked(at: bondLevel) else { return false }
        equippedAccessory = accessory
        return true
    }

    public mutating func sanitize() {
        energy = Self.clamp01(energy)
        happiness = Self.clamp01(happiness)
        fullness = Self.clamp01(fullness)
        bondXP = max(0, bondXP)
        dailyStreak = max(1, dailyStreak)
        accessoryFitOffset.sanitize()
        if !equippedAccessory.isUnlocked(at: bondLevel) {
            equippedAccessory = .none
        }
    }

    private mutating func touchInteraction(at now: Date, calendar: Calendar) {
        if calendar.isDate(lastInteractionDate, inSameDayAs: now) {
            dailyStreak = max(1, dailyStreak)
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                  calendar.isDate(lastInteractionDate, inSameDayAs: yesterday) {
            dailyStreak = max(1, dailyStreak) + 1
        } else if now > lastInteractionDate {
            dailyStreak = 1
        }
        if now >= lastInteractionDate {
            lastInteractionDate = now
        }
        if let existing = lastDecayDate {
            lastDecayDate = max(existing, now)
        } else {
            lastDecayDate = now
        }
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }
}
