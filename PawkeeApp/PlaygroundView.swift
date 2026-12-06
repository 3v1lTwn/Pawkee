import PawkeeCore
import PhotosUI
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

enum RoomTheme: String, CaseIterable, Identifiable {
    case cozyLoft = "Cozy Loft"
    case midnight = "Midnight"
    case sunnyPark = "Sunny Park"
    case autoSky = "Auto Sky"

    private static let defaultsKey = "pawkee.roomTheme.v1"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .cozyLoft: return "lamp.floor.fill"
        case .midnight: return "moon.stars.fill"
        case .sunnyPark: return "sun.max.fill"
        case .autoSky: return "sun.horizon.fill"
        }
    }

    static func loadSaved() -> RoomTheme {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let saved = RoomTheme(rawValue: raw) else {
            return .cozyLoft
        }
        return saved
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }
}

@MainActor
@Observable
final class PlaygroundSimulation {
    // High-frequency 60fps simulation state MUST be @ObservationIgnored so TimelineView/Canvas
    // never triggers 60-120Hz full SwiftUI view-tree re-evaluations (which caused lag/black-screen freezes).
    @ObservationIgnored var engines: [UUID: PetBehaviorEngine] = [:]
    @ObservationIgnored var activePetIDs: [UUID] = [PetProfile.builtInDefaultID]
    @ObservationIgnored var primaryPetID: UUID = PetProfile.builtInDefaultID
    @ObservationIgnored var screenBounds: CGRect
    @ObservationIgnored var perchSurfaces: [CGRect] = []
    @ObservationIgnored var detectedCameraSurfaces: [DetectedCameraSurface] = []
    @ObservationIgnored private var isCameraSurfaceMode = false
    @ObservationIgnored private var previousHandRects: [String: CGRect] = [:]
    @ObservationIgnored var activeToy: PetToyEngine?
    @ObservationIgnored var particles: [FloatingParticle] = []
    @ObservationIgnored var bubbles: [FloatingBubble] = []
    @ObservationIgnored var laserLocation: CGPoint?
    @ObservationIgnored var laserTrail: [LaserTrailPoint] = []

    // Only low-frequency HUD/button state is observed by SwiftUI!
    var isLaserActive = false
    var isPaused = false
    var isSleepingUI = false
    var liveActivityEnabled = false
    var liveActivityNotice: String?
    var statusLabel = "Exploring"
    var statusEmoji = "🐾"

    @ObservationIgnored private var pettings: [UUID: PettingDetector] = [:]
    @ObservationIgnored private var greetingCooldowns: [String: TimeInterval] = [:]
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var lastTouchTime: TimeInterval = 0
    @ObservationIgnored private var dragStartLocation: CGPoint?
    @ObservationIgnored private var maxDragDistance: CGFloat = 0
    @ObservationIgnored private var pendingDragPetID: UUID?
    @ObservationIgnored private var pendingToyDrag = false
    @ObservationIgnored private(set) var draggedPetID: UUID?
    @ObservationIgnored private var isDraggingToy = false
    @ObservationIgnored private var dragOffset: CGPoint = .zero
    @ObservationIgnored private var touchTarget: CGPoint?
    @ObservationIgnored private var hapticsEnabled = true
    @ObservationIgnored private var lastSyncedStatusKey = ""
    @ObservationIgnored private var napSecondsBuffers: [UUID: TimeInterval] = [:]
    @ObservationIgnored private var stepRotationIndex: Int = 0
    @ObservationIgnored private var hasAppliedRealBounds = false
    @ObservationIgnored private var laserPounceCooldown: TimeInterval = 0
    @ObservationIgnored private var laserMovedSincePounce = true
    @ObservationIgnored private var lastPouncedLaserLocation: CGPoint?

    var primaryEngine: PetBehaviorEngine {
        engines[primaryPetID] ?? engines[activePetIDs.first ?? PetProfile.builtInDefaultID] ?? PetBehaviorEngine(screenBounds: screenBounds)
    }

    var allPetsSleeping: Bool {
        let active = activePetIDs.compactMap { engines[$0] }
        return !active.isEmpty && active.allSatisfy { $0.state == .sleeping }
    }

    struct FloatingParticle: Identifiable {
        let id = UUID()
        let symbol: String
        var x: CGFloat
        var y: CGFloat
        var age: Double = 0
        let maxAge: Double = 1.15
    }

    struct FloatingBubble: Identifiable {
        let id = UUID()
        var x: CGFloat
        var y: CGFloat
        var radius: CGFloat
        var vy: CGFloat
        var wobblePhase: Double
        var wobbleAmp: CGFloat
        var age: Double = 0
        let maxAge: Double = 11.0
    }

    struct LaserTrailPoint: Identifiable {
        let id = UUID()
        var x: CGFloat
        var y: CGFloat
        var age: Double = 0
        let maxAge: Double = 0.28
    }

    init(bounds: CGRect = CGRect(x: 0, y: 0, width: 390, height: 640), settings: PetSettings = PetSettings()) {
        self.screenBounds = bounds
        self.hapticsEnabled = settings.isHapticsEnabled
        self.liveActivityEnabled = LiveActivityManager.shared.isActive
        syncActivePets(ids: settings.resolvedActivePetIDs, primaryID: settings.selectedPetID, settings: settings)
    }

    private func scaledToySize(for petSize: CGFloat) -> CGFloat {
        max(18, min(52, petSize * 0.25))
    }

    func syncActivePets(ids: [UUID], primaryID: UUID, settings: PetSettings) {
        let resolved = ids.isEmpty ? [primaryID] : Array(ids.prefix(PetSettings.maxActivePets))
        activePetIDs = resolved
        primaryPetID = resolved.contains(primaryID) ? primaryID : resolved[0]

        let activeSet = Set(resolved)
        for existingID in Array(engines.keys) where !activeSet.contains(existingID) {
            engines.removeValue(forKey: existingID)
            pettings.removeValue(forKey: existingID)
            napSecondsBuffers.removeValue(forKey: existingID)
            let idStr = existingID.uuidString
            greetingCooldowns = greetingCooldowns.filter { !$0.key.contains(idStr) }
            if draggedPetID == existingID { draggedPetID = nil }
            if pendingDragPetID == existingID { pendingDragPetID = nil }
        }

        let effectiveMode: PetBehaviorMode = isLaserActive ? .followMouse : settings.behaviorMode
        for id in resolved {
            if var eng = engines[id] {
                eng.screenBounds = screenBounds
                eng.perchSurfaces = perchSurfaces
                eng.petSize = settings.petSize
                eng.movementSpeed = settings.movementSpeed
                eng.behaviorMode = effectiveMode
                eng.perchOnWindows = settings.isPerchOnWindowsEnabled
                eng.autonomousLiving = settings.isAutonomousLivingEnabled
                engines[id] = eng
            } else {
                var eng = PetBehaviorEngine(
                    screenBounds: screenBounds,
                    petSize: settings.petSize,
                    behaviorMode: effectiveMode,
                    movementSpeed: settings.movementSpeed,
                    seed: PetBehaviorEngine.deterministicSeed(for: id)
                )
                eng.perchSurfaces = perchSurfaces
                eng.perchOnWindows = settings.isPerchOnWindowsEnabled
                eng.autonomousLiving = settings.isAutonomousLivingEnabled
                // Place new pets with generous horizontal separation from already-active pets
                if resolved.count > 1 && screenBounds.width > settings.petSize {
                    let existingPositions = engines.values.map(\.position)
                    let spawnPos = PetBehaviorEngine.nextSpawnPosition(
                        existingPositions: existingPositions,
                        in: screenBounds,
                        petSize: eng.petSize
                    )
                    eng.setPosition(spawnPos)
                }
                engines[id] = eng
                pettings[id] = PettingDetector()
            }
        }
    }

    func applySettings(_ settings: PetSettings) {
        syncActivePets(ids: settings.resolvedActivePetIDs, primaryID: settings.selectedPetID, settings: settings)
        activeToy?.size = scaledToySize(for: settings.petSize)
        hapticsEnabled = settings.isHapticsEnabled
        SoundAndHapticsEngine.shared.applySettings(
            soundEnabled: settings.isSoundEffectsEnabled,
            hapticsEnabled: settings.isHapticsEnabled
        )
        if settings.behaviorMode != .followMouse {
            touchTarget = nil
        }
    }

    private func virtualShelves(for size: CGSize) -> [CGRect] {
        // Two staggered cozy wooden shelves for Living Mode leaping & climbing
        let shelfW = min(size.width * 0.46, 210)
        let leftShelf = CGRect(x: 18, y: size.height * 0.27, width: shelfW, height: 20)
        let rightShelf = CGRect(x: max(18, size.width - shelfW - 18), y: size.height * 0.50, width: shelfW, height: 20)
        return [leftShelf, rightShelf]
    }

    func setCameraSurfaceMode(_ enabled: Bool) {
        guard isCameraSurfaceMode != enabled else { return }
        isCameraSurfaceMode = enabled
        detectedCameraSurfaces.removeAll()
        previousHandRects.removeAll()
        let nextSurfaces = enabled ? [] : virtualShelves(for: screenBounds.size)
        perchSurfaces = nextSurfaces
        for id in activePetIDs {
            engines[id]?.perchSurfaces = nextSurfaces
        }
        activeToy?.perchSurfaces = nextSurfaces
    }

    func updateCameraSurfaces(_ surfaces: [DetectedCameraSurface]) {
        guard isCameraSurfaceMode else { return }

        // Gently carry any pet currently perched on a moving open palm
        var nextHandRects: [String: CGRect] = [:]
        for surface in surfaces where surface.kind == .hand {
            nextHandRects[surface.id] = surface.rect
            if let prevRect = previousHandRects[surface.id] {
                let dx = surface.rect.midX - prevRect.midX
                let dy = surface.rect.maxY - prevRect.maxY
                if hypot(dx, dy) > 0.4 && hypot(dx, dy) < 80 {
                    for id in activePetIDs where id != draggedPetID {
                        guard var eng = engines[id] else { continue }
                        let standingOnPrevHand =
                            abs(eng.position.y - prevRect.maxY) <= 12 &&
                            eng.petCenter.x >= prevRect.minX - 12 &&
                            eng.petCenter.x <= prevRect.maxX + 12
                        if standingOnPrevHand {
                            let newX = max(screenBounds.minX, min(screenBounds.maxX - eng.petSize, eng.position.x + dx))
                            let newY = max(screenBounds.minY, min(screenBounds.maxY - eng.petSize, eng.position.y + dy))
                            eng.setPosition(CGPoint(x: newX, y: newY))
                            engines[id] = eng
                        }
                    }
                }
            }
        }
        previousHandRects = nextHandRects

        detectedCameraSurfaces = surfaces
        let rects = surfaces.map(\.rect)
        perchSurfaces = rects
        for id in activePetIDs {
            engines[id]?.perchSurfaces = rects
        }
        activeToy?.perchSurfaces = rects
    }

