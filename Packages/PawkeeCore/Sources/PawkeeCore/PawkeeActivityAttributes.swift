import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Shared ActivityKit attributes for Pawkee's Dynamic Island & Lock Screen Live Activity.
public struct PawkeeActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var mood: String
        public var statusText: String
        public var emoji: String
        public var energy: Double // 0.0 ... 1.0

        public init(mood: String, statusText: String, emoji: String, energy: Double) {
            self.mood = mood
            self.statusText = statusText
            self.emoji = emoji
            self.energy = energy
        }
    }

    public var petName: String
    public var petId: String
    /// Compact transparent PNG thumbnail (~64-96px) so the user's real pet appears in Dynamic Island
    /// even without a paid App Group entitlement!
    public var thumbnailPNG: Data?

    public init(petName: String, petId: String, thumbnailPNG: Data? = nil) {
        self.petName = petName
        self.petId = petId
        self.thumbnailPNG = thumbnailPNG
    }
}
#endif
