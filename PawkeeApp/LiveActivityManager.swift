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
    private var currentPetID: String?
    private var currentPetName: String?
    private var operationToken: UInt64 = 0

    init() {
        if let existing = Activity<PawkeeActivityAttributes>.activities.first {
            currentActivityID = existing.id
            currentPetID = existing.attributes.petId
            currentPetName = existing.attributes.petName
        }
    }

    var isActive: Bool {
        if let id = currentActivityID,
           let match = Activity<PawkeeActivityAttributes>.activities.first(where: { $0.id == id }) {
            currentPetID = match.attributes.petId
            currentPetName = match.attributes.petName
            return true
        }
        if let existing = Activity<PawkeeActivityAttributes>.activities.first {
            currentActivityID = existing.id
            currentPetID = existing.attributes.petId
            currentPetName = existing.attributes.petName
            return true
        }
        currentActivityID = nil
        currentPetID = nil
        currentPetName = nil
        return false
    }

    /// Starts (or replaces) the Dynamic Island Live Activity. Returns an error message on failure, or `nil` on success.
    @discardableResult
    func start(profile: PetProfile, store: PawkeeStore) async -> String? {
        operationToken &+= 1
        let token = operationToken

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            currentActivityID = nil
            currentPetID = nil
            currentPetName = nil
            return "Enable Live Activities in iOS Settings → Pawkee"
        }

        // Await ending any stale activities BEFORE requesting a new one so we never race with iOS limits
        let staleActivities = Activity<PawkeeActivityAttributes>.activities
        currentActivityID = nil
        currentPetID = nil
        currentPetName = nil
        for activity in staleActivities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        // Abort if a newer start/stop superseded this call while awaiting cleanup
        guard operationToken == token else { return nil }

        let thumbData = makeCompactThumbnail(for: profile, store: store)
        let attributes = PawkeeActivityAttributes(
            petName: profile.name,
            petId: profile.id.uuidString,
            thumbnailPNG: thumbData
        )
        let care = store.careState(for: profile.id)
        let state = PawkeeActivityAttributes.ContentState(
            mood: care.moodLabel,
            statusText: "Exploring your screen",
            emoji: "🐾",
            energy: care.energy
        )
        let content = ActivityContent(state: state, staleDate: nil)
        do {
            let created = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            currentActivityID = created.id
            currentPetID = profile.id.uuidString
            currentPetName = profile.name
            return nil
        } catch {
            currentActivityID = nil
            currentPetID = nil
            currentPetName = nil
            return "Live Activity failed: \(error.localizedDescription)"
        }
    }

    func refreshIfActive(profile: PetProfile, store: PawkeeStore) async {
        guard isActive,
              currentPetID != profile.id.uuidString || currentPetName != profile.name
        else { return }
        _ = await start(profile: profile, store: store)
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

    func stop() async {
        operationToken &+= 1
        currentActivityID = nil
        currentPetID = nil
        currentPetName = nil
        // Capture current activities before awaiting so we never end a newer activity started later
        let activitiesToEnd = Activity<PawkeeActivityAttributes>.activities
        for activity in activitiesToEnd {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// ActivityKit enforces a 4 KB total payload limit for serialized attributes + ContentState.
    /// Because Codable Data expands by ~33% when Base64-encoded in JSON, we keep the raw 1x PNG
    /// <= 2400 bytes (~3200 bytes Base64) and preserve the pet's aspect ratio.
    private func makeCompactThumbnail(for profile: PetProfile, store: PawkeeStore) -> Data? {
        guard let cg = store.cgImage(for: profile, pose: .idle),
              cg.width > 0, cg.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false

        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        for side in [44.0, 36.0, 30.0, 24.0] {
            let targetSize = CGSize(width: side, height: side)
            let drawRect: CGRect
            if aspect >= 1.0 {
                let h = side / aspect
                drawRect = CGRect(x: 0, y: (side - h) * 0.5, width: side, height: h)
            } else {
                let w = side * aspect
                drawRect = CGRect(x: (side - w) * 0.5, y: 0, width: w, height: side)
            }
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            let uiImg = renderer.image { _ in
                UIImage(cgImage: cg).draw(in: drawRect)
            }
            if let png = uiImg.pngData(), png.count <= 2400 {
                return png
            }
        }
        return nil
    }
}
#else
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    var isActive: Bool { false }
    @discardableResult
    func start(profile: PetProfile, store: PawkeeStore) async -> String? { nil }
    func refreshIfActive(profile: PetProfile, store: PawkeeStore) async {}
    func update(mood: String, statusText: String, emoji: String, energy: Double) {}
    func stop() async {}
}
#endif