    func updateBounds(_ size: CGSize) {
        guard size.width > 120, size.height > 180 else { return }
        let rect = CGRect(origin: .zero, size: size)
        screenBounds = rect

        let surfaces = isCameraSurfaceMode ? detectedCameraSurfaces.map(\.rect) : virtualShelves(for: size)
        perchSurfaces = surfaces

        for id in activePetIDs {
            engines[id]?.screenBounds = rect
            engines[id]?.perchSurfaces = surfaces
        }
        if !hasAppliedRealBounds {
            hasAppliedRealBounds = true
            if activePetIDs.count > 1 {
                let petSize = primaryEngine.petSize
                let positions = PetBehaviorEngine.spawnPositions(
                    count: activePetIDs.count,
                    in: rect,
                    petSize: petSize
                )
                for (idx, id) in activePetIDs.enumerated() where idx < positions.count {
                    guard var eng = engines[id] else { continue }
                    eng.setPosition(positions[idx])
                    engines[id] = eng
                }
            }
        }
        activeToy?.screenBounds = rect
        activeToy?.perchSurfaces = surfaces
    }

    func spawnToy(_ kind: PetToyKind) {
        if isPaused {
            isPaused = false
            lastTick = nil
        }
        if isLaserActive {
            isLaserActive = false
            laserLocation = nil
            laserTrail.removeAll()
        }
        activeToy = nil
        for id in activePetIDs {
            if engines[id]?.state == .sleeping {
                engines[id]?.wakeUp()
            }
        }
        let w = screenBounds.width
        let h = screenBounds.height
        let startX = max(40, min(w - 60, w * 0.5 + CGFloat.random(in: -90...90)))
        let startY = kind == .ball ? h * 0.72 : h * 0.55
        let vx: CGFloat = kind == .ball ? (Bool.random() ? 240 : -240) : 0
        let vy: CGFloat = kind == .ball ? 120 : 0
        let toySize = scaledToySize(for: primaryEngine.petSize)
        var toy = PetToyEngine(
            kind: kind,
            position: CGPoint(x: startX, y: startY),
            velocity: CGVector(dx: vx, dy: vy),
            screenBounds: screenBounds,
            size: toySize
        )
        toy.perchSurfaces = perchSurfaces
        activeToy = toy
        SoundAndHapticsEngine.shared.playHop()
        SoundAndHapticsEngine.shared.playImpact(.light)
    }

    func toggleLaser(settings: PetSettings) {
        if isPaused {
            isPaused = false
            lastTick = nil
        }
        cancelPendingGestures()
        isLaserActive.toggle()
        if isLaserActive {
            activeToy = nil
            for id in activePetIDs {
                if engines[id]?.state == .sleeping {
                    engines[id]?.wakeUp()
                }
                engines[id]?.behaviorMode = .followMouse
            }
            let w = screenBounds.width
            let primary = primaryEngine
            let initialX = max(40, min(w - 40, primary.petCenter.x > w * 0.5 ? w * 0.25 : w * 0.75))
            let initial = CGPoint(x: initialX, y: max(28, primary.floorY + 26))
            laserLocation = initial
            laserMovedSincePounce = true
            lastPouncedLaserLocation = nil
            laserTrail = [LaserTrailPoint(x: initial.x, y: initial.y)]
            SoundAndHapticsEngine.shared.playHop()
            SoundAndHapticsEngine.shared.playImpact(.light)
        } else {
            laserLocation = nil
            laserMovedSincePounce = true
            lastPouncedLaserLocation = nil
            laserTrail.removeAll()
            for id in activePetIDs {
                engines[id]?.behaviorMode = settings.behaviorMode
            }
            SoundAndHapticsEngine.shared.playImpact(.soft)
        }
    }

    func updateLaserHover(location: CGPoint, viewHeight: CGFloat) {
        guard isLaserActive, !isPaused else { return }
        let phys = CGPoint(x: location.x, y: viewHeight - location.y)
        setLaserLocation(phys)
    }

    private func setLaserLocation(_ phys: CGPoint) {
        laserLocation = phys
        if let prev = lastPouncedLaserLocation {
            if hypot(phys.x - prev.x, phys.y - prev.y) >= 14 {
                laserMovedSincePounce = true
            }
        } else {
            laserMovedSincePounce = true
        }
        appendLaserTrail(phys)
    }

    func spawnBubbles() {
        if isPaused {
            isPaused = false
            lastTick = nil
        }
        if isLaserActive {
            isLaserActive = false
            laserLocation = nil
            laserTrail.removeAll()
        }
        activeToy = nil
        for id in activePetIDs {
            if engines[id]?.state == .sleeping {
                engines[id]?.wakeUp()
            }
        }
        let w = max(200, screenBounds.width)
        let h = max(240, screenBounds.height)
        let count = Int.random(in: 5...7)
        for i in 0..<count {
            let spread = CGFloat(i + 1) / CGFloat(count + 1)
            let bx = max(32, min(w - 32, w * spread + CGFloat.random(in: -28...28)))
            let by = max(24, screenBounds.minY + CGFloat.random(in: (h * 0.08)...(h * 0.32)))
            bubbles.append(FloatingBubble(
                x: bx,
                y: by,
                radius: CGFloat.random(in: 17...27),
                vy: CGFloat.random(in: 22...38),
                wobblePhase: Double.random(in: 0...(Double.pi * 2)),
                wobbleAmp: CGFloat.random(in: 12...24)
            ))
        }
        SoundAndHapticsEngine.shared.playHop()
        SoundAndHapticsEngine.shared.playImpact(.light)
    }

