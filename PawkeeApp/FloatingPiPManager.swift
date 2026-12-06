import Foundation
import PawkeeCore
import SwiftUI

#if os(iOS)
import AVFoundation
import AVKit
import CoreGraphics
import CoreMedia
import CoreVideo
import UIKit

/// Streams live 20 FPS animated frames of the user's real pet into an iOS Picture-in-Picture
/// floating window so the pet stays visibly roaming on top of the Home Screen & other apps!
@MainActor
final class FloatingPiPManager: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = FloatingPiPManager()

    @Published var isFloating = false
    @Published var isReady = false

    let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var timer: Timer?

    private var petName = "Mochi"
    private var walkFrames: [CGImage] = []
    private var phase: Double = 0
    private var petX: CGFloat = 140
    private var dir: CGFloat = 1
    private var frameIndex: Int = 0

    func prepare(profile: PetProfile, store: PawkeeStore) {
        updatePet(profile: profile, store: store)
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)

        if pipController == nil {
            displayLayer.videoGravity = .resizeAspectFill
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer,
                playbackDelegate: self
            )
            let ctrl = AVPictureInPictureController(contentSource: source)
            ctrl.delegate = self
            // Automatically float into PiP when user swipes to the Home Screen!
            ctrl.canStartPictureInPictureAutomaticallyFromInline = true
            pipController = ctrl
        }

        isReady = true
        startFrameTimerIfNeeded()
    }

    func updatePet(profile: PetProfile, store: PawkeeStore) {
        petName = profile.name
        walkFrames = [PetPose.walk1, .walk2, .walk3, .walk4, .idle].compactMap { store.cgImage(for: profile, pose: $0) }
    }

    func toggle(profile: PetProfile, store: PawkeeStore) {
        prepare(profile: profile, store: store)
        guard let ctrl = pipController else { return }
        if ctrl.isPictureInPictureActive {
            ctrl.stopPictureInPicture()
        } else {
            enqueueFrame()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                ctrl.startPictureInPicture()
            }
        }
    }

    func stop() {
        pipController?.stopPictureInPicture()
        timer?.invalidate()
        timer = nil
        isFloating = false
    }

    private func startFrameTimerIfNeeded() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.enqueueFrame()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        enqueueFrame()
    }

    private func enqueueFrame() {
        let w = 480
        let h = 220
        let dt = 1.0 / 20.0
        phase += dt
        petX += dir * 92 * CGFloat(dt)
        if petX > CGFloat(w - 135) { petX = CGFloat(w - 135); dir = -1 }
        if petX < 20 { petX = 20; dir = 1 }
        frameIndex += 1

        var pbOut: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOut) == kCVReturnSuccess,
              let pb = pbOut else { return }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: base,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: cs,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }

        // Warm cozy backdrop
        let grad = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(srgbRed: 0.14, green: 0.13, blue: 0.24, alpha: 1),
                CGColor(srgbRed: 0.25, green: 0.18, blue: 0.30, alpha: 1)
            ] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h), options: [])

        // Wooden floor strip
        ctx.setFillColor(CGColor(srgbRed: 0.44, green: 0.29, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 22))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18))
        ctx.fill(CGRect(x: 0, y: 21, width: CGFloat(w), height: 1.5))

        // Contact shadow
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30))
        ctx.fillEllipse(in: CGRect(x: petX + 24, y: 15, width: 78, height: 14))

        // Real pet walking smoothly
        let petSize: CGFloat = 128
        let bob = abs(CGFloat(sin(phase * 9.0))) * 5.0
        ctx.saveGState()
        ctx.translateBy(x: petX + petSize * 0.5, y: 18 + bob)
        ctx.scaleBy(x: dir >= 0 ? 1 : -1, y: 1)
        ctx.translateBy(x: -petSize * 0.5, y: 0)
        if !walkFrames.isEmpty {
            let idx = (frameIndex / 3) % walkFrames.count
            ctx.draw(walkFrames[idx], in: CGRect(x: 0, y: 0, width: petSize, height: petSize))
        } else {
            ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.67, blue: 0.36, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 24, y: 16, width: 72, height: 54))
            ctx.fillEllipse(in: CGRect(x: 44, y: 54, width: 58, height: 52))
        }
        ctx.restoreGState()

        var fmtOut: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmtOut) == noErr,
              let fmt = fmtOut else { return }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 20),
            presentationTimeStamp: CMTime(value: CMTimeValue(frameIndex), timescale: 20),
            decodeTimeStamp: .invalid
        )
        var sbOut: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sbOut
        ) == noErr, let sb = sbOut else { return }

        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.sampleBufferRenderer.enqueue(sb)
    }

    // MARK: - AVPictureInPictureControllerDelegate
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isFloating = true }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in self.isFloating = false }
    }

    // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}
    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }
    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool { false }
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime) async {}
}

/// Real on-screen UIView hosting `AVSampleBufferDisplayLayer` (placed behind the Playground Canvas)
/// so iOS allows instant & automatic Picture-in-Picture when swiping to the Home Screen!
struct PiPHostView: UIViewRepresentable {
    func makeUIView(context: Context) -> PiPLayerContainerView {
        let view = PiPLayerContainerView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.attach(FloatingPiPManager.shared.displayLayer)
        return view
    }

    func updateUIView(_ uiView: PiPLayerContainerView, context: Context) {
        uiView.attach(FloatingPiPManager.shared.displayLayer)
    }

    final class PiPLayerContainerView: UIView {
        private weak var attachedLayer: AVSampleBufferDisplayLayer?

        func attach(_ sampleLayer: AVSampleBufferDisplayLayer) {
            if sampleLayer.superlayer !== self.layer {
                sampleLayer.removeFromSuperlayer()
                self.layer.addSublayer(sampleLayer)
            }
            attachedLayer = sampleLayer
            sampleLayer.frame = bounds
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attachedLayer?.frame = bounds
        }
    }
}
#else
@MainActor
final class FloatingPiPManager: ObservableObject {
    static let shared = FloatingPiPManager()
    @Published var isFloating = false
    func prepare(profile: PetProfile, store: PawkeeStore) {}
    func updatePet(profile: PetProfile, store: PawkeeStore) {}
    func toggle(profile: PetProfile, store: PawkeeStore) {}
    func stop() {}
}

struct PiPHostView: View {
    var body: some View { EmptyView() }
}
#endif
