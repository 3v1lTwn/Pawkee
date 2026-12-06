import Foundation
import PawkeeCore

#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import CoreGraphics
import UIKit

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var currentActivityID: String?

    var isActive: Bool { currentActivityID != nil }

    func start(profile: PetProfile, store: PawkeeStore) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if currentActivityID != nil {
            update(mood: "Happy", statusText: "Roaming around", emoji: "🐾", energy: 0.9)
            return
        }
        let thumbData = makeCompactThumbnail(for: profile, store: store)
        let attributes = PawkeeActivityAttributes(
            petName: profile.name,
            petId: profile.id.uuidString,
            thumbnailPNG: thumbData
        )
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

    /// ActivityKit enforces a ~4 KB payload limit for attributes, so we downscale the cutout to 44×44 PNG.
    private func makeCompactThumbnail(for profile: PetProfile, store: PawkeeStore) -> Data? {
        guard let cg = store.cgImage(for: profile, pose: .idle) else { return nil }
        let targetSize = CGSize(width: 44, height: 44)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let uiImg = renderer.image { _ in
            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let png = uiImg.pngData(), png.count <= 3400 else { return nil }
        return png
    }
}
#else
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    var isActive: Bool { false }
    func start(profile: PetProfile, store: PawkeeStore) {}
    func update(mood: String, statusText: String, emoji: String, energy: Double) {}
    func stop() {}
}
#endif