    private func bestBubbleTarget(for eng: PetBehaviorEngine, excluding claimedIDs: Set<UUID>) -> (id: UUID, point: CGPoint)? {
        guard !bubbles.isEmpty else { return nil }
        let maxReachY = eng.position.y + eng.petSize * 2.45
        let reachable = bubbles.filter { $0.y <= maxReachY }
        let pool = reachable.isEmpty ? bubbles : reachable
        let unclaimed = pool.filter { !claimedIDs.contains($0.id) }
        let candidates = unclaimed.isEmpty ? pool : unclaimed
        let best = candidates.min { a, b in
            let distA = hypot(a.x - eng.petCenter.x, (a.y - eng.petCenter.y) * 1.4)
            let distB = hypot(b.x - eng.petCenter.x, (b.y - eng.petCenter.y) * 1.4)
            return distA < distB
        }
        return best.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }
    }

    private func availableShelves(for petID: UUID, engine eng: PetBehaviorEngine) -> [CGRect] {
        guard activePetIDs.count > 1, !perchSurfaces.isEmpty else {
            return perchSurfaces
        }
        return perchSurfaces.filter { shelf in
            // Never remove a shelf the pet is already on or above (prevents mid-air fall-through)
            if eng.position.y >= shelf.maxY - 4 {
                return true
            }
            // Wide shelves can comfortably hold 2 pets
            if shelf.width >= eng.petSize * 1.85 {
                return true
            }
            // Avoid leaping onto a narrow shelf already occupied by another pet
            let occupiedByOther = activePetIDs.contains { otherID in
                guard otherID != petID, let other = engines[otherID] else { return false }
                let onShelfY = abs(other.position.y - shelf.maxY) < 8
                let onShelfX = other.petCenter.x >= shelf.minX && other.petCenter.x <= shelf.maxX
                return onShelfY && onShelfX
            }
            return !occupiedByOther
        }
    }

    func handleShake(settings: PetSettings) {
        guard !isPaused, settings.isMotionPhysicsEnabled else { return }

        // If any active pet is sleeping, wake them with a happy hop!
        var wokeAny = false
        for id in activePetIDs {
            if var eng = engines[id], eng.state == .sleeping {
                let events = eng.handleClick()
                engines[id] = eng
                if settings.showParticles {
                    emitParticles(events, from: eng)
                }
                wokeAny = true
            }
        }
        if wokeAny {
            SoundAndHapticsEngine.shared.playHop()
            SoundAndHapticsEngine.shared.playImpact(.medium)
            return
        }

        // Otherwise, spawn a surprise treat if no toy is active, or give the active toy a playful bounce!
        if activeToy == nil || activeToy?.isActive == false {
            spawnToy(.treat)
            SoundAndHapticsEngine.shared.playImpact(.medium)
        } else if var toy = activeToy, !toy.isDragged {
            toy.velocity.dy = max(toy.velocity.dy, 420)
            toy.velocity.dx += CGFloat.random(in: -140...140)
            activeToy = toy
            SoundAndHapticsEngine.shared.playBounce()
            SoundAndHapticsEngine.shared.playImpact(.light)
        }
    }

    private func appendLaserTrail(_ point: CGPoint) {
        if let last = laserTrail.last, hypot(last.x - point.x, last.y - point.y) < 5 {
            return
        }
        laserTrail.append(LaserTrailPoint(x: point.x, y: point.y))
        if laserTrail.count > 16 {
            laserTrail.removeFirst(laserTrail.count - 16)
        }
    }

    func toggleSleep() {
        if isPaused {
            isPaused = false
            lastTick = nil
        }
        let shouldWake = allPetsSleeping
        for id in activePetIDs {
            guard var eng = engines[id] else { continue }
            if shouldWake {
                if eng.state == .sleeping { eng.wakeUp() }
            } else {
                if eng.state != .sleeping { eng.toggleSleep() }
            }
            engines[id] = eng
        }
        haptic(.soft)
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            cancelPendingGestures()
            statusLabel = "Paused"
            statusEmoji = "⏸️"
            lastSyncedStatusKey = "paused"
        } else {
            lastTick = nil
            lastSyncedStatusKey = ""
        }
        haptic(.soft)
    }

    func toggleLiveActivity(for profile: PetProfile, store: PawkeeStore) {
        #if os(iOS)
        haptic(.medium)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if LiveActivityManager.shared.isActive {
                await LiveActivityManager.shared.stop()
                self.liveActivityEnabled = LiveActivityManager.shared.isActive
                self.liveActivityNotice = nil
            } else {
                let error = await LiveActivityManager.shared.start(profile: profile, store: store)
                self.liveActivityEnabled = LiveActivityManager.shared.isActive
                if let error {
                    self.showLiveActivityNotice(error)
                } else {
                    self.liveActivityNotice = nil
                }
            }
        }
        #endif
    }

    func refreshLiveActivityIfNeeded(for profile: PetProfile, store: PawkeeStore) {
        #if os(iOS)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await LiveActivityManager.shared.refreshIfActive(profile: profile, store: store)
            self.liveActivityEnabled = LiveActivityManager.shared.isActive
        }
        #endif
    }

    private func showLiveActivityNotice(_ message: String) {
        liveActivityNotice = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.liveActivityNotice == message {
                self?.liveActivityNotice = nil
            }
        }
    }

    private func cancelPendingGestures() {
        dragStartLocation = nil
        maxDragDistance = 0
        pendingDragPetID = nil
        pendingToyDrag = false
        if isDraggingToy {
            isDraggingToy = false
            activeToy?.endDrag()
        }
        if let petID = draggedPetID {
            draggedPetID = nil
            engines[petID]?.endDrag()
        }
    }

    func step(at date: Date, settings: PetSettings, store: PawkeeStore, tiltX: CGFloat = 0) {
        guard !isPaused else {
            lastTick = date
            return
        }
        let dt: TimeInterval
        if let prev = lastTick {
            dt = min(0.05, max(0.001, date.timeIntervalSince(prev)))
        } else {
            dt = 1.0 / 60.0
        }
        lastTick = date

        if activePetIDs != settings.resolvedActivePetIDs || primaryPetID != settings.selectedPetID {
            syncActivePets(ids: settings.resolvedActivePetIDs, primaryID: settings.selectedPetID, settings: settings)
        }

        // Step active toy (with optional CoreMotion tilt gravity on iOS)
        if var toy = activeToy {
            let tiltAccel: CGFloat = (settings.isMotionPhysicsEnabled && !toy.isDragged && abs(tiltX) > 0.01)
                ? tiltX * 680
                : 0
            let toyEvents = toy.step(dt: dt, horizontalAcceleration: tiltAccel)
            if toyEvents.contains(.bounced) {
                SoundAndHapticsEngine.shared.playBounce()
                SoundAndHapticsEngine.shared.playBounceHaptic()
            }
            activeToy = toy.isActive ? toy : nil
        }

        if laserPounceCooldown > 0 {
            laserPounceCooldown = max(0, laserPounceCooldown - dt)
        }

        let cursor = (settings.behaviorMode == .followMouse) ? touchTarget : nil
        let activeLaser = isLaserActive ? laserLocation : nil
        let desiredMode: PetBehaviorMode = isLaserActive ? .followMouse : settings.behaviorMode

        // Step every active pet simultaneously using a rotating order for fair multi-pet contention
        let petCount = activePetIDs.count
        let orderedIDs: [UUID]
        if petCount > 1 {
            let offset = stepRotationIndex % petCount
            stepRotationIndex &+= 1
            orderedIDs = Array(activePetIDs[offset...]) + Array(activePetIDs[..<offset])
        } else {
            orderedIDs = activePetIDs
        }

        var claimedBubbleIDs = Set<UUID>()
        for id in orderedIDs {
            guard var eng = engines[id] else { continue }
            if eng.behaviorMode != desiredMode {
                eng.behaviorMode = desiredMode
            }
            eng.perchSurfaces = availableShelves(for: id, engine: eng)
            eng.otherPetPositions = activePetIDs.compactMap { otherID in
                otherID == id ? nil : engines[otherID]?.petCenter
            }
            let toyCenter = (activeToy?.isActive == true) ? activeToy?.center : nil
            let toyKind = activeToy?.kind ?? .ball
            let canCatchToy = activeToy?.canBeCaught(by: id) ?? false
            let bubblePick = (activeLaser == nil && toyCenter == nil)
                ? bestBubbleTarget(for: eng, excluding: claimedBubbleIDs)
                : nil
            if let bubblePick {
                claimedBubbleIDs.insert(bubblePick.id)
            }
            let events = eng.step(
                dt: dt,
                cursorLocation: cursor,
                toyLocation: toyCenter,
                toyKind: toyKind,
                toyCanBeCaught: canCatchToy,
                laserLocation: activeLaser,
                bubbleLocation: bubblePick?.point
            )

            if settings.showParticles {
                emitParticles(events, from: eng)
            }
            if events.contains(.caughtToy), var toy = activeToy, toy.canBeCaught(by: id) {
                let caughtKind = toy.kind
                if toy.handlePetCatch(petFacing: eng.facing, catcherID: id) {
                    activeToy = toy.isActive ? toy : nil
                    if caughtKind == .treat {
                        SoundAndHapticsEngine.shared.playCrunch()
                        SoundAndHapticsEngine.shared.playImpact(.light)
                        store.recordTreatEaten(for: id)
                    } else {
                        SoundAndHapticsEngine.shared.playBounce()
                        SoundAndHapticsEngine.shared.playBounceHaptic()
                        store.recordBallCaught(for: id)
                    }
                }
            }
            if events.contains(.landed) {
                SoundAndHapticsEngine.shared.playImpact(.soft)
            }

            // Laser pounce detection (shared cooldown across pets — only when pet actually reaches the dot!)
            if isLaserActive,
               laserMovedSincePounce,
               laserPounceCooldown <= 0,
               eng.state != .happy,
               eng.state != .sleeping,
               let laser = laserLocation {
                let dx = abs(eng.petCenter.x - laser.x)
                let dy = abs(eng.petCenter.y - laser.y)
                let horizontalReach = max(28, eng.petSize * 0.34)
                let verticalReach = max(46, eng.petSize * 0.55)
                if dx <= horizontalReach && dy <= verticalReach {
                    laserPounceCooldown = 0.65
                    laserMovedSincePounce = false
                    lastPouncedLaserLocation = laser
                    eng.triggerQuickPounce(towardX: laser.x)
                    if settings.showParticles {
                        particles.append(FloatingParticle(symbol: "✨", x: laser.x, y: laser.y + 16))
                    }
                    SoundAndHapticsEngine.shared.playHop()
                    SoundAndHapticsEngine.shared.playImpact(.light)
                    store.recordLaserPounced(for: id)
                }
            }

            engines[id] = eng
        }

        // Friendly pet-to-pet ❤️ greeting when two active pets meet closely on the same floor/shelf!
        stepPetGreetings(dt: dt, showParticles: settings.showParticles)

        laserTrail = laserTrail.compactMap { pt in
            var next = pt
            next.age += dt
            return next.age < next.maxAge ? next : nil
        }

        // Floating bubbles physics & per-pet pop detection (closest pet gets care credit)
        if !bubbles.isEmpty {
            let petHitEntries: [(id: UUID, rect: CGRect, center: CGPoint)] = activePetIDs.compactMap { id in
                guard let eng = engines[id] else { return nil }
                let rect = CGRect(
                    x: eng.position.x - 10,
                    y: eng.position.y - 10,
                    width: eng.petSize + 20,
                    height: eng.petSize + 20
                )
                return (id: id, rect: rect, center: eng.petCenter)
            }
            var remainingBubbles: [FloatingBubble] = []
            for var b in bubbles {
                b.age += dt
                b.y += b.vy * CGFloat(dt)
                b.wobblePhase += dt * 2.4
                b.x += sin(b.wobblePhase) * b.wobbleAmp * CGFloat(dt)
                if b.age >= b.maxAge || b.y > screenBounds.maxY + 40 {
                    continue
                }
                let pt = CGPoint(x: b.x, y: b.y)
                let pad = b.radius * 0.65
                let poppedBy = petHitEntries
                    .filter { $0.rect.insetBy(dx: -pad, dy: -pad).contains(pt) }
                    .min { hypot($0.center.x - pt.x, $0.center.y - pt.y) < hypot($1.center.x - pt.x, $1.center.y - pt.y) }
                if let poppedBy {
                    if settings.showParticles {
                        particles.append(FloatingParticle(symbol: "✨", x: b.x, y: b.y))
                    }
                    SoundAndHapticsEngine.shared.playPop()
                    SoundAndHapticsEngine.shared.playImpact(.light)
                    store.recordBubblePopped(for: poppedBy.id)
                    continue
                }
                remainingBubbles.append(b)
            }
            bubbles = remainingBubbles
        }

        let sleepingNow = allPetsSleeping
        if isSleepingUI != sleepingNow {
            isSleepingUI = sleepingNow
        }

        // Cozy nap energy recharge independently for EVERY active pet
        for id in activePetIDs {
            guard let eng = engines[id] else { continue }
            if eng.state == .sleeping {
                let nextBuf = (napSecondsBuffers[id] ?? 0) + dt
                if nextBuf >= 5.0 {
                    store.recordNap(seconds: nextBuf, for: id)
                    napSecondsBuffers[id] = 0
                } else {
                    napSecondsBuffers[id] = nextBuf
                }
            } else if let pending = napSecondsBuffers[id], pending > 0 {
                store.recordNap(seconds: pending, for: id)
                napSecondsBuffers[id] = 0
            }
        }
        let primary = primaryEngine

        particles = particles.compactMap { p in
            var q = p
            q.age += dt
            return q.age < q.maxAge ? q : nil
        }

        let activeToyKind = (activeToy?.isActive == true) ? activeToy?.kind : nil
        let careMood = store.careState.moodLabel
        let energyBucket = Int((store.careState.energy * 20.0).rounded())
        let hasBubbles = !bubbles.isEmpty
        let statusKey = "\(primary.state.rawValue)|\(activeToyKind?.rawValue ?? "none")|\(isLaserActive)|\(hasBubbles)|\(careMood)|\(energyBucket)|\(activePetIDs.count)"
        if statusKey != lastSyncedStatusKey {
            lastSyncedStatusKey = statusKey
            let (mood, status, emoji) = statusTuple(for: primary.state, toyKind: activeToyKind, careMood: careMood)
            statusLabel = status
            statusEmoji = emoji
            store.syncWidgetSnapshot(status: status, emoji: emoji)
            if liveActivityEnabled {
                LiveActivityManager.shared.update(
                    mood: careMood.isEmpty ? mood : careMood,
                    statusText: status,
                    emoji: emoji,
                    energy: store.careState.energy
                )
            }
        }
    }

    private func stepPetGreetings(dt: TimeInterval, showParticles: Bool) {
        if !greetingCooldowns.isEmpty {
            var next: [String: TimeInterval] = [:]
            for (k, v) in greetingCooldowns {
                let rem = v - dt
                if rem > 0 { next[k] = rem }
            }
            greetingCooldowns = next
        }

        guard activePetIDs.count >= 2 else { return }
        for i in 0..<(activePetIDs.count - 1) {
            let idA = activePetIDs[i]
            guard let engA = engines[idA], isGreetingEligible(engA) else { continue }
            for j in (i + 1)..<activePetIDs.count {
                let idB = activePetIDs[j]
                guard let engB = engines[idB], isGreetingEligible(engB) else { continue }

                let sameSurface = abs(engA.position.y - engB.position.y) < 18
                let closeX = abs(engA.petCenter.x - engB.petCenter.x) < max(56, engA.petSize * 0.55)
                guard sameSurface && closeX else { continue }

                let pairKey = idA.uuidString < idB.uuidString
                    ? "\(idA.uuidString)|\(idB.uuidString)"
                    : "\(idB.uuidString)|\(idA.uuidString)"
                guard (greetingCooldowns[pairKey] ?? 0) <= 0 else { continue }

                greetingCooldowns[pairKey] = 8.0
                if showParticles {
                    let midX = (engA.petCenter.x + engB.petCenter.x) * 0.5
                    let topY = max(engA.position.y + engA.petSize, engB.position.y + engB.petSize)
                    particles.append(FloatingParticle(symbol: "❤️", x: midX, y: topY))
                }
                SoundAndHapticsEngine.shared.playPurrChime()
            }
        }
    }

    private func isGreetingEligible(_ eng: PetBehaviorEngine) -> Bool {
        switch eng.state {
        case .idle, .walking, .chasingCursor, .happy, .eating:
            return true
        case .dragged, .falling, .climbing, .sleeping:
            return false
        }
    }

    private func hitTestPet(at phys: CGPoint) -> UUID? {
        for id in activePetIDs.reversed() {
            guard let eng = engines[id] else { continue }
            let rect = CGRect(x: eng.position.x, y: eng.position.y, width: eng.petSize, height: eng.petSize)
            if rect.contains(phys) {
                return id
            }
        }
        return nil
    }

    func handleDragChanged(location: CGPoint, viewHeight: CGFloat, settings: PetSettings, store: PawkeeStore) {
        guard !isPaused else { return }
        let phys = CGPoint(x: location.x, y: viewHeight - location.y)
        let now = Date().timeIntervalSinceReferenceDate

        if isLaserActive {
            setLaserLocation(phys)
            return
        }

        if dragStartLocation == nil {
            dragStartLocation = location
            maxDragDistance = 0
            lastTouchTime = now
            if let toy = activeToy, toy.isActive {
                let d = toy.size + 28
                let r = CGRect(x: toy.position.x - 14, y: toy.position.y - 14, width: d, height: d)
                if r.contains(phys) {
                    pendingToyDrag = true
                    return
                }
            }
            if let hitID = hitTestPet(at: phys), let eng = engines[hitID] {
                pendingDragPetID = hitID
                dragOffset = CGPoint(x: phys.x - eng.position.x, y: phys.y - eng.position.y)
                return
            }
            if settings.behaviorMode == .followMouse {
                touchTarget = phys
            }
            return
        }

        let moveDist = hypot(location.x - (dragStartLocation?.x ?? location.x), location.y - (dragStartLocation?.y ?? location.y))
        maxDragDistance = max(maxDragDistance, moveDist)

        // Only escalate a touch on a pet/toy into an actual drag once the finger moves >= 10pt
        // so quick taps never knock the pet off shelves or trigger duplicate clicks!
        if pendingToyDrag && !isDraggingToy && moveDist >= 10 {
            pendingToyDrag = false
            if var toy = activeToy, toy.isActive {
                isDraggingToy = true
                lastTouchTime = now
                toy.beginDrag()
                activeToy = toy
                haptic(.light)
            }
        } else if let petID = pendingDragPetID, draggedPetID == nil, moveDist >= 10 {
            pendingDragPetID = nil
            draggedPetID = petID
            lastTouchTime = now
            engines[petID]?.beginDrag()
            haptic(.medium)
        }

        let dt = max(0.004, now - lastTouchTime)
        lastTouchTime = now

        if isDraggingToy, var toy = activeToy {
            let half = toy.size * 0.5
            toy.updateDrag(to: CGPoint(x: phys.x - half, y: phys.y - half), dt: dt)
            activeToy = toy
        } else if let petID = draggedPetID {
            engines[petID]?.updateDrag(to: CGPoint(x: phys.x - dragOffset.x, y: phys.y - dragOffset.y), dt: dt)
        } else if pendingDragPetID == nil && !pendingToyDrag {
            if settings.behaviorMode == .followMouse {
                touchTarget = phys
            }
            if let hitID = hitTestPet(at: phys) {
                var detector = pettings[hitID] ?? PettingDetector()
                if detector.recordHover(at: phys, timestamp: now), var eng = engines[hitID] {
                    let ev = eng.handlePetted()
                    engines[hitID] = eng
                    if settings.showParticles { emitParticles(ev, from: eng) }
                    SoundAndHapticsEngine.shared.playPurr()
                    SoundAndHapticsEngine.shared.playPurrChime()
                    store.recordPetted(for: hitID)
                }
                pettings[hitID] = detector
            }
        }
    }

    func handleDragEnded(location: CGPoint, viewHeight: CGFloat, settings: PetSettings, store: PawkeeStore) {
        guard !isPaused else {
            dragStartLocation = nil
            maxDragDistance = 0
            pendingDragPetID = nil
            pendingToyDrag = false
            return
        }
        if isLaserActive {
            let phys = CGPoint(x: location.x, y: viewHeight - location.y)
            setLaserLocation(phys)
            return
        }
        let endDist = dragStartLocation.map { hypot(location.x - $0.x, location.y - $0.y) } ?? 0
        let totalTravel = max(maxDragDistance, endDist)
        let wasTap = !isDraggingToy && draggedPetID == nil && totalTravel < 10
        dragStartLocation = nil
        maxDragDistance = 0
        pendingDragPetID = nil
        pendingToyDrag = false

        if isDraggingToy {
            isDraggingToy = false
            activeToy?.endDrag()
            return
        }
        if let petID = draggedPetID {
            draggedPetID = nil
            engines[petID]?.endDrag()
            return
        }
        if wasTap {
            handleTap(location: location, viewHeight: viewHeight, settings: settings, store: store)
        }
    }

    func handleTap(location: CGPoint, viewHeight: CGFloat, settings: PetSettings, store: PawkeeStore) {
        guard !isPaused else { return }
        let phys = CGPoint(x: location.x, y: viewHeight - location.y)

        // Check if user tapped a floating soap bubble first
        if let idx = bubbles.firstIndex(where: { hypot($0.x - phys.x, $0.y - phys.y) <= $0.radius + 14 }) {
            let popped = bubbles.remove(at: idx)
            if settings.showParticles {
                particles.append(FloatingParticle(symbol: "✨", x: popped.x, y: popped.y))
            }
            SoundAndHapticsEngine.shared.playPop()
            SoundAndHapticsEngine.shared.playImpact(.light)
            store.recordBubblePopped(for: primaryPetID)
            return
        }

        if let hitID = hitTestPet(at: phys), var eng = engines[hitID] {
            let ev = eng.handleClick()
            engines[hitID] = eng
            if settings.showParticles { emitParticles(ev, from: eng) }
            SoundAndHapticsEngine.shared.playHop()
            SoundAndHapticsEngine.shared.playPurr()
            store.recordPetted(for: hitID)
        } else if settings.behaviorMode == .followMouse {
            touchTarget = phys
        }
    }

    private func emitParticles(_ events: [PetInteractionEvent], from eng: PetBehaviorEngine) {
        let cx = eng.position.x + eng.petSize * 0.5
        let cy = eng.position.y + eng.petSize
        for ev in events {
            let sym: String?
            switch ev {
            case .heart: sym = "❤️"
            case .sleepZ: sym = "💤"
            case .ateTreat: sym = "😋"
            case .caughtToy: sym = "✨"
            default: sym = nil
            }
            if let sym {
                particles.append(FloatingParticle(symbol: sym, x: cx, y: cy))
            }
        }
    }

    private func statusTuple(for state: PetState, toyKind: PetToyKind?, careMood: String) -> (String, String, String) {
        switch state {
        case .sleeping: return ("Sleepy", "Cozy nap", "💤")
        case .eating: return ("Yummy", "Eating treat", "🦴")
        case .happy: return ("Joyful", "Feeling loved!", "❤️")
        case .chasingCursor:
            if isLaserActive {
                return ("Playful", "Chasing laser", "🔴")
            }
            switch toyKind {
            case .treat: return ("Hungry", "Heading for treat", "🦴")
            case .ball: return ("Playful", "Chasing ball", "🎾")
            case nil:
                if !bubbles.isEmpty {
                    return ("Playful", "Chasing bubbles", "🫧")
                }
                return ("Curious", "Following you", "🐾")
            }
        case .climbing: return ("Curious", "Climbing", "🐾")
        case .walking: return (careMood, "\(careMood) · Roaming", "🐾")
        default: return (careMood, careMood, "🐾")
        }
    }

    private enum HapticStyle { case light, medium, soft }
    private func haptic(_ style: HapticStyle) {
        guard hapticsEnabled else { return }
        let mapped: SoundAndHapticsEngine.ImpactStyle
        switch style {
        case .light: mapped = .light
        case .medium: mapped = .medium
        case .soft: mapped = .soft
        }
        SoundAndHapticsEngine.shared.playImpact(mapped)
    }
}

