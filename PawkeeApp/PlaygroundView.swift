import PawkeeCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class PlaygroundSimulation {
    var engine: PetBehaviorEngine
    var activeToy: PetToyEngine?
    var particles: [FloatingParticle] = []
    var isPaused = false
    var liveActivityEnabled = false

    private var petting = PettingDetector()
    private var lastTick: Date?
    private var lastTouchTime: TimeInterval = 0
    private var isDraggingPet = false
    private var isDraggingToy = false
    private var dragOffset: CGPoint = .zero
    private var lastSyncedState: PetState = .idle

    struct FloatingParticle: Identifiable {
        let id = UUID()
        let symbol: String
        var x: CGFloat
        var y: CGFloat
        var age: Double = 0
        let maxAge: Double = 1.15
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
    }

    func applySettings(_ settings: PetSettings) {
        engine.petSize = settings.petSize
        engine.movementSpeed = settings.movementSpeed
        engine.behaviorMode = settings.behaviorMode
        engine.perchOnWindows = settings.isPerchOnWindowsEnabled
        engine.autonomousLiving = settings.isAutonomousLivingEnabled
    }

    func updateBounds(_ size: CGSize) {
        guard size.width > 120, size.height > 180 else { return }
        let rect = CGRect(origin: .zero, size: size)
        engine.screenBounds = rect
        activeToy?.screenBounds = rect

        // Cozy floating shelves for Living Mode climbing & perching!
        let shelfW = min(size.width * 0.48, 220)
        let leftShelf = CGRect(x: 20, y: size.height * 0.30, width: shelfW, height: 22)
        let rightShelf = CGRect(x: max(20, size.width - shelfW - 20), y: size.height * 0.54, width: shelfW, height: 22)
        let shelves = [leftShelf, rightShelf]
        engine.perchSurfaces = shelves
        activeToy?.perchSurfaces = shelves
    }

    func spawnToy(_ kind: PetToyKind) {
        let w = engine.screenBounds.width
        let h = engine.screenBounds.height
        let startX = max(40, min(w - 60, w * 0.5 + CGFloat.random(in: -90...90)))
        let startY = kind == .ball ? h * 0.72 : h * 0.55
        let vx: CGFloat = kind == .ball ? (Bool.random() ? 240 : -240) : 0
        let vy: CGFloat = kind == .ball ? 120 : 0
        var toy = PetToyEngine(
            kind: kind,
            position: CGPoint(x: startX, y: startY),
            velocity: CGVector(dx: vx, dy: vy),
            screenBounds: engine.screenBounds
        )
        toy.perchSurfaces = engine.perchSurfaces
        activeToy = toy
        haptic(.light)
    }

    func toggleSleep() {
        engine.toggleSleep()
        haptic(.soft)
    }

    func toggleLiveActivity(for profile: PetProfile) {
        #if os(iOS)
        if LiveActivityManager.shared.isActive {
            LiveActivityManager.shared.stop()
            liveActivityEnabled = false
        } else {
            LiveActivityManager.shared.start(petName: profile.name, petId: profile.id.uuidString)
            liveActivityEnabled = true
        }
        haptic(.medium)
        #endif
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
            _ = toy.step(dt: dt)
            activeToy = toy.isActive ? toy : nil
        }

        let toyCenter = (activeToy?.isActive == true) ? activeToy?.center : nil
        let events = engine.step(
            dt: dt,
            cursorLocation: nil,
            toyLocation: toyCenter,
            toyKind: activeToy?.kind ?? .ball
        )

        if settings.showParticles {
            emitParticles(events)
        }
        if events.contains(.caughtToy), var toy = activeToy, toy.isActive {
            _ = toy.handlePetCatch(petFacing: engine.facing)
            activeToy = toy.isActive ? toy : nil
            haptic(.light)
        }
        if events.contains(.landed) {
            haptic(.soft)
        }

        particles = particles.compactMap { p in
            var q = p
            q.age += dt
            return q.age < q.maxAge ? q : nil
        }

        if engine.state != lastSyncedState {
            lastSyncedState = engine.state
            let (mood, status, emoji) = statusTuple(for: engine.state)
            store.syncWidgetSnapshot(status: status, emoji: emoji)
            if liveActivityEnabled {
                LiveActivityManager.shared.update(mood: mood, statusText: status, emoji: emoji, energy: engine.state == .sleeping ? 0.45 : 0.92)
            }
        }
    }

    func handleDragChanged(location: CGPoint, viewHeight: CGFloat, settings: PetSettings) {
        let phys = CGPoint(x: location.x, y: viewHeight - location.y)
        let now = Date().timeIntervalSinceReferenceDate

        if !isDraggingToy && !isDraggingPet {
            if var toy = activeToy, toy.isActive {
                let d = toy.size + 24
                let r = CGRect(x: toy.position.x - 12, y: toy.position.y - 12, width: d, height: d)
                if r.contains(phys) {
                    isDraggingToy = true
                    lastTouchTime = now
                    toy.beginDrag()
                    activeToy = toy
                    haptic(.light)
                    return
                }
            }
            let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
            if petRect.contains(phys) {
                isDraggingPet = true
                dragOffset = CGPoint(x: phys.x - engine.position.x, y: phys.y - engine.position.y)
                lastTouchTime = now
                engine.beginDrag()
                haptic(.medium)
                return
            }
        }

        let dt = max(0.004, now - lastTouchTime)
        lastTouchTime = now

        if isDraggingToy, var toy = activeToy {
            let half = toy.size * 0.5
            toy.updateDrag(to: CGPoint(x: phys.x - half, y: phys.y - half), dt: dt)
            activeToy = toy
        } else if isDraggingPet {
            engine.updateDrag(to: CGPoint(x: phys.x - dragOffset.x, y: phys.y - dragOffset.y), dt: dt)
        } else {
            let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
            if petRect.contains(phys), petting.recordHover(at: phys, timestamp: now) {
                let ev = engine.handlePetted()
                if settings.showParticles { emitParticles(ev) }
                haptic(.light)
            }
        }
    }

    func handleDragEnded(settings: PetSettings) {
        if isDraggingToy {
            isDraggingToy = false
            activeToy?.endDrag()
            return
        }
        if isDraggingPet {
            isDraggingPet = false
            let speed = hypot(engine.velocity.dx, engine.velocity.dy)
            engine.endDrag()
            if speed < 24 && engine.position.y <= 4 {
                let ev = engine.handleClick()
                if settings.showParticles { emitParticles(ev) }
                haptic(.light)
            }
        }
    }

    func handleTap(location: CGPoint, viewHeight: CGFloat, settings: PetSettings) {
        let phys = CGPoint(x: location.x, y: viewHeight - location.y)
        let petRect = CGRect(x: engine.position.x, y: engine.position.y, width: engine.petSize, height: engine.petSize)
        if petRect.contains(phys) {
            let ev = engine.handleClick()
            if settings.showParticles { emitParticles(ev) }
            haptic(.medium)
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

    private func statusTuple(for state: PetState) -> (String, String, String) {
        switch state {
        case .sleeping: return ("Sleepy", "Taking a cozy nap", "💤")
        case .eating: return ("Yummy", "Enjoying a treat", "🦴")
        case .happy: return ("Joyful", "Feeling loved!", "❤️")
        case .chasingCursor: return ("Playful", "Chasing the ball", "🎾")
        case .climbing: return ("Curious", "Climbing shelves", "🐾")
        case .walking: return ("Exploring", "Wandering around", "🐾")
        default: return ("Chill", "Hanging out", "🐾")
        }
    }

    private enum HapticStyle { case light, medium, soft }
    private func haptic(_ style: HapticStyle) {
        #if os(iOS)
        let uiStyle: UIImpactFeedbackGenerator.FeedbackStyle
        switch style {
        case .light: uiStyle = .light
        case .medium: uiStyle = .medium
        case .soft: uiStyle = .soft
        }
        UIImpactFeedbackGenerator(style: uiStyle).impactOccurred()
        #endif
    }
}

struct PlaygroundView: View {
    @Environment(PawkeeStore.self) private var store
    @State private var sim = PlaygroundSimulation()

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                TimelineView(.animation) { timeline in
                    Canvas { ctx, size in
                        drawRoomBackdrop(in: &ctx, size: size, shelves: sim.engine.perchSurfaces)

                        if let toy = sim.activeToy, toy.isActive {
                            PawkeeRenderer.drawToy(in: &ctx, toy: toy, viewHeight: size.height)
                        }

                        drawPet(in: &ctx, size: size)

                        for p in sim.particles {
                            let prog = min(1, p.age / p.maxAge)
                            let py = size.height - p.y - CGFloat(prog * 48)
                            var pCtx = ctx
                            pCtx.opacity = max(0, 1 - prog)
                            pCtx.draw(Text(p.symbol).font(.system(size: 22)), at: CGPoint(x: p.x, y: py))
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
                            sim.handleDragChanged(location: value.location, viewHeight: geo.size.height, settings: store.settings)
                        }
                        .onEnded { value in
                            if hypot(value.translation.width, value.translation.height) < 8 {
                                sim.handleTap(location: value.location, viewHeight: geo.size.height, settings: store.settings)
                            }
                            sim.handleDragEnded(settings: store.settings)
                        }
                )
                .onAppear {
                    sim.applySettings(store.settings)
                    sim.updateBounds(geo.size)
                }
                .onChange(of: geo.size) { _, newSize in
                    sim.updateBounds(newSize)
                }
                .onChange(of: store.settings) { _, newSettings in
                    sim.applySettings(newSettings)
                }
            }

            controlBar
        }
    }

    private func drawRoomBackdrop(in ctx: inout GraphicsContext, size: CGSize, shelves: [CGRect]) {
        let bg = Path(CGRect(origin: .zero, size: size))
        ctx.fill(
            bg,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.08, green: 0.10, blue: 0.18),
                    Color(red: 0.13, green: 0.13, blue: 0.25),
                    Color(red: 0.18, green: 0.15, blue: 0.28)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            )
        )

        // Cozy floor strip
        let floorRect = CGRect(x: 0, y: size.height - 10, width: size.width, height: 10)
        ctx.fill(Path(floorRect), with: .color(.white.opacity(0.08)))

        // Floating interactive shelves for Living Mode climbing
        for shelf in shelves {
            let screenY = size.height - shelf.maxY
            let rect = CGRect(x: shelf.minX, y: screenY, width: shelf.width, height: shelf.height)
            let rounded = Path(roundedRect: rect, cornerRadius: 10)
            ctx.fill(rounded, with: .color(.white.opacity(0.11)))
            ctx.stroke(rounded, with: .color(.white.opacity(0.20)), lineWidth: 1)
        }
    }

    private func drawPet(in ctx: inout GraphicsContext, size: CGSize) {
        let eng = sim.engine
        let petSize = eng.petSize
        let left = eng.position.x
        let top = size.height - (eng.position.y + petSize)

        if eng.state != .dragged && eng.state != .climbing {
            let shadowRect = CGRect(
                x: left + petSize * 0.22,
                y: top + petSize - 10,
                width: petSize * 0.56,
                height: max(10, petSize * 0.10)
            )
            ctx.fill(Path(ellipseIn: shadowRect), with: .color(.black.opacity(0.32)))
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
            if engine.state == .chasingCursor && engine.speedRatio > 1.2 {
                pose = Int(engine.gaitPhase * 2) % 2 == 0 ? .run1 : .run2
            } else {
                let walkPoses: [PetPose] = [.walk1, .walk2, .walk3, .walk4]
                let idx = Int(engine.gaitPhase.truncatingRemainder(dividingBy: 1.0) * 4.0) % 4
                pose = walkPoses[max(0, idx)]
            }
        default:
            pose = .idle
        }
        return store.cgImage(for: profile, pose: pose) ?? store.cgImage(for: profile, pose: .idle)
    }

    private var controlBar: some View {
        HStack(spacing: 10) {
            Button {
                sim.spawnToy(.ball)
            } label: {
                Label("Ball", systemImage: "tennisball.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)

            Button {
                sim.spawnToy(.treat)
            } label: {
                Label("Treat", systemImage: "heart.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)

            Button {
                sim.toggleSleep()
            } label: {
                Label(sim.engine.state == .sleeping ? "Wake" : "Nap", systemImage: "moon.zzz.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)

            Button {
                sim.isPaused.toggle()
            } label: {
                Image(systemName: sim.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.bordered)

            #if os(iOS)
            Button {
                sim.toggleLiveActivity(for: store.selectedProfile)
            } label: {
                Image(systemName: sim.liveActivityEnabled ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
            }
            .buttonStyle(.borderedProminent)
            .tint(sim.liveActivityEnabled ? .purple : .blue)
            .accessibilityLabel("Dynamic Island Live Activity")
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }
}
