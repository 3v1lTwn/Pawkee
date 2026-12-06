import Foundation
import PawkeeCore

#if os(iOS) && canImport(ActivityKit)
import ActivityKit

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var currentActivity: Activity<PawkeeActivityAttributes>?

    var isActive: Bool { currentActivity != nil }

    func start(petName: String, petId: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if currentActivity != nil {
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
        currentActivity = try? Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        )
    }

    func update(mood: String, statusText: String, emoji: String, energy: Double) {
        guard let activity = currentActivity else { return }
        let state = PawkeeActivityAttributes.ContentState(
            mood: mood,
            statusText: statusText,
            emoji: emoji,
            energy: energy
        )
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func stop() {
        guard let activity = currentActivity else { return }
        currentActivity = nil
        Task {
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