struct PlaygroundView: View {
    @Environment(PawkeeStore.self) private var store
    @State private var sim = PlaygroundSimulation()
    @State private var theme: RoomTheme = RoomTheme.loadSaved()
    @State private var wallpaperItem: PhotosPickerItem?
    @State private var customWallpaper: Image?
    @State private var showCareSheet = false
    #if os(iOS)
    @State private var isCameraMode = false
    @State private var isPlaygroundVisible = true
    @State private var cameraPosition: AVCaptureDevice.Position = .back
    @State private var showCameraGuides = true
    @State private var motionController = MotionController()
    #endif

    private var isLiveCameraActive: Bool {
        #if os(iOS)
        isCameraMode && isPlaygroundVisible
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            // User wallpaper behind the interactive canvas (when not in live Camera mode)
            if isLiveCameraActive {
                Color.black.ignoresSafeArea()
            } else if let customWallpaper {
                customWallpaper
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .overlay(Color.black.opacity(0.18))
            }

            // VStack guarantees the pet floor is ALWAYS cleanly above the bottom action dock!
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    // Live Camera sits inside the exact same viewport as the Canvas so detected
                    // palms & tabletops align 1:1 pixel-for-pixel with the pets!
                    #if os(iOS)
                    if isLiveCameraActive {
                        CameraBackdropView(cameraPosition: cameraPosition) { surfaces in
                            sim.updateCameraSurfaces(surfaces)
                        }
                    }
                    #endif

                    GeometryReader { geo in
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                            Canvas { ctx, size in
                                let _ = timeline.date
                                if !isLiveCameraActive && customWallpaper == nil {
                                    drawRoomBackdrop(in: &ctx, size: size, theme: theme)
                                }
                                if isLiveCameraActive {
                                    #if os(iOS)
                                    if showCameraGuides {
                                        drawCameraSurfaceGuides(in: &ctx, size: size, surfaces: sim.detectedCameraSurfaces)
                                    }
                                    #endif
                                } else {
                                    drawShelves(in: &ctx, size: size, shelves: sim.perchSurfaces, theme: theme, isCameraMode: false)
                                }

                                if let toy = sim.activeToy, toy.isActive {
                                    PawkeeRenderer.drawToy(in: &ctx, toy: toy, viewHeight: size.height)
                                }

                                drawBubbles(in: &ctx, size: size)
                                drawPets(in: &ctx, size: size)
                                drawLaser(in: &ctx, size: size)

                                for p in sim.particles {
                                    let prog = min(1, p.age / p.maxAge)
                                    let py = size.height - p.y - CGFloat(prog * 52)
                                    var pCtx = ctx
                                    pCtx.opacity = max(0, 1 - prog)
                                    pCtx.draw(Text(p.symbol).font(.system(size: 24)), at: CGPoint(x: p.x, y: py))
                                }
                            }
                            .onChange(of: timeline.date) { _, newDate in
                                #if os(iOS)
                                let tilt = store.settings.isMotionPhysicsEnabled ? motionController.tiltX : 0
                                #else
                                let tilt: CGFloat = 0
                                #endif
                                sim.step(at: newDate, settings: store.settings, store: store, tiltX: tilt)
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    sim.handleDragChanged(location: value.location, viewHeight: geo.size.height, settings: store.settings, store: store)
                                }
                                .onEnded { value in
                                    sim.handleDragEnded(location: value.location, viewHeight: geo.size.height, settings: store.settings, store: store)
                                }
                        )
                        .onContinuousHover { phase in
                            if case .active(let location) = phase {
                                sim.updateLaserHover(location: location, viewHeight: geo.size.height)
                            }
                        }
                        .onAppear {
                            sim.applySettings(store.settings)
                            sim.updateBounds(geo.size)
                            sim.liveActivityEnabled = LiveActivityManager.shared.isActive
                            loadSavedWallpaperIfNeeded()
                            consumePendingToyIfNeeded(for: geo.size)
                            consumePendingToggleSleepIfNeeded()
                            #if os(iOS)
                            isPlaygroundVisible = true
                            sim.setCameraSurfaceMode(isLiveCameraActive)
                            motionController.onShake = {
                                sim.handleShake(settings: store.settings)
                            }
                            if store.settings.isMotionPhysicsEnabled {
                                motionController.start()
                            }
                            #endif
                        }
                        .onDisappear {
                            #if os(iOS)
                            isPlaygroundVisible = false
                            sim.setCameraSurfaceMode(false)
                            motionController.stop()
                            #endif
                        }
                        .onChange(of: isLiveCameraActive) { _, active in
                            sim.setCameraSurfaceMode(active)
                        }
                        .onChange(of: geo.size) { _, newSize in
                            sim.updateBounds(newSize)
                            consumePendingToyIfNeeded(for: newSize)
                        }
                        .onChange(of: store.settings) { _, newSettings in
                            sim.applySettings(newSettings)
                            #if os(iOS)
                            if newSettings.isMotionPhysicsEnabled {
                                motionController.start()
                            } else {
                                motionController.stop()
                            }
                            #endif
                        }
                        .onChange(of: store.selectedProfile.id) { _, _ in
                            sim.refreshLiveActivityIfNeeded(for: store.selectedProfile, store: store)
                        }
                        .onChange(of: store.pendingToySpawn) { _, _ in
                            consumePendingToyIfNeeded(for: geo.size)
                        }
                        .onChange(of: store.pendingToggleSleep) { _, _ in
                            consumePendingToggleSleepIfNeeded()
                        }
                        .onChange(of: theme) { _, newTheme in
                            newTheme.save()
                        }
                    }

