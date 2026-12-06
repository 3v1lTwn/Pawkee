import Foundation

/// Lightweight snapshot shared between the Pawkee app and PawkeeWidget (Home Screen, Lock Screen & Dynamic Island).
public struct PawkeeWidgetSnapshot: Codable, Equatable, Sendable {
    public var petName: String
    public var statusText: String
    public var emoji: String
    public var idlePoseFileName: String?
    public var updatedAt: Date

    public init(
        petName: String = "Mochi",
        statusText: String = "Ready to play",
        emoji: String = "🐾",
        idlePoseFileName: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.petName = petName
        self.statusText = statusText
        self.emoji = emoji
        self.idlePoseFileName = idlePoseFileName
        self.updatedAt = updatedAt
    }

    public static let appGroupIdentifier = "group.com.3v1ltwn.pawkee"
    private static let storageKey = "pawkee.widget.snapshot.v1"

    public static func save(_ snapshot: PawkeeWidgetSnapshot) {
        let defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public static func load() -> PawkeeWidgetSnapshot {
        let defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PawkeeWidgetSnapshot.self, from: data) {
            return decoded
        }
        return PawkeeWidgetSnapshot()
    }
}
