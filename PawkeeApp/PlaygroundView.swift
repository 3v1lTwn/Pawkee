import PawkeeCore
import PhotosUI
import SwiftUI
#if os(iOS)
import UIKit
#endif

enum RoomTheme: String, CaseIterable, Identifiable {
    case cozyLoft = "Cozy Loft"
    case midnight = "Midnight"
    case sunnyPark = "Sunny Park"

    private static let defaultsKey = "pawkee.roomTheme.v1"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .cozyLoft: return "lamp.floor.fill"
        case .midnight: return "moon.stars.fill"
        case .sunnyPark: return "sun.max.fill"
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
    var engine: PetBehaviorEngine
    var activeToy: PetToyEngine?
    var particles: [FloatingParticle] = []
    var bubbles: [FloatingBubble] = []
    var isLaserActive = false
    var laserLocation: CGPoint?
    var laserTrail: [LaserTrailPoint] = []
    var isPaused = false
    var liveActivityEnabled = false
    var liveActivityNotice: String?
    var statusLabel = "Exploring"
    var statusEmoji = "🐾"

    private var petting = PettingDetector()
    private var lastTick: Date?
    private var lastTouchTime: TimeInterval = 0
    private var dragStartLocation: CGPoint?
    private var maxDragDistance: CGFloat = 0
    private var pendingPetDrag = false
    private var pendingToyDrag = false
    private var isDraggingPet = false
    private var isDraggingToy = false
    private var dragOffset: CGPoint = .zero
    private var touchTarget: CGPoint?
    private var hapticsEnabled = true
    private var lastSyncedStatusKey = ""
    private var napSecondsBuffer: TimeInterval = 0
    private var laserPounceCooldown: TimeInterval = 0
    private var laserMovedSincePounce = true
    private var lastPouncedLaserLocation: CGPoint?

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
        let maxAge: Double = 9.0
    }

    struct LaserTrailPoint: Identifiable {
        let id = UUID()
        var x: CGFloat
        var y: CGFloat
        var age: Double = 0
        let maxAge: Double = 0.28
    }

    init(bounds: CGRect = CGRect(x: 0, y: 0, width: 390, height: 640), settings: PetSettings = PetSettings()) {
        self.engine = PetBehaviorEngine(
            screenBounds: bounds,
            petSize: settings.petSize,
            behaviorMode: settings.behaviorMode,
            movementSpeed: settings.movementSpeed
        )
        self.engine.perchOnWindows = settings.isPerchOnWindowsEnabled
        self.engine.autonomousLiving = settings.isAutonomousLivingEnabled
        self.hapticsEnabled = settings.isHapticsEnabled
        self.liveActivityEnabled = LiveActivityManager.shared.isActive
    }

    private func scaledToySize(for petSize: CGFloat) -> CGFloat {
        max(18, min(52, petSize * 0.25))
    }

    func applySettings(_ settings: PetSettings) {
        engine.petSize = settings.petSize
        engine.movementSpeed = settings.movementSpeed
        engine.behaviorMode = isLaserActive ? .followMouse : settings.behaviorMode
        engine.perchOnWindows = settings.isPerchOnWindowsEnabled
        engine.autonomousLiving = settings.isAutonomousLivingEnabled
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

    func updateBounds(_ size: CGSize) {
        guard size.width > 120, size.height > 180 else { return }
        let rect = CGRect(origin: .zero, size: size)
        engine.screenBounds = rect
        activeToy?.screenBounds = rect

        // Two staggered cozy wooden shelves for Living Mode leaping & climbing
        let shelfW = min(size.width * 0.46, 210)
        let leftShelf = CGRect(x: 18, y: size.height * 0.27, width: shelfW, height: 20)
        let rightShelf = CGRect(x: max(18, size.width - shelfW - 18), y: size.height * 0.50, width: shelfW, height: 20)
        let shelves = [leftShelf, rightShelf]
        engine.perchSurfaces = shelves
        activeToy?.perchSurfaces = shelves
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
        if engine.state == .sleeping {
            engine.wakeUp()
        }
        let w = engine.screenBounds.width
        let h = engine.screenBounds.height
        let startX = max(40, min(w - 60, w * 0.5 + CGFloat.random(in: -90...90)))
        let startY = kind == .ball ? h * 0.72 : h * 0.55
        let vx: CGFloat = kind == .ball ? (Bool.random() ? 240 : -240) : 0
        let vy: CGFloat = kind == .ball ? 120 : 0
        let toySize = scaledToySize(for: engine.petSize)
        var toy = PetToyEngine(
            kind: kind,
            position: CGPoint(x: startX, y: startY),
            velocity: CGVector(dx: vx, dy: vy),
            screenBounds: engine.screenBounds,
            size: toySize
        )
        toy.perchSurfaces = engine.perchSurfaces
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
            if engine.state == .sleeping {
                engine.wakeUp()
            }
            engine.behaviorMode = .followMouse
            let w = engine.screenBounds.width
            let initialX = max(40, min(w - 40, engine.petCenter.x > w * 0.5 ? w * 0.25 : w * 0.75))
            let initial = CGPoint(x: initialX, y: max(28, engine.floorY + 26))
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
            engine.behaviorMode = settings.behaviorMode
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
            if hypot(phys.x - prev.x, phys.y - prev.y) >= 18 {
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
        if engine.state == .sleeping {
            engine.wakeUp()
        }
        let w = max(200, engine.screenBounds.width)
        let h = max(240, engine.screenBounds.height)
        let count = Int.random(in: 5...7)
        for i in 0..<count {
            let spread = CGFloat(i + 1) / CGFloat(count + 1)
            let bx = max(32, min(w - 32, w * spread + CGFloat.random(in: -28...28)))
            let by = max(24, engine.floorY + CGFloat.random(in: 24...(h * 0.28)))
            bubbles.append(FloatingBubble(
                x: bx,
                y: by,
                radius: CGFloat.random(in: 17...27),
                vy: CGFloat.random(in: 30...54),
                wobblePhase: Double.random(in: 0...(Double.pi * 2)),
                wobbleAmp: CGFloat.random(in: 14...28)
            ))
        }
        SoundAndHapticsEngine.shared.playHop()
        SoundAndHapticsEngine.shared.playImpact(.light)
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
        engine.toggleSleep()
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
        pendingPetDrag = false
        pendingToyDrag = false
        if isDraggingToy {
            isDraggingToy = false
            activeToy?.endDrag()
        }
        if isDraggingPet {
            isDraggingPet = false
            engine.endDrag()
        }
    }

    func step(at date: Date, settings: PetSettings, store: PawkeeStore) {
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

        if var toy = activeToy {
            let toyEvents = toy.step(dt: dt)
            if toyEvents.contains(.bounced) {
                SoundAndHapticsEngine.shared.playBounce()
                SoundAndHapticsEngine.shared.playBounceHaptic()
            }
            activeToy = toy.isActive ? toy : nil
        }

        if isLaserActive && engine.behaviorMode != .followMouse {
            engine.behaviorMode = .followMouse
        } else if !isLaserActive && engine.behaviorMode != settings.behaviorMode {
            engine.behaviorMode = settings.behaviorMode
        }

        let toyCenter = (activeToy?.isActive == true) ? activeToy?.center : nil
        let cursor = isLaserActive ? laserLocation : ((settings.behaviorMode == .followMouse) ? touchTarget : nil)
        let events = engine.step(
            dt: dt,
            cursorLocation: cursor,
            toyLocation: toyCenter,
            toyKind: activeToy?.kind ?? .ball
        )

        if settings.showParticles {
            emitParticles(events)
        }
        if events.contains(.caughtToy), var toy = activeToy, toy.isActive {
            let caughtKind = toy.kind
            toy.handlePetCatch(petFacing: engine.facing)
            activeToy = toy.isActive ? toy : nil
            if caughtKind == .treat {
                SoundAndHapticsEngine.shared.playCrunch()
                SoundAndHapticsEngine.shared.playImpact(.light)
                store.recordTreatEaten()
            } else {
                SoundAndHapticsEngine.shared.playBounce()
                SoundAndHapticsEngine.shared.playBounceHaptic()
                store.recordBallCaught()
            }
        }
        if events.contains(.landed) {
            SoundAndHapticsEngine.shared.playImpact(.soft)
        }

        // Laser pounce detection (reachable at all pet sizes; requires moving laser between pounces)
        if laserPounceCooldown > 0 {
            laserPounceCooldown = max(0, laserPounceCooldown - dt)
        }
        if isLaserActive,
           laserMovedSincePounce,
           laserPounceCooldown <= 0,
           engine.state != .happy,
           engine.state != .sleeping,
           let laser = laserLocation {
            let dx = abs(engine.petCenter.x - laser.x)
            let dy = abs(engine.petCenter.y - laser.y)
            let horizontalReach = max(engine.petSize * 0.65, PetBehaviorEngine.cursorStopDistance + 24)
            let verticalReach = max(engine.petSize * 0.90, 90)
            if dx <= horizontalReach && dy <= verticalReach {
                laserPounceCooldown = 1.1
                laserMovedSincePounce = false
                lastPouncedLaserLocation = laser
                _ = engine.handleClick()
                if settings.showParticles {
                    particles.append(FloatingParticle(symbol: "✨", x: laser.x, y: laser.y + 16))
                }
                SoundAndHapticsEngine.shared.playHop()
                SoundAndHapticsEngine.shared.playImpact(.light)
                store.recordLaserPounced()
            }
        }
        laserTrail = laserTrail.compactMap { pt in
            var next = pt
            next.age += dt
            return next.age < next.maxAge ? next : nil
        }

        // Floating bubbles physics & pet pop detection
        if !bubbles.isEmpty {
            let petHitRect = CGRect(
                x: engine.position.x - 10,
                y: engine.position.y - 10,
                width: engine.petSize + 20,
                height: engine.petSize + 20
            )
            var remainingBubbles: [FloatingBubble] = []
            for var b in bubbles {
                b.age += dt
                b.y += b.vy * CGFloat(dt)
                b.wobblePhase += dt * 2.4
                b.x += sin(b.wobblePhase) * b.wobbleAmp * CGFloat(dt)
                if b.age >= b.maxAge || b.y > engine.screenBounds.maxY + 40 {
                    continue
                }
                if petHitRect.contains(CGPoint(x: b.x, y: b.y)) {
                    if settings.showParticles {
                        particles.append(FloatingParticle(symbol: "✨", x: b.x, y: b.y))
                    }
                    SoundAndHapticsEngine.shared.playPop()
                    SoundAndHapticsEngine.shared.playImpact(.light)
                    store.recordBubblePopped()
                    continue
                }
                remainingBubbles.append(b)
            }
            bubbles = remainingBubbles
        }

        // Cozy nap energy recharge
        if engine.state == .sleeping {
            napSecondsBuffer += dt
            if napSecondsBuffer >= 5.0 {
                store.recordNap(seconds: napSecondsBuffer)
                napSecondsBuffer = 0
            }
        } else if napSecondsBuffer > 0 {
            store.recordNap(seconds: napSecondsBuffer)
            napSecondsBuffer = 0
        }

        particles = particles.compactMap { p in
            var q = p
            q.age += dt
            return q.age < q.maxAge ? q : nil
        }

        let activeToyKind = (activeToy?.isActive == true) ? activeToy?.kind : nil
        let careMood = store.careState.moodLabel
        let energyBucket = Int((store.careState.energy * 20.0).rounded())
        let statusKey = "\(engine.state.rawValue)|\(activeToyKind?.rawValue ?? "none")|\(isLaserActive)|\(careMood)|\(energyBucket)"
        if statusKey != lastSyncedStatusKey {
            lastSyncedStatusKey = statusKey
            let (mood, status, emoji) = statusTuple(for: engine.state, toyKind: activeToyKind, careMood: careMood)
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
            let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
            if petRect.contains(phys) {
                pendingPetDrag = true
                dragOffset = CGPoint(x: phys.x - engine.position.x, y: phys.y - engine.position.y)
                return
            }
            if settings.behaviorMode == .followMouse {
                touchTarget = phys
            }
            return
        }

        let moveDist = hypot(location.x - (dragStartLocation?.x ?? location.x), location.y - (dragStartLocation?.y ?? location.y))
        maxDragDistance = max(maxDragDistance, moveDist)

        // Only escalate a touch on the pet/toy into an actual drag once the finger moves >= 10pt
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
        } else if pendingPetDrag && !isDraggingPet && moveDist >= 10 {
            pendingPetDrag = false
            isDraggingPet = true
            lastTouchTime = now
            engine.beginDrag()
            haptic(.medium)
        }

        let dt = max(0.004, now - lastTouchTime)
        lastTouchTime = now

        if isDraggingToy, var toy = activeToy {
            let half = toy.size * 0.5
            toy.updateDrag(to: CGPoint(x: phys.x - half, y: phys.y - half), dt: dt)
            activeToy = toy
        } else if isDraggingPet {
            engine.updateDrag(to: CGPoint(x: phys.x - dragOffset.x, y: phys.y - dragOffset.y), dt: dt)
        } else if !pendingPetDrag && !pendingToyDrag {
            if settings.behaviorMode == .followMouse {
                touchTarget = phys
            }
            let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
            if petRect.contains(phys), petting.recordHover(at: phys, timestamp: now) {
                let ev = engine.handlePetted()
                if settings.showParticles { emitParticles(ev) }
                SoundAndHapticsEngine.shared.playPurr()
                SoundAndHapticsEngine.shared.playPurrChime()
                store.recordPetted()
            }
        }
    }

    func handleDragEnded(location: CGPoint, viewHeight: CGFloat, settings: PetSettings, store: PawkeeStore) {
        guard !isPaused else {
            dragStartLocation = nil
            maxDragDistance = 0
            pendingPetDrag = false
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
        let wasTap = !isDraggingToy && !isDraggingPet && totalTravel < 10
        dragStartLocation = nil
        maxDragDistance = 0
        pendingPetDrag = false
        pendingToyDrag = false

        if isDraggingToy {
            isDraggingToy = false
            activeToy?.endDrag()
            return
        }
        if isDraggingPet {
            isDraggingPet = false
            engine.endDrag()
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
            store.recordBubblePopped()
            return
        }

        let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
        if petRect.contains(phys) {
            let ev = engine.handleClick()
            if settings.showParticles { emitParticles(ev) }
            SoundAndHapticsEngine.shared.playHop()
            SoundAndHapticsEngine.shared.playPurr()
            store.recordPetted()
        } else if settings.behaviorMode == .followMouse {
            touchTarget = phys
        }
    }

    private func emitParticles(_ events: [PetInteractionEvent]) {
        let cx = engine.position.x + engine.petSize * 0.5
        let cy = engine.position.y + engine.petSize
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
            case nil: return ("Curious", "Following you", "🐾")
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

    var body: some View {
        ZStack {
            // Optional user wallpaper behind the interactive canvas
            if let customWallpaper {
                customWallpaper
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .overlay(Color.black.opacity(0.18))
            }

            // VStack guarantees the pet floor is ALWAYS cleanly above the bottom action dock!
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    GeometryReader { geo in
                        TimelineView(.animation) { timeline in
                            Canvas { ctx, size in
                                if customWallpaper == nil {
                                    drawRoomBackdrop(in: &ctx, size: size, theme: theme)
                                }
                                drawShelves(in: &ctx, size: size, shelves: sim.engine.perchSurfaces, theme: theme)

                                if let toy = sim.activeToy, toy.isActive {
                                    PawkeeRenderer.drawToy(in: &ctx, toy: toy, viewHeight: size.height)
                                }

                                drawBubbles(in: &ctx, size: size)
                                drawPet(in: &ctx, size: size)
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
                                sim.step(at: newDate, settings: store.settings, store: store)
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
                        }
                        .onChange(of: geo.size) { _, newSize in
                            sim.updateBounds(newSize)
                            consumePendingToyIfNeeded(for: newSize)
                        }
                        .onChange(of: store.settings) { _, newSettings in
                            sim.applySettings(newSettings)
                        }
                        .onChange(of: store.selectedProfile.id) { _, _ in
                            sim.refreshLiveActivityIfNeeded(for: store.selectedProfile, store: store)
                        }
                        .onChange(of: store.pendingToySpawn) { _, _ in
                            consumePendingToyIfNeeded(for: geo.size)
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

            // Cycle Room Theme
            Button {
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
                title: sim.engine.state == .sleeping ? "Wake" : "Nap",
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
        }
    }

    private func drawShelves(in ctx: inout GraphicsContext, size: CGSize, shelves: [CGRect], theme: RoomTheme) {
        for (idx, shelf) in shelves.enumerated() {
            let screenY = size.height - shelf.maxY
            let rect = CGRect(x: shelf.minX, y: screenY, width: shelf.width, height: shelf.height)
            let rounded = Path(roundedRect: rect, cornerRadius: 8)

            // Drop shadow under shelf
            let shadowRect = rect.offsetBy(dx: 0, dy: 6)
            ctx.fill(Path(roundedRect: shadowRect, cornerRadius: 8), with: .color(.black.opacity(0.24)))

            // Wall brackets
            let b1 = CGRect(x: rect.minX + 20, y: rect.maxY - 2, width: 7, height: 14)
            let b2 = CGRect(x: rect.maxX - 27, y: rect.maxY - 2, width: 7, height: 14)
            ctx.fill(Path(roundedRect: b1, cornerRadius: 3), with: .color(.black.opacity(0.35)))
            ctx.fill(Path(roundedRect: b2, cornerRadius: 3), with: .color(.black.opacity(0.35)))

            // Shelf plank fill
            let plankColors: [Color]
            switch theme {
            case .cozyLoft, .sunnyPark:
                plankColors = [Color(red: 0.66, green: 0.45, blue: 0.28), Color(red: 0.48, green: 0.31, blue: 0.18)]
            case .midnight:
                plankColors = [Color.white.opacity(0.22), Color.white.opacity(0.10)]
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

    private func drawPet(in ctx: inout GraphicsContext, size: CGSize) {
        let eng = sim.engine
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

        var petCtx = ctx
        petCtx.translateBy(x: left + petSize * 0.5, y: top + petSize + bob)
        if eng.state == .climbing {
            petCtx.translateBy(x: 0, y: -petSize * 0.5)
            petCtx.rotate(by: .degrees(eng.facing == .right ? -52 : 52))
            petCtx.translateBy(x: 0, y: petSize * 0.5)
        }
        petCtx.scaleBy(x: sx, y: sy)
        petCtx.translateBy(x: -petSize * 0.5, y: -petSize)

        let profile = store.selectedProfile
        if let cg = selectSprite(for: profile, engine: eng) {
            let img = Image(decorative: cg, scale: 1.0)
            petCtx.draw(img, in: CGRect(x: 0, y: 0, width: petSize, height: petSize))
        } else {
            PawkeeRenderer.drawMochi(
                in: &petCtx,
                size: petSize,
                animationPhase: eng.animationPhase,
                gaitPhase: eng.gaitPhase,
                state: eng.state
            )
        }
        PawkeeRenderer.drawAccessory(
            in: &petCtx,
            size: petSize,
            accessory: store.careState.equippedAccessory,
            isBuiltIn: profile.isBuiltIn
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

    private func selectSprite(for profile: PetProfile, engine: PetBehaviorEngine) -> CGImage? {
        guard !profile.isBuiltIn else { return nil }
        let pose: PetPose
        switch engine.state {
        case .sleeping: pose = .sleeping
        case .eating: pose = .petted
        case .happy: pose = .happy
        case .falling, .dragged: pose = .jump
        case .walking, .chasingCursor, .climbing:
            let runPoses = PetPose.runCyclePoses.filter { profile.fileName(for: $0) != nil }
            let walkPoses = PetPose.walkCyclePoses.filter { profile.fileName(for: $0) != nil }
            if engine.state == .chasingCursor && engine.speedRatio > 1.2 && !runPoses.isEmpty {
                let idx = Int(engine.gaitPhase * Double(runPoses.count)) % runPoses.count
                pose = runPoses[max(0, idx)]
            } else if !walkPoses.isEmpty {
                let frac = engine.gaitPhase.truncatingRemainder(dividingBy: 1.0)
                let idx = Int(frac * Double(walkPoses.count)) % walkPoses.count
                pose = walkPoses[max(0, idx)]
            } else {
                pose = .idle
            }
        default:
            let cycle = engine.animationPhase.truncatingRemainder(dividingBy: 5.0)
            pose = (cycle >= 3.2 && cycle < 4.6) ? .idle2 : .idle
        }
        return store.cgImage(for: profile, pose: pose) ?? store.cgImage(for: profile, pose: .idle)
    }
}

private struct CareAndAccessoriesSheet: View {
    @Environment(PawkeeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let care = store.careState
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Header Card: Mood, Bond Level & Streak
                    VStack(spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.selectedProfile.name)
                                    .font(.title2.bold())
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

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                            ForEach(PetAccessory.allCases) { accessory in
                                let unlocked = accessory.isUnlocked(at: care.bondLevel)
                                let equipped = care.equippedAccessory == accessory
                                Button {
                                    if unlocked {
                                        store.equipAccessory(accessory)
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
}
