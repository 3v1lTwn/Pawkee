import Foundation
import PawkeeCore

#if os(iOS) && canImport(ActivityKit)
import ActivityKit

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var currentActivityID: String?

    var isActive: Bool { currentActivityID != nil }

    func start(petName: String, petId: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if currentActivityID != nil {
            update(mood: "Happy", statusText: "Roaming around", emoji: "🐾", energy: 0.9)
            return
        }
        let attributes = PawkeeActivityAttributes(petName: petName, petId: petId)
        let state = PawkeeActivityAttributes.ContentState(
            mood: "Playful",
            statusText: "Exploring your screen",
            emoji: "🐾",
            energy: 0.92
        )
        let content = ActivityContent(state: state, staleDate: nil)
        if let created = try? Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        ) {
            currentActivityID = created.id
        }
    }

    func update(mood: String, statusText: String, emoji: String, energy: Double) {
        guard let targetID = currentActivityID else { return }
        let state = PawkeeActivityAttributes.ContentState(
            mood: mood,
            statusText: statusText,
            emoji: emoji,
            energy: energy
        )
        Task.detached {
            guard let activity = Activity<PawkeeActivityAttributes>.activities.first(where: { $0.id == targetID }) else {
                return
            }
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func stop() {
        guard let targetID = currentActivityID else { return }
        currentActivityID = nil
        Task.detached {
            guard let activity = Activity<PawkeeActivityAttributes>.activities.first(where: { $0.id == targetID }) else {
                return
            }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#else
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    var isActive: Bool { false }
    func start(petName: String, petId: String) {}
    func update(mood: String, statusText: String, emoji: String, energy: Double) {}
    func stop() {}
}
#endif