                    VStack(spacing: 8) {
                        topHudBar
                        if let notice = sim.liveActivityNotice {
                            Text(notice)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.72), in: Capsule())
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .animation(.easeInOut(duration: 0.2), value: sim.liveActivityNotice)
                }

                // Dedicated dock tray below the floor — NEVER obscures the pet, ball, or treats!
                bottomGlassDock
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color(red: 0.09, green: 0.08, blue: 0.13))
            }
        }
        .onChange(of: wallpaperItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    applyAndPersistWallpaper(data: data)
                }
                wallpaperItem = nil
            }
        }
        .sheet(isPresented: $showCareSheet) {
            CareAndAccessoriesSheet()
                .environment(store)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func consumePendingToyIfNeeded(for size: CGSize) {
        guard size.width > 120, size.height > 180 else { return }
        guard let toy = store.pendingToySpawn else { return }
        store.pendingToySpawn = nil
        sim.spawnToy(toy)
    }

    private func consumePendingToggleSleepIfNeeded() {
        guard store.pendingToggleSleep else { return }
        store.pendingToggleSleep = false
        sim.toggleSleep()
    }

    private func loadSavedWallpaperIfNeeded() {
        guard customWallpaper == nil else { return }
        guard let data = try? Data(contentsOf: store.wallpaperURL) else { return }
        #if os(iOS)
        if let uiImg = UIImage(data: data) {
            customWallpaper = Image(uiImage: uiImg)
        }
        #elseif os(macOS)
        if let nsImg = NSImage(data: data) {
            customWallpaper = Image(nsImage: nsImg)
        }
        #endif
    }

    private func applyAndPersistWallpaper(data: Data) {
        #if os(iOS)
        isCameraMode = false
        guard let uiImg = UIImage(data: data) else { return }
        customWallpaper = Image(uiImage: uiImg)
        let pngData = uiImg.pngData() ?? data
        #elseif os(macOS)
        guard let nsImg = NSImage(data: data) else { return }
        customWallpaper = Image(nsImage: nsImg)
        let pngData: Data
        if let tiff = nsImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let encoded = rep.representation(using: .png, properties: [:]) {
            pngData = encoded
        } else {
            pngData = data
        }
        #endif
        try? store.storage.ensureDirectoriesExist()
        try? pngData.write(to: store.wallpaperURL, options: .atomic)
    }

    private func resetWallpaper() {
        customWallpaper = nil
        try? FileManager.default.removeItem(at: store.wallpaperURL)
    }

    private var topHudBar: some View {
        HStack(spacing: 8) {
            Button {
                showCareSheet = true
            } label: {
                HStack(spacing: 6) {
                    Text(sim.statusEmoji)
                    Text(store.selectedProfile.name)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    if store.activeProfiles.count > 1 {
                        Text("+\(store.activeProfiles.count - 1)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text("Lv.\(store.careState.bondLevel)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    if store.careState.equippedAccessory != .none {
                        Text(store.careState.equippedAccessory.emoji)
                            .font(.caption)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Care and Bond Status")

            Spacer()

            #if os(iOS)
            if isCameraMode {
                // Flip Front / Back Camera
                Button {
                    cameraPosition = (cameraPosition == .back) ? .front : .back
                    SoundAndHapticsEngine.shared.playImpact(.light)
                } label: {
                    Image(systemName: "camera.rotate.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch Front or Back Camera")

                // Toggle Real-World Surface Guide Lines
                Button {
                    showCameraGuides.toggle()
                    SoundAndHapticsEngine.shared.playImpact(.soft)
                } label: {
                    Image(systemName: "viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(showCameraGuides ? .white : .primary)
                        .frame(width: 34, height: 34)
                        .background(
                            showCameraGuides ? AnyShapeStyle(Color.orange.opacity(0.85)) : AnyShapeStyle(.ultraThinMaterial),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showCameraGuides ? "Hide Surface Guides" : "Show Surface Guides")
            }

            // Offline Live Camera Photo Booth Toggle
            Button {
                isCameraMode.toggle()
                SoundAndHapticsEngine.shared.playImpact(.light)
            } label: {
                Image(systemName: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCameraMode ? .white : .primary)
                    .frame(width: 34, height: 34)
                    .background(
                        isCameraMode ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.ultraThinMaterial),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCameraMode ? "Exit Camera Photo Booth" : "Live Camera Photo Booth")
            #endif

            // Cycle Room Theme
            Button {
                #if os(iOS)
                isCameraMode = false
                #endif
                resetWallpaper()
                let all = RoomTheme.allCases
                if let idx = all.firstIndex(of: theme) {
                    theme = all[(idx + 1) % all.count]
                }
            } label: {
                Image(systemName: theme.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Room Theme: \(theme.rawValue)")

            // Custom Wallpaper Picker (e.g. your iPhone Home Screen screenshot or photo!)
            PhotosPicker(selection: $wallpaperItem, matching: .images) {
                Image(systemName: "photo.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .tint(.primary)

            if customWallpaper != nil {
                Button {
                    resetWallpaper()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset Wallpaper")
                .help("Reset Wallpaper")
            }
        }
    }

    private var bottomGlassDock: some View {
        HStack(spacing: 8) {
            if sim.isLaserActive {
                dockButton(title: "Laser", icon: "laser.burst", tint: .red, prominent: true) {
                    sim.toggleLaser(settings: store.settings)
                }
            } else {
                dockButton(title: "Ball", icon: "tennisball.fill", tint: .green, prominent: true) {
                    sim.spawnToy(.ball)
                }
            }

            Menu {
                Button {
                    sim.spawnToy(.ball)
                } label: {
                    Label("Throw Ball 🎾", systemImage: "tennisball.fill")
                }

                Button {
                    sim.spawnToy(.treat)
                } label: {
                    Label("Drop Treat 🦴", systemImage: "heart.fill")
                }

                Button {
                    sim.toggleLaser(settings: store.settings)
                } label: {
                    Label(
                        sim.isLaserActive ? "Turn Off Laser 🔴" : "Laser Pointer 🔴",
                        systemImage: "laser.burst"
                    )
                }

                Button {
                    sim.spawnBubbles()
                } label: {
                    Label("Blow Bubbles 🫧", systemImage: "bubbles.and.sparkles")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.caption.weight(.bold))
                    Text("Toys")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)

            dockButton(
                title: sim.isSleepingUI ? "Wake" : "Nap",
                icon: "moon.zzz.fill",
                tint: .indigo,
                prominent: false
            ) {
                sim.toggleSleep()
            }

            Button {
                sim.togglePause()
            } label: {
                Image(systemName: sim.isPaused ? "play.fill" : "pause.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(sim.isPaused ? .white : .primary)
                    .frame(width: 38, height: 38)
                    .background(sim.isPaused ? Color.orange : Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            #if os(iOS)
            Button {
                sim.toggleLiveActivity(for: store.selectedProfile, store: store)
            } label: {
                Image(systemName: sim.liveActivityEnabled ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(sim.liveActivityEnabled ? Color.purple : Color.blue, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dynamic Island")
            #endif
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    }

    private func dockButton(title: String, icon: String, tint: Color, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(prominent ? .white : .primary)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(
                prominent ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.white.opacity(0.14)),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private func drawRoomBackdrop(in ctx: inout GraphicsContext, size: CGSize, theme: RoomTheme) {
        let full = Path(CGRect(origin: .zero, size: size))
        switch theme {
        case .cozyLoft:
            // Warm twilight cozy apartment wall
            ctx.fill(
                full,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.16, green: 0.13, blue: 0.22),
                        Color(red: 0.24, green: 0.18, blue: 0.26),
                        Color(red: 0.30, green: 0.21, blue: 0.24)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )
            // Subtle sunlit window with panes in upper-left background
            let winW = min(size.width * 0.42, 168)
            let winH = min(size.height * 0.24, 150)
            let winRect = CGRect(x: size.width * 0.5 - winW * 0.5, y: size.height * 0.14, width: winW, height: winH)
            let winPath = Path(roundedRect: winRect, cornerRadius: 16)
            ctx.fill(
                winPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.99, green: 0.72, blue: 0.48).opacity(0.24),
                        Color(red: 0.72, green: 0.42, blue: 0.56).opacity(0.14)
                    ]),
                    startPoint: CGPoint(x: winRect.midX, y: winRect.minY),
                    endPoint: CGPoint(x: winRect.midX, y: winRect.maxY)
                )
            )
            // Window crossbars
            var panes = Path()
            panes.move(to: CGPoint(x: winRect.midX, y: winRect.minY))
            panes.addLine(to: CGPoint(x: winRect.midX, y: winRect.maxY))
            panes.move(to: CGPoint(x: winRect.minX, y: winRect.midY))
            panes.addLine(to: CGPoint(x: winRect.maxX, y: winRect.midY))
            ctx.stroke(panes, with: .color(.white.opacity(0.16)), lineWidth: 2)
            ctx.stroke(winPath, with: .color(.white.opacity(0.20)), lineWidth: 2.5)

            // Warm hardwood floor + rug right under the pet's paws!
            let floorH: CGFloat = 26
            let floorRect = CGRect(x: 0, y: size.height - floorH, width: size.width, height: floorH)
            ctx.fill(
                Path(floorRect),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.34, green: 0.23, blue: 0.16), Color(red: 0.22, green: 0.15, blue: 0.10)]),
                    startPoint: CGPoint(x: 0, y: floorRect.minY),
                    endPoint: CGPoint(x: 0, y: floorRect.maxY)
                )
            )
            ctx.fill(Path(CGRect(x: 0, y: floorRect.minY, width: size.width, height: 2)), with: .color(.white.opacity(0.16)))

            // Soft oval rug
            let rugRect = CGRect(x: size.width * 0.20, y: size.height - 20, width: size.width * 0.60, height: 14)
            ctx.fill(Path(ellipseIn: rugRect), with: .color(Color(red: 0.88, green: 0.58, blue: 0.44).opacity(0.32)))

        case .midnight:
            ctx.fill(
                full,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.04, green: 0.06, blue: 0.14),
                        Color(red: 0.09, green: 0.11, blue: 0.24),
                        Color(red: 0.15, green: 0.12, blue: 0.28)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )
            // Glowing moon
            let moonCenter = CGPoint(x: size.width * 0.78, y: size.height * 0.16)
            ctx.fill(
                Path(ellipseIn: CGRect(x: moonCenter.x - 55, y: moonCenter.y - 55, width: 110, height: 110)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.98, green: 0.95, blue: 0.78).opacity(0.32), .clear]),
                    center: moonCenter,
                    startRadius: 10,
                    endRadius: 55
                )
            )
            ctx.fill(Path(ellipseIn: CGRect(x: moonCenter.x - 22, y: moonCenter.y - 22, width: 44, height: 44)), with: .color(Color(red: 0.99, green: 0.96, blue: 0.82)))
            // Stars
            for i in 0..<24 {
                let sx = CGFloat((i * 73 + 29) % 100) / 100.0 * size.width
                let sy = CGFloat((i * 41 + 17) % 52) / 100.0 * size.height + 50
                let sr: CGFloat = (i % 3 == 0) ? 2.4 : 1.5
                ctx.fill(Path(ellipseIn: CGRect(x: sx, y: sy, width: sr, height: sr)), with: .color(.white.opacity(0.55)))
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 76, width: size.width, height: 76)), with: .color(.white.opacity(0.06)))

        case .sunnyPark:
            ctx.fill(
                full,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.34, green: 0.66, blue: 0.96),
                        Color(red: 0.56, green: 0.82, blue: 0.99),
                        Color(red: 0.78, green: 0.92, blue: 0.98)
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            // Soft clouds
            for (cx, cy, cw) in [(size.width * 0.24, size.height * 0.18, 92.0), (size.width * 0.74, size.height * 0.24, 110.0)] {
                ctx.fill(Path(ellipseIn: CGRect(x: cx - cw * 0.5, y: cy, width: cw, height: 32)), with: .color(.white.opacity(0.65)))
                ctx.fill(Path(ellipseIn: CGRect(x: cx - cw * 0.3, y: cy - 14, width: cw * 0.6, height: 32)), with: .color(.white.opacity(0.75)))
            }
            // Lush green grass floor
            let grassRect = CGRect(x: 0, y: size.height - 82, width: size.width, height: 82)
            ctx.fill(
                Path(grassRect),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.32, green: 0.72, blue: 0.34), Color(red: 0.20, green: 0.52, blue: 0.24)]),
                    startPoint: CGPoint(x: 0, y: grassRect.minY),
                    endPoint: CGPoint(x: 0, y: grassRect.maxY)
                )
            )

        case .autoSky:
            drawAutoSkyBackdrop(in: &ctx, size: size)
        }
    }

    private func drawAutoSkyBackdrop(in ctx: inout GraphicsContext, size: CGSize) {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let hour = Double(comps.hour ?? 12) + Double(comps.minute ?? 0) / 60.0
        let full = Path(CGRect(origin: .zero, size: size))

        // Keyframe palettes: Sunrise (06-09), Sunny Day (09-17), Golden Sunset (17-20), Starry Midnight (20-06)
        struct SkyPalette {
            let top: (Double, Double, Double)
            let mid: (Double, Double, Double)
            let bottom: (Double, Double, Double)
            let floorTop: (Double, Double, Double)
            let floorBottom: (Double, Double, Double)
            let starAlpha: Double
            let cloudAlpha: Double
        }

        let sunrise = SkyPalette(
            top: (0.28, 0.34, 0.62),
            mid: (0.86, 0.52, 0.52),
            bottom: (0.99, 0.78, 0.52),
            floorTop: (0.42, 0.28, 0.20),
            floorBottom: (0.26, 0.17, 0.12),
            starAlpha: 0.12,
            cloudAlpha: 0.45
        )
        let sunnyDay = SkyPalette(
            top: (0.30, 0.64, 0.96),
            mid: (0.54, 0.80, 0.99),
            bottom: (0.78, 0.92, 0.98),
            floorTop: (0.32, 0.70, 0.35),
            floorBottom: (0.20, 0.50, 0.24),
            starAlpha: 0.0,
            cloudAlpha: 0.72
        )
        let sunset = SkyPalette(
            top: (0.18, 0.18, 0.44),
            mid: (0.76, 0.34, 0.42),
            bottom: (0.98, 0.64, 0.34),
            floorTop: (0.36, 0.22, 0.18),
            floorBottom: (0.20, 0.13, 0.12),
            starAlpha: 0.24,
            cloudAlpha: 0.35
        )
        let midnight = SkyPalette(
            top: (0.04, 0.06, 0.14),
            mid: (0.09, 0.11, 0.24),
            bottom: (0.15, 0.13, 0.29),
            floorTop: (0.14, 0.14, 0.24),
            floorBottom: (0.09, 0.09, 0.16),
            starAlpha: 0.62,
            cloudAlpha: 0.0
        )

        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
            a + (b - a) * max(0, min(1, t))
        }
        func lerpColor(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
            Color(red: lerp(a.0, b.0, t), green: lerp(a.1, b.1, t), blue: lerp(a.2, b.2, t))
        }

        let from: SkyPalette
        let to: SkyPalette
        let blend: Double
        if hour >= 6.0 && hour < 7.0 {
            from = midnight
            to = sunrise
            blend = hour - 6.0
        } else if hour >= 7.0 && hour < 9.0 {
            from = sunrise
            to = sunnyDay
            blend = (hour - 7.0) / 2.0
        } else if hour >= 9.0 && hour < 17.0 {
            from = sunnyDay
            to = sunnyDay
            blend = 0
        } else if hour >= 17.0 && hour < 18.5 {
            from = sunnyDay
            to = sunset
            blend = (hour - 17.0) / 1.5
        } else if hour >= 18.5 && hour < 20.0 {
            from = sunset
            to = midnight
            blend = (hour - 18.5) / 1.5
        } else {
            from = midnight
            to = midnight
            blend = 0
        }

        ctx.fill(
            full,
            with: .linearGradient(
                Gradient(colors: [
                    lerpColor(from.top, to.top, blend),
                    lerpColor(from.mid, to.mid, blend),
                    lerpColor(from.bottom, to.bottom, blend)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )

        // Stars at night / twilight
        let starAlpha = lerp(from.starAlpha, to.starAlpha, blend)
        if starAlpha > 0.02 {
            for i in 0..<24 {
                let sx = CGFloat((i * 73 + 29) % 100) / 100.0 * size.width
                let sy = CGFloat((i * 41 + 17) % 52) / 100.0 * size.height + 46
                let sr: CGFloat = (i % 3 == 0) ? 2.4 : 1.5
                ctx.fill(Path(ellipseIn: CGRect(x: sx, y: sy, width: sr, height: sr)), with: .color(.white.opacity(starAlpha)))
            }
        }

        // Sun (06-20) or Moon (20-06)
        if hour >= 6.0 && hour < 20.0 {
            let dayProgress = (hour - 6.0) / 14.0
            let sunX = size.width * CGFloat(0.16 + 0.68 * dayProgress)
            let arcHeight = sin(dayProgress * .pi)
            let sunY = size.height * CGFloat(0.32 - 0.16 * arcHeight)
            let sunCenter = CGPoint(x: sunX, y: sunY)
            ctx.fill(
                Path(ellipseIn: CGRect(x: sunX - 58, y: sunY - 58, width: 116, height: 116)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 1.0, green: 0.94, blue: 0.68).opacity(0.42), .clear]),
                    center: sunCenter,
                    startRadius: 10,
                    endRadius: 58
                )
            )
            ctx.fill(Path(ellipseIn: CGRect(x: sunX - 20, y: sunY - 20, width: 40, height: 40)), with: .color(Color(red: 1.0, green: 0.95, blue: 0.72)))
        } else {
            let moonCenter = CGPoint(x: size.width * 0.78, y: size.height * 0.16)
            ctx.fill(
                Path(ellipseIn: CGRect(x: moonCenter.x - 52, y: moonCenter.y - 52, width: 104, height: 104)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.98, green: 0.95, blue: 0.78).opacity(0.30), .clear]),
                    center: moonCenter,
                    startRadius: 10,
                    endRadius: 52
                )
            )
            ctx.fill(Path(ellipseIn: CGRect(x: moonCenter.x - 20, y: moonCenter.y - 20, width: 40, height: 40)), with: .color(Color(red: 0.99, green: 0.96, blue: 0.82)))
        }

        // Soft clouds during daytime
        let cloudAlpha = lerp(from.cloudAlpha, to.cloudAlpha, blend)
        if cloudAlpha > 0.05 {
            for (cx, cy, cw) in [(size.width * 0.24, size.height * 0.20, 92.0), (size.width * 0.74, size.height * 0.26, 108.0)] {
                ctx.fill(Path(ellipseIn: CGRect(x: cx - cw * 0.5, y: cy, width: cw, height: 30)), with: .color(.white.opacity(cloudAlpha * 0.85)))
                ctx.fill(Path(ellipseIn: CGRect(x: cx - cw * 0.3, y: cy - 13, width: cw * 0.6, height: 30)), with: .color(.white.opacity(cloudAlpha)))
            }
        }

        // Floor
        let floorH: CGFloat = 52
        let floorRect = CGRect(x: 0, y: size.height - floorH, width: size.width, height: floorH)
        ctx.fill(
            Path(floorRect),
            with: .linearGradient(
                Gradient(colors: [
                    lerpColor(from.floorTop, to.floorTop, blend),
                    lerpColor(from.floorBottom, to.floorBottom, blend)
                ]),
                startPoint: CGPoint(x: 0, y: floorRect.minY),
                endPoint: CGPoint(x: 0, y: floorRect.maxY)
            )
        )
    }

    private func drawCameraSurfaceGuides(
        in ctx: inout GraphicsContext,
        size: CGSize,
        surfaces: [DetectedCameraSurface]
    ) {
        for surface in surfaces {
            let topY = size.height - surface.rect.maxY
            let barHeight: CGFloat = surface.kind == .hand ? 6 : 4
            let barRect = CGRect(x: surface.rect.minX, y: topY, width: surface.rect.width, height: barHeight)
            let pill = Path(roundedRect: barRect, cornerRadius: barHeight * 0.5)

            switch surface.kind {
            case .hand:
                // Soft warm golden glow on open palm so the user sees their pet's landing spot
                let glowRect = barRect.insetBy(dx: -4, dy: -4)
                ctx.fill(
                    Path(roundedRect: glowRect, cornerRadius: 8),
                    with: .color(Color.yellow.opacity(0.22))
                )
                ctx.fill(
                    pill,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color.orange.opacity(0.75),
                            Color.yellow.opacity(0.90),
                            Color.orange.opacity(0.75)
                        ]),
                        startPoint: CGPoint(x: barRect.minX, y: barRect.midY),
                        endPoint: CGPoint(x: barRect.maxX, y: barRect.midY)
                    )
                )
                let badgePos = CGPoint(x: min(size.width - 14, barRect.minX + 12), y: max(12, topY - 11))
                ctx.draw(Text("✋").font(.system(size: 13)), at: badgePos)

            case .plane:
                // Subtle translucent edge highlight for detected coffee tables / desks / ledges
                ctx.fill(
                    Path(roundedRect: barRect.offsetBy(dx: 0, dy: 2), cornerRadius: 3),
                    with: .color(.black.opacity(0.22))
                )
                ctx.fill(
                    pill,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.58),
                            Color.white.opacity(0.18)
                        ]),
                        startPoint: CGPoint(x: barRect.minX, y: barRect.midY),
                        endPoint: CGPoint(x: barRect.maxX, y: barRect.midY)
                    )
                )
            }
        }
    }

    private func drawShelves(in ctx: inout GraphicsContext, size: CGSize, shelves: [CGRect], theme: RoomTheme, isCameraMode: Bool) {
        let currentHour = Calendar.current.component(.hour, from: Date())
        let isNightAutoSky = (theme == .autoSky && (currentHour >= 20 || currentHour < 6))

        for (idx, shelf) in shelves.enumerated() {
            let screenY = size.height - shelf.maxY
            let rect = CGRect(x: shelf.minX, y: screenY, width: shelf.width, height: shelf.height)
            let rounded = Path(roundedRect: rect, cornerRadius: 8)

            // Drop shadow under shelf
            let shadowRect = rect.offsetBy(dx: 0, dy: 6)
            ctx.fill(Path(roundedRect: shadowRect, cornerRadius: 8), with: .color(.black.opacity(isCameraMode ? 0.16 : 0.24)))

            // Wall brackets
            let b1 = CGRect(x: rect.minX + 20, y: rect.maxY - 2, width: 7, height: 14)
            let b2 = CGRect(x: rect.maxX - 27, y: rect.maxY - 2, width: 7, height: 14)
            ctx.fill(Path(roundedRect: b1, cornerRadius: 3), with: .color(.black.opacity(0.35)))
            ctx.fill(Path(roundedRect: b2, cornerRadius: 3), with: .color(.black.opacity(0.35)))

            // Shelf plank fill
            let plankColors: [Color]
            if isCameraMode {
                plankColors = [Color.white.opacity(0.34), Color.white.opacity(0.16)]
            } else {
                switch theme {
                case .cozyLoft, .sunnyPark:
                    plankColors = [Color(red: 0.66, green: 0.45, blue: 0.28), Color(red: 0.48, green: 0.31, blue: 0.18)]
                case .midnight:
                    plankColors = [Color.white.opacity(0.22), Color.white.opacity(0.10)]
                case .autoSky:
                    if isNightAutoSky {
                        plankColors = [Color.white.opacity(0.22), Color.white.opacity(0.10)]
                    } else {
                        plankColors = [Color(red: 0.66, green: 0.45, blue: 0.28), Color(red: 0.48, green: 0.31, blue: 0.18)]
                    }
                }
            }
            ctx.fill(
                rounded,
                with: .linearGradient(
                    Gradient(colors: plankColors),
                    startPoint: CGPoint(x: rect.midX, y: rect.minY),
                    endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                )
            )
            ctx.stroke(rounded, with: .color(.white.opacity(0.22)), lineWidth: 1)

            // Cute tiny potted plant on the far end of the lower shelf!
            if idx == 0 {
                let potX = rect.minX + 18
                let potY = rect.minY - 14
                ctx.fill(Path(roundedRect: CGRect(x: potX, y: potY, width: 16, height: 14), cornerRadius: 3), with: .color(Color(red: 0.80, green: 0.42, blue: 0.28)))
                ctx.fill(Path(ellipseIn: CGRect(x: potX - 4, y: potY - 11, width: 12, height: 14)), with: .color(Color(red: 0.28, green: 0.68, blue: 0.36)))
                ctx.fill(Path(ellipseIn: CGRect(x: potX + 7, y: potY - 13, width: 12, height: 15)), with: .color(Color(red: 0.34, green: 0.76, blue: 0.42)))
            }
        }
    }

    private func drawPets(in ctx: inout GraphicsContext, size: CGSize) {
        let draggedID = sim.draggedPetID
        var draggedEntry: (PetProfile, PetBehaviorEngine)?
        for profile in store.activeProfiles {
            guard let eng = sim.engines[profile.id] else { continue }
            if profile.id == draggedID {
                draggedEntry = (profile, eng)
            } else {
                drawSinglePet(profile: profile, eng: eng, in: &ctx, size: size)
            }
        }
        if let (profile, eng) = draggedEntry {
            drawSinglePet(profile: profile, eng: eng, in: &ctx, size: size)
        }
    }

    private func drawSinglePet(profile: PetProfile, eng: PetBehaviorEngine, in ctx: inout GraphicsContext, size: CGSize) {
        let petSize = eng.petSize
        let left = eng.position.x
        let top = size.height - (eng.position.y + petSize)

        if eng.state != .dragged && eng.state != .climbing {
            // Project contact shadow onto the shelf or floor directly beneath the pet
            let petCenterX = eng.petCenter.x
            var supportY = eng.floorY
            for shelf in eng.perchSurfaces {
                if petCenterX >= shelf.minX + 6 && petCenterX <= shelf.maxX - 6 && shelf.maxY <= eng.position.y + 4 {
                    supportY = max(supportY, shelf.maxY)
                }
            }
            let altitude = max(0, eng.position.y - supportY)
            let shadowScale = max(0.35, 1.0 - altitude / 260.0)
            let shadowOpacity = max(0.08, 0.32 * (1.0 - altitude / 280.0))
            let shadowW = petSize * 0.56 * shadowScale
            let shadowH = max(6, petSize * 0.10 * shadowScale)
            let shadowY = size.height - supportY - shadowH * 0.65
            let shadowRect = CGRect(
                x: petCenterX - shadowW * 0.5,
                y: shadowY,
                width: shadowW,
                height: shadowH
            )
            ctx.fill(Path(ellipseIn: shadowRect), with: .color(.black.opacity(shadowOpacity)))
        }

        let t = max(0, min(1, (eng.turnProgress + 1) * 0.5))
        let smooth = t * t * (3 - 2 * t)
        var turnSX = -1 + 2 * smooth
        if abs(turnSX) < 0.08 { turnSX = turnSX >= 0 ? 0.08 : -0.08 }
        let sy = max(0.72, min(1.32, eng.squashY))
        let sx = (1.0 / sqrt(sy)) * turnSX
        let bob: CGFloat = (eng.state == .walking || eng.state == .chasingCursor)
            ? -abs(sin(eng.gaitPhase * .pi * 2)) * 3.5 : 0

        let customSprite = selectSprite(for: profile, engine: eng)
        let usesDedicatedClimbPose = (customSprite?.1 == .climb)

        var petCtx = ctx
        petCtx.translateBy(x: left + petSize * 0.5, y: top + petSize + bob)
        if eng.state == .climbing && !usesDedicatedClimbPose {
            petCtx.translateBy(x: 0, y: -petSize * 0.5)
            petCtx.rotate(by: .degrees(eng.facing == .right ? -52 : 52))
            petCtx.translateBy(x: 0, y: petSize * 0.5)
        }
        petCtx.scaleBy(x: sx, y: sy)
        petCtx.translateBy(x: -petSize * 0.5, y: -petSize)

        let accessoryDrawRect: CGRect
        let accessoryAnchor: PetAccessoryAnchor
        if let (cg, pose) = customSprite {
            let img = Image(decorative: cg, scale: 1.0)
            // Preserve exact natural aspect ratio and anchor paws cleanly to the bottom edge (never squish!)
            let iw = max(1, CGFloat(cg.width))
            let ih = max(1, CGFloat(cg.height))
            let fitScale = min(petSize / iw, petSize / ih)
            let drawW = iw * fitScale
            let drawH = ih * fitScale
            let drawX = (petSize - drawW) * 0.5
            let drawY = petSize - drawH
            let rect = CGRect(x: drawX, y: drawY, width: drawW, height: drawH)
            petCtx.draw(img, in: rect)
            accessoryDrawRect = rect
            accessoryAnchor = store.accessoryAnchor(for: profile, pose: pose, image: cg)
        } else {
            PawkeeRenderer.drawBuiltInPet(
                id: profile.id,
                in: &petCtx,
                size: petSize,
                animationPhase: eng.animationPhase,
                gaitPhase: eng.gaitPhase,
                state: eng.state
            )
            accessoryDrawRect = CGRect(x: 0, y: 0, width: petSize, height: petSize)
            accessoryAnchor = PetAccessoryAnchor.builtIn(for: profile.id)
        }
        PawkeeRenderer.drawAccessory(
            in: &petCtx,
            size: petSize,
            accessory: store.equippedAccessory(for: profile.id),
            drawRect: accessoryDrawRect,
            anchor: accessoryAnchor,
            fitOffset: store.accessoryFitOffset(for: profile.id),
            isBuiltIn: profile.isBuiltIn,
            profileID: profile.id
        )
    }

    private func drawBubbles(in ctx: inout GraphicsContext, size: CGSize) {
        for bubble in sim.bubbles {
            let cx = bubble.x
            let cy = size.height - bubble.y
            let r = bubble.radius
            let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
            let circle = Path(ellipseIn: rect)

            ctx.fill(
                circle,
                with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(0.08),
                        Color.cyan.opacity(0.16),
                        Color.pink.opacity(0.22)
                    ]),
                    center: CGPoint(x: cx - r * 0.25, y: cy - r * 0.25),
                    startRadius: r * 0.1,
                    endRadius: r
                )
            )
            ctx.stroke(
                circle,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.cyan.opacity(0.85),
                        Color.pink.opacity(0.75),
                        Color.yellow.opacity(0.70),
                        Color.purple.opacity(0.80)
                    ]),
                    startPoint: CGPoint(x: rect.minX, y: rect.minY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                ),
                lineWidth: 1.6
            )
            let spec = Path(ellipseIn: CGRect(x: cx - r * 0.50, y: cy - r * 0.52, width: r * 0.36, height: r * 0.22))
            ctx.fill(spec, with: .color(.white.opacity(0.72)))
        }
    }

    private func drawLaser(in ctx: inout GraphicsContext, size: CGSize) {
        guard sim.isLaserActive else { return }

        // Fading red trail
        for pt in sim.laserTrail {
            let alpha = max(0, 1.0 - pt.age / pt.maxAge)
            let sy = size.height - pt.y
            let r = CGFloat(3.5 + 3.0 * alpha)
            let dot = Path(ellipseIn: CGRect(x: pt.x - r, y: sy - r, width: r * 2, height: r * 2))
            ctx.fill(dot, with: .color(Color.red.opacity(alpha * 0.45)))
        }

        // Glowing red laser dot
        if let laser = sim.laserLocation {
            let cx = laser.x
            let cy = size.height - laser.y
            let glowR: CGFloat = 18
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)),
                with: .radialGradient(
                    Gradient(colors: [Color.red.opacity(0.85), Color.red.opacity(0.25), .clear]),
                    center: CGPoint(x: cx, y: cy),
                    startRadius: 2,
                    endRadius: glowR
                )
            )
            let coreR: CGFloat = 5.5
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2)),
                with: .color(Color(red: 1.0, green: 0.22, blue: 0.22))
            )
            let hotR: CGFloat = 2.2
            ctx.fill(
                Path(ellipseIn: CGRect(x: cx - hotR, y: cy - hotR, width: hotR * 2, height: hotR * 2)),
                with: .color(.white.opacity(0.95))
            )
        }
    }

    private func selectSprite(for profile: PetProfile, engine: PetBehaviorEngine) -> (CGImage, PetPose)? {
        guard !profile.isBuiltIn else { return nil }
        let availablePoses = store.availablePoses(for: profile)
        let pose = engine.preferredPose(availablePoses: availablePoses)
        if let img = store.cgImage(for: profile, pose: pose) {
            return (img, pose)
        }
        if let fallback = store.cgImage(for: profile, pose: .idle) {
            return (fallback, .idle)
        }
        return nil
    }
}

