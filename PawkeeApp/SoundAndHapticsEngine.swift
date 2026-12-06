import AVFoundation
import Foundation
#if os(iOS)
import CoreHaptics
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 100% offline procedural sound effects (`AVAudioEngine`) & CoreHaptics "Purr Engine".
/// Zero external audio assets required; mixes peacefully with background music.
@MainActor
final class SoundAndHapticsEngine {
    static let shared = SoundAndHapticsEngine()

    enum ImpactStyle {
        case light
        case medium
        case soft
    }

    var isSoundEnabled: Bool = true
    var isHapticsEnabled: Bool = true

    private var audioEngine: AVAudioEngine?
    private var playerNodes: [AVAudioPlayerNode] = []
    private var nextPlayerIndex: Int = 0
    private var audioFormat: AVAudioFormat?
    private var buffers: [SFXKind: AVAudioPCMBuffer] = [:]
    private var audioSessionConfigured = false

    #if os(iOS)
    private var hapticEngine: CHHapticEngine?
    private var hapticEngineStarted = false
    private let supportsCoreHaptics: Bool
    #endif

    private enum SFXKind: Hashable {
        case hop
        case bounce
        case crunch
        case pop
        case purrChime
    }

    private init() {
        #if os(iOS)
        self.supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #endif
    }

    func applySettings(soundEnabled: Bool, hapticsEnabled: Bool) {
        isSoundEnabled = soundEnabled
        isHapticsEnabled = hapticsEnabled
        if !soundEnabled {
            for node in playerNodes {
                node.stop()
            }
            if audioEngine?.isRunning == true {
                audioEngine?.pause()
            }
        }
    }

    // MARK: - Procedural Sound Effects

    func playHop() {
        playSFX(.hop)
    }

    func playBounce() {
        playSFX(.bounce)
    }

    func playCrunch() {
        playSFX(.crunch)
    }

    func playPop() {
        playSFX(.pop)
    }

    func playPurrChime() {
        playSFX(.purrChime)
    }

    // MARK: - Haptics & CoreHaptics Purr Engine

    func playImpact(_ style: ImpactStyle) {
        guard isHapticsEnabled else { return }
        #if os(iOS)
        let uiStyle: UIImpactFeedbackGenerator.FeedbackStyle
        switch style {
        case .light: uiStyle = .light
        case .medium: uiStyle = .medium
        case .soft: uiStyle = .soft
        }
        UIImpactFeedbackGenerator(style: uiStyle).impactOccurred()
        #elseif os(macOS)
        let pattern: NSHapticFeedbackManager.FeedbackPattern = (style == .soft) ? .alignment : .generic
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        #endif
    }

