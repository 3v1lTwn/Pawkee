import Foundation
import PawkeeCore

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

    private var pipController: AVPictureInPictureController?
    private let displayLayer = AVSampleBufferDisplayLayer()
    private var timer: Timer?
    private var hostView: UIView?

    private var petName = "Mochi"
    private var walkFrames: [CGImage] = []
    private var phase: Double = 0
    private var petX: CGFloat = 120
    private var dir: CGFloat = 1
    private var frameIndex: Int = 0

    func toggle(profile: PetProfile, store: PawkeeStore) {
        if isFloating {
            stop()
            return
        }
        start(profile: profile, store: store)
    }

    func start(profile: PetProfile, store: PawkeeStore) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        // Configure playback audio session so iOS allows background Picture-in-Picture
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)

        petName = profile.name
        walkFrames = [PetPose.walk1, .walk2, .walk3, .walk4, .idle].compactMap { store.cgImage(for: profile, pose: $0) }
        phase = 0
        petX = 160
        dir = 1
        frameIndex = 0

        attachHostLayerIfNeeded()

        if pipController == nil {
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer,
                playbackDelegate: self
            )
            let ctrl = AVPictureInPictureController(contentSource: source)
            ctrl.delegate = self
            ctrl.canStartPictureInPictureAutomaticallyFromInline = true
            pipController = ctrl
        }

        startFrameTimer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.pipController?.startPictureInPicture()
        }
    }

    func stop() {
        pipController?.stopPictureInPicture()
        timer?.invalidate()
        timer = nil
        isFloating = false
    }

    private func attachHostLayerIfNeeded() {
        guard hostView == nil else { return }
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = scene.windows.first else { return }
        let v = UIView(frame: CGRect(x: -10, y: -10, width: 2, height: 2))
        v.alpha = 0.01
        v.isUserInteractionEnabled = false
        displayLayer.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        displayLayer.videoGravity = .resizeAspectFill
        v.layer.addSublayer(displayLayer)
        window.addSubview(v)
        hostView = v
    }

    private func startFrameTimer() {
        timer?.invalidate()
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
        let h = 240
        let dt = 1.0 / 20.0
        phase += dt
        petX += dir * 95 * CGFloat(dt)
        if petX > CGFloat(w - 130) { petX = CGFloat(w - 130); dir = -1 }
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

        // Cozy dark wallpaper backdrop
        let grad = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(srgbRed: 0.11, green: 0.13, blue: 0.24, alpha: 1),
                CGColor(srgbRed: 0.20, green: 0.16, blue: 0.34, alpha: 1)
            ] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h), options: [])

        // Floor line
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 18))

        // Shadow
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.32))
        ctx.fillEllipse(in: CGRect(x: petX + 22, y: 12, width: 76, height: 14))

        // Draw real pet sprite or cozy Mochi silhouette
        let petSize: CGFloat = 122
        let bob = abs(CGFloat(sin(phase * 9.0))) * 5.0
        ctx.saveGState()
        ctx.translateBy(x: petX + petSize * 0.5, y: 16 + bob)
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
        Task { @MainActor in
            self.isFloating = false
            self.timer?.invalidate()
            self.timer = nil
        }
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
#else
@MainActor
final class FloatingPiPManager: ObservableObject {
    static let shared = FloatingPiPManager()
    @Published var isFloating = false
    func toggle(profile: PetProfile, store: PawkeeStore) {}
    func stop() {}
}
#endif