private struct CareAndAccessoriesSheet: View {
    @Environment(PawkeeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var inspectedPetID: UUID?

    private var targetProfile: PetProfile {
        if let id = inspectedPetID,
           let activeMatch = store.activeProfiles.first(where: { $0.id == id }) {
            return activeMatch
        }
        return store.selectedProfile
    }

    var body: some View {
        let profile = targetProfile
        let care = store.careState(for: profile.id)
        let activeList = store.activeProfiles
        let isPrimary = (profile.id == store.selectedProfile.id)
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if activeList.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(activeList) { activePet in
                                    let selected = activePet.id == profile.id
                                    let petCare = store.careState(for: activePet.id)
                                    Button {
                                        inspectedPetID = activePet.id
                                        SoundAndHapticsEngine.shared.playImpact(.soft)
                                    } label: {
                                        HStack(spacing: 5) {
                                            if activePet.id == store.selectedProfile.id {
                                                Image(systemName: "star.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(.orange)
                                            }
                                            Text(activePet.name)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            Text("Lv.\(petCare.bondLevel)")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(selected ? .white.opacity(0.9) : .secondary)
                                            if petCare.equippedAccessory != .none {
                                                Text(petCare.equippedAccessory.emoji)
                                                    .font(.caption2)
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.secondary.opacity(0.14)),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(selected ? .white : .primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    // Header Card: Mood, Bond Level & Streak
                    VStack(spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(profile.name)
                                        .font(.title2.bold())
                                    if activeList.count > 1 && !isPrimary {
                                        Button("Make Primary") {
                                            store.setPrimaryPet(profile.id)
                                            SoundAndHapticsEngine.shared.playImpact(.light)
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                                Text("Mood: \(care.moodLabel)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 10) {
                                Label("\(care.dailyStreak)d", systemImage: "flame.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.orange.opacity(0.15), in: Capsule())

                                Text("Lv.\(care.bondLevel)")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.purple)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.purple.opacity(0.15), in: Capsule())
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Bond XP")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(care.bondXP % 50) / 50 XP to Lv.\(care.bondLevel + 1)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: care.xpProgressInCurrentLevel)
                                .tint(.purple)
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))

                    // Cozy Care Meters (non-punishing)
                    VStack(spacing: 12) {
                        careMeter(title: "Energy", icon: "bolt.fill", value: care.energy, tint: .yellow)
                        careMeter(title: "Happiness", icon: "heart.fill", value: care.happiness, tint: .pink)
                        careMeter(title: "Fullness", icon: "fork.knife", value: care.fullness, tint: .orange)
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))

                    // Unlockable Accessories Wardrobe
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Accessories")
                            .font(.headline)

                        accessoryLivePreview(profile: profile, care: care)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                            ForEach(PetAccessory.allCases) { accessory in
                                let unlocked = accessory.isUnlocked(at: care.bondLevel)
                                let equipped = care.equippedAccessory == accessory
                                Button {
                                    if unlocked {
                                        store.equipAccessory(accessory, for: profile.id)
                                        SoundAndHapticsEngine.shared.playPurrChime()
                                        SoundAndHapticsEngine.shared.playImpact(.light)
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        Text(accessory.emoji)
                                            .font(.title2)
                                            .opacity(unlocked ? 1.0 : 0.45)
                                        Text(accessory.displayName)
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                        if equipped {
                                            Text("Equipped")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.green)
                                        } else if !unlocked {
                                            Label("Lv.\(accessory.requiredBondLevel)", systemImage: "lock.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Text("Tap to wear")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 6)
                                    .background(
                                        equipped ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(equipped ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(!unlocked)
                            }
                        }

                        if care.equippedAccessory != .none {
                            Divider()
                                .padding(.vertical, 4)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Fine-Tune Fit")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if !care.accessoryFitOffset.isDefault {
                                        Button("Reset") {
                                            store.updateAccessoryFitOffset(.zero, for: profile.id)
                                        }
                                        .font(.caption.weight(.semibold))
                                    }
                                }

                                fitSlider(
                                    title: "Horizontal",
                                    value: Binding(
                                        get: { store.careState(for: profile.id).accessoryFitOffset.offsetX },
                                        set: { val in
                                            var next = store.careState(for: profile.id).accessoryFitOffset
                                            next.offsetX = val
                                            store.updateAccessoryFitOffset(next, for: profile.id)
                                        }
                                    ),
                                    range: -0.30...0.30
                                )

                                fitSlider(
                                    title: "Vertical",
                                    value: Binding(
                                        get: { store.careState(for: profile.id).accessoryFitOffset.offsetY },
                                        set: { val in
                                            var next = store.careState(for: profile.id).accessoryFitOffset
                                            next.offsetY = val
                                            store.updateAccessoryFitOffset(next, for: profile.id)
                                        }
                                    ),
                                    range: -0.30...0.30
                                )

                                fitSlider(
                                    title: "Size",
                                    value: Binding(
                                        get: { store.careState(for: profile.id).accessoryFitOffset.scale },
                                        set: { val in
                                            var next = store.careState(for: profile.id).accessoryFitOffset
                                            next.scale = val
                                            store.updateAccessoryFitOffset(next, for: profile.id)
                                        }
                                    ),
                                    range: 0.60...1.50
                                )
                            }
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
                }
                .padding()
            }
            .navigationTitle("Cozy Care & Bond")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if inspectedPetID == nil {
                    inspectedPetID = store.selectedProfile.id
                }
            }
        }
    }

    private func careMeter(title: String, icon: String, value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Spacer()
                Text("\(Int((value * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: value)
                .tint(tint)
        }
    }

    private func accessoryLivePreview(profile: PetProfile, care: PetCareState) -> some View {
        Canvas { ctx, size in
            let petSize: CGFloat = min(size.width * 0.56, size.height * 0.72)
            let originX = (size.width - petSize) * 0.5
            let originY = size.height - petSize - 8

            var petCtx = ctx
            petCtx.translateBy(x: originX, y: originY)

            let drawRect: CGRect
            let anchor: PetAccessoryAnchor
            if !profile.isBuiltIn,
               let cg = store.cgImage(for: profile, pose: .idle) ?? store.cgImage(for: profile, pose: .walk1) {
                let pose: PetPose = store.cgImage(for: profile, pose: .idle) != nil ? .idle : .walk1
                let img = Image(decorative: cg, scale: 1.0)
                let iw = max(1, CGFloat(cg.width))
                let ih = max(1, CGFloat(cg.height))
                let fitScale = min(petSize / iw, petSize / ih)
                let drawW = iw * fitScale
                let drawH = ih * fitScale
                let rect = CGRect(x: (petSize - drawW) * 0.5, y: petSize - drawH, width: drawW, height: drawH)
                petCtx.draw(img, in: rect)
                drawRect = rect
                anchor = store.accessoryAnchor(for: profile, pose: pose, image: cg)
            } else {
                PawkeeRenderer.drawBuiltInPet(
                    id: profile.id,
                    in: &petCtx,
                    size: petSize,
                    animationPhase: 0.5,
                    gaitPhase: 0,
                    state: .idle
                )
                drawRect = CGRect(x: 0, y: 0, width: petSize, height: petSize)
                anchor = PetAccessoryAnchor.builtIn(for: profile.id)
            }

            PawkeeRenderer.drawAccessory(
                in: &petCtx,
                size: petSize,
                accessory: care.equippedAccessory,
                drawRect: drawRect,
                anchor: anchor,
                fitOffset: care.accessoryFitOffset,
                isBuiltIn: profile.isBuiltIn,
                profileID: profile.id
            )
        }
        .frame(height: 148)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
    }

    private func fitSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }
}