    /// Plays a rhythmic soft CoreHaptics purr pattern when petting the pet on iOS.
    func playPurr() {
        guard isHapticsEnabled else { return }
        #if os(iOS)
        guard supportsCoreHaptics, let engine = ensureHapticEngine() else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.65)
            return
        }

        // Gentle rhythmic 24 Hz tactile purr: 10 soft pulses over ~0.42s with swell & fade
        var events: [CHHapticEvent] = []
        let pulseCount = 10
        let step: TimeInterval = 0.042
        for i in 0..<pulseCount {
            let progress = Double(i) / Double(max(1, pulseCount - 1))
            let envelope = sin(progress * .pi)
            let intensity = Float(0.22 + 0.36 * envelope)
            let sharpness: Float = 0.14
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ],
                relativeTime: Double(i) * step
            )
            events.append(event)
        }

        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try startPattern(pattern, on: engine)
        } catch {
            hapticEngineStarted = false
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
        }
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #endif
    }

    /// Plays a crisp tactile bounce haptic when a toy bounces off a wall, shelf, or floor.
    func playBounceHaptic() {
        guard isHapticsEnabled else { return }
        #if os(iOS)
        guard supportsCoreHaptics, let engine = ensureHapticEngine() else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
            return
        }

        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.68)
            ],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            try startPattern(pattern, on: engine)
        } catch {
            hapticEngineStarted = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
        }
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #endif
    }

    // MARK: - Private CoreHaptics Setup

    #if os(iOS)
    /// Installed from a nonisolated context so Swift 6 does not insert a main-queue assertion
    /// on CoreHaptics background XPC callbacks.
    nonisolated private static func installHapticHandlers(on engine: CHHapticEngine, owner: SoundAndHapticsEngine) {
        engine.stoppedHandler = { [weak owner] _ in
            Task { @MainActor [weak owner] in
                owner?.hapticEngineStarted = false
            }
        }
        engine.resetHandler = { [weak owner] in
            Task { @MainActor [weak owner] in
                owner?.hapticEngineStarted = false
            }
        }
    }

    private func ensureHapticEngine() -> CHHapticEngine? {
        if hapticEngine == nil {
            do {
                let created = try CHHapticEngine()
                created.playsHapticsOnly = true
                created.isAutoShutdownEnabled = true
                Self.installHapticHandlers(on: created, owner: self)
                hapticEngine = created
            } catch {
                return nil
            }
        }
        guard let engine = hapticEngine else { return nil }
        if !hapticEngineStarted {
            do {
                try engine.start()
                hapticEngineStarted = true
            } catch {
                return nil
            }
        }
        return engine
    }

    private func startPattern(_ pattern: CHHapticPattern, on engine: CHHapticEngine) throws {
        do {
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // CoreHaptics auto-shutdown may have stopped the engine just before stoppedHandler ran; retry once.
            try engine.start()
            hapticEngineStarted = true
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        }
    }
    #endif

    // MARK: - Private Procedural AVAudioEngine Synthesis

    private func playSFX(_ kind: SFXKind) {
        guard isSoundEnabled else { return }
        guard ensureAudioReady(),
              !playerNodes.isEmpty,
              let buffer = buffer(for: kind) else { return }

        if audioEngine?.isRunning != true {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(true, options: [])
            #endif
            audioEngine?.prepare()
            try? audioEngine?.start()
        }
        let player = playerNodes[nextPlayerIndex % playerNodes.count]
        nextPlayerIndex = (nextPlayerIndex + 1) % playerNodes.count
        if !player.isPlaying {
            player.play()
        }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
    }

    private func ensureAudioReady() -> Bool {
        #if os(iOS)
        if !audioSessionConfigured {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
                try session.setActive(true, options: [])
                audioSessionConfigured = true
            } catch {
                return false
            }
        }
        #else
        audioSessionConfigured = true
        #endif

        if audioEngine == nil {
            let engine = AVAudioEngine()
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else {
                return false
            }
            var nodes: [AVAudioPlayerNode] = []
            for _ in 0..<4 {
                let node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                nodes.append(node)
            }
            engine.mainMixerNode.outputVolume = 0.55
            do {
                try engine.start()
                for node in nodes {
                    node.play()
                }
                self.audioEngine = engine
                self.playerNodes = nodes
                self.nextPlayerIndex = 0
                self.audioFormat = format
            } catch {
                return false
            }
        }
        return audioEngine != nil && !playerNodes.isEmpty && audioFormat != nil
    }

    private func buffer(for kind: SFXKind) -> AVAudioPCMBuffer? {
        if let cached = buffers[kind] {
            return cached
        }
        guard let format = audioFormat else { return nil }
        let synthesized: AVAudioPCMBuffer?
        switch kind {
        case .hop:
            synthesized = synthesizeSweep(
                format: format,
                duration: 0.085,
                startFreq: 320,
                endFreq: 580,
                gain: 0.22,
                triangleMix: 0.35
            )
        case .bounce:
            synthesized = synthesizeSweep(
                format: format,
                duration: 0.070,
                startFreq: 215,
                endFreq: 125,
                gain: 0.24,
                triangleMix: 0.25
            )
        case .crunch:
            synthesized = synthesizeCrunch(format: format)
        case .pop:
            synthesized = synthesizeSweep(
                format: format,
                duration: 0.055,
                startFreq: 420,
                endFreq: 1180,
                gain: 0.22,
                triangleMix: 0.10
            )
        case .purrChime:
            synthesized = synthesizePurrChime(format: format)
        }
        if let synthesized {
            buffers[kind] = synthesized
        }
        return synthesized
    }

    private func synthesizeSweep(
        format: AVAudioFormat,
        duration: Double,
        startFreq: Double,
        endFreq: Double,
        gain: Float,
        triangleMix: Double
    ) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(max(1, Int(sampleRate * duration)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frameCount

        var phase: Double = 0
        for i in 0..<Int(frameCount) {
            let t = Double(i) / Double(frameCount)
            let freq = startFreq + (endFreq - startFreq) * t
            phase += (2.0 * .pi * freq) / sampleRate
            let sine = sin(phase)
            let tri = (2.0 / .pi) * asin(sine)
            let wave = sine * (1.0 - triangleMix) + tri * triangleMix
            let attack = min(1.0, t / 0.08)
            let decay = pow(1.0 - t, 1.8)
            channel[i] = Float(wave * attack * decay) * gain
        }
        return buffer
    }

    private func synthesizeCrunch(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.13
        let frameCount = AVAudioFrameCount(max(1, Int(sampleRate * duration)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frameCount

        // Deterministic soft noise + cute double-pip envelope for cozy treat crunch
        var seed: UInt32 = 0x5A17_9C21
        var lp: Double = 0
        for i in 0..<Int(frameCount) {
            let t = Double(i) / Double(frameCount)
            seed = seed &* 1664525 &+ 1013904223
            let white = (Double(seed & 0xFFFF) / 32768.0) - 1.0
            lp = lp * 0.65 + white * 0.35

            let pip1 = exp(-pow((t - 0.22) / 0.11, 2.0))
            let pip2 = exp(-pow((t - 0.66) / 0.14, 2.0))
            let env = (pip1 * 0.9 + pip2 * 0.75) * (1.0 - t * 0.35)
            let tone = sin(2.0 * .pi * (540.0 + 180.0 * t) * (Double(i) / sampleRate)) * 0.35
            channel[i] = Float((lp * 0.65 + tone) * env) * 0.24
        }
        return buffer
    }

    private func synthesizePurrChime(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.22
        let frameCount = AVAudioFrameCount(max(1, Int(sampleRate * duration)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frameCount

        // Warm two-note soft sine chime (C5 + E5)
        for i in 0..<Int(frameCount) {
            let sec = Double(i) / sampleRate
            let t = Double(i) / Double(frameCount)
            let note1 = sin(2.0 * .pi * 523.25 * sec) * exp(-sec * 12.0)
            let note2Start = max(0.0, sec - 0.055)
            let note2Env = sec >= 0.055 ? exp(-note2Start * 11.0) : 0.0
            let note2 = sin(2.0 * .pi * 659.25 * note2Start) * note2Env
            let attack = min(1.0, t / 0.05)
            channel[i] = Float((note1 * 0.6 + note2 * 0.7) * attack) * 0.20
        }
        return buffer
    }
}
