#if os(iOS)
@preconcurrency import ARKit
@preconcurrency import AVFoundation
import PawkeeCore
import SceneKit
import SwiftUI
import UIKit

/// 100% offline live camera backdrop + real-world surface detection for iOS Camera mode.
/// - Back camera on ARKit devices: `ARSCNView` (`ARWorldTrackingConfiguration`, horizontal planes + Vision hand pose).
/// - Front camera / non-ARKit devices: `AVCaptureVideoPreviewLayer` + Vision hand pose & horizontal rectangles.
/// Gracefully handles denied permissions or unavailable cameras (e.g. Simulator) without crashing.
struct CameraBackdropView: View {
    let cameraPosition: AVCaptureDevice.Position
    let onSurfacesUpdated: @MainActor ([DetectedCameraSurface]) -> Void

    @State private var statusMessage: String?

    var body: some View {
        ZStack {
            CameraSurfaceHostRepresentable(
                cameraPosition: cameraPosition,
                onSurfacesUpdated: onSurfacesUpdated,
                statusMessage: $statusMessage
            )

            if let statusMessage {
                VStack(spacing: 10) {
                    Image(systemName: "camera.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.8))
                    Text(statusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.vertical, 16)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .background(Color.black)
    }
}

private struct CameraSurfaceHostRepresentable: UIViewRepresentable {
    let cameraPosition: AVCaptureDevice.Position
    let onSurfacesUpdated: @MainActor ([DetectedCameraSurface]) -> Void
    @Binding var statusMessage: String?

    func makeCoordinator() -> CameraBackendCoordinator {
        CameraBackendCoordinator(onSurfacesUpdated: onSurfacesUpdated)
    }

    func makeUIView(context: Context) -> CameraHostUIView {
        let view = CameraHostUIView()
        view.onLayoutChange = { [weak coordinator = context.coordinator] size, orientation in
            coordinator?.updateViewport(size: size, orientation: orientation)
        }
        context.coordinator.attach(hostView: view)
        context.coordinator.startIfAuthorized(position: cameraPosition) { message in
            statusMessage = message
            view.updateVideoRotation()
        }
        return view
    }

    func updateUIView(_ uiView: CameraHostUIView, context: Context) {
        let orientation = uiView.window?.windowScene?.interfaceOrientation ?? .portrait
        context.coordinator.updateViewport(size: uiView.bounds.size, orientation: orientation)
        context.coordinator.switchPositionIfNeeded(to: cameraPosition) { message in
            statusMessage = message
            uiView.updateVideoRotation()
        }
        uiView.updateVideoRotation()
    }

    static func dismantleUIView(_ uiView: CameraHostUIView, coordinator: CameraBackendCoordinator) {
        coordinator.stop()
        uiView.detachAll()
    }
}

/// Container UIView that hosts either `ARSCNView` (back camera + ARKit) or `AVCaptureVideoPreviewLayer`
/// (front camera / non-ARKit fallback) with 1:1 viewport coordinate alignment.
private final class CameraHostUIView: UIView {
    var onLayoutChange: ((CGSize, UIInterfaceOrientation) -> Void)?

    private(set) var arView: ARSCNView?
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func activateARView() -> ARSCNView {
        teardownPreviewLayer()
        if let existing = arView {
            existing.frame = bounds
            return existing
        }
        let view = ARSCNView(frame: bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.scene = SCNScene()
        view.showsStatistics = false
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        view.rendersMotionBlur = false
        view.backgroundColor = .black
        addSubview(view)
        arView = view
        return view
    }

    func activatePreviewLayer(for session: AVCaptureSession) {
        teardownARView()
        if let existing = previewLayer {
            if existing.session !== session {
                existing.session = session
            }
            existing.frame = bounds
            updateVideoRotation()
            return
        }
        let pLayer = AVCaptureVideoPreviewLayer(session: session)
        pLayer.videoGravity = .resizeAspectFill
        pLayer.frame = bounds
        layer.addSublayer(pLayer)
        previewLayer = pLayer
        updateVideoRotation()
    }

    func teardownARView() {
        arView?.session.pause()
        arView?.session.delegate = nil
        arView?.removeFromSuperview()
        arView = nil
    }

    func teardownPreviewLayer() {
        previewLayer?.session = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
    }

    func detachAll() {
        teardownARView()
        teardownPreviewLayer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        arView?.frame = bounds
        previewLayer?.frame = bounds
        updateVideoRotation()
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        onLayoutChange?(bounds.size, orientation)
    }

    func updateVideoRotation() {
        guard let connection = previewLayer?.connection else { return }
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        let angle: CGFloat
        switch orientation {
        case .portrait: angle = 90
        case .portraitUpsideDown: angle = 270
        case .landscapeLeft: angle = 180
        case .landscapeRight: angle = 0
        default: angle = 90
        }
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }
}

/// Manages camera authorization, ARKit/AVFoundation backend lifecycle, and front/back switching.
/// Deliberately NOT `@MainActor` so background queue work never triggers Swift 6 main-queue assertions.
private final class CameraBackendCoordinator: @unchecked Sendable {
    private let detector: CameraSurfaceDetector
    private let avSession = AVCaptureSession()
    private let avSessionQueue = DispatchQueue(label: "com.3v1ltwn.pawkee.camera.session", qos: .userInitiated)
    private let videoOutputQueue = DispatchQueue(label: "com.3v1ltwn.pawkee.camera.output", qos: .userInitiated)

    private weak var hostView: CameraHostUIView?
    private var currentPosition: AVCaptureDevice.Position = .back
    private var isAuthorized = false
    private var isStopped = false
    private var lastViewportSize: CGSize = .zero
    private var lastOrientation: UIInterfaceOrientation = .portrait

    init(onSurfacesUpdated: @escaping @MainActor ([DetectedCameraSurface]) -> Void) {
        self.detector = CameraSurfaceDetector(onSurfacesUpdated: onSurfacesUpdated)
    }

    @MainActor
    func attach(hostView: CameraHostUIView) {
        self.hostView = hostView
    }

    func updateViewport(size: CGSize, orientation: UIInterfaceOrientation) {
        lastViewportSize = size
        lastOrientation = orientation
        detector.updateViewport(size: size, orientation: orientation, position: currentPosition)
    }

    func startIfAuthorized(
        position: AVCaptureDevice.Position,
        onStatus: @escaping @MainActor (String?) -> Void
    ) {
        currentPosition = position
        detector.updateViewport(size: lastViewportSize, orientation: lastOrientation, position: position)

        let deliver: @Sendable (String?) -> Void = { message in
            Task { @MainActor in
                onStatus(message)
            }
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAuthorized = true
            startBackend(for: position, onStatus: deliver)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self, !self.isStopped else { return }
                if granted {
                    self.isAuthorized = true
                    self.startBackend(for: position, onStatus: deliver)
                } else {
                    deliver("Camera access is off. Enable Camera in Settings to use Camera mode.")
                }
            }
        case .denied, .restricted:
            deliver("Camera access is off. Enable Camera in Settings to use Camera mode.")
        @unknown default:
            deliver("Camera unavailable on this device.")
        }
    }

    func switchPositionIfNeeded(
        to newPosition: AVCaptureDevice.Position,
        onStatus: @escaping @MainActor (String?) -> Void
    ) {
        guard isAuthorized, !isStopped, newPosition != currentPosition else { return }
        currentPosition = newPosition
        detector.updateViewport(size: lastViewportSize, orientation: lastOrientation, position: newPosition)
        detector.reset()

        let deliver: @Sendable (String?) -> Void = { message in
            Task { @MainActor in
                onStatus(message)
            }
        }
        startBackend(for: newPosition, onStatus: deliver)
    }

    func stop() {
        isStopped = true
        detector.stop()
        Task { @MainActor [weak self] in
            self?.hostView?.teardownARView()
        }
        avSessionQueue.async { [weak self] in
            guard let self else { return }
            if self.avSession.isRunning {
                self.avSession.stopRunning()
            }
        }
    }

    private func startBackend(
        for position: AVCaptureDevice.Position,
        onStatus: @escaping @Sendable (String?) -> Void
    ) {
        let shouldUseARKit = (position == .back) && ARWorldTrackingConfiguration.isSupported
        if shouldUseARKit {
            startARKitBackend(onStatus: onStatus)
        } else {
            startAVCaptureBackend(position: position, onStatus: onStatus)
        }
    }

    private func startARKitBackend(onStatus: @escaping @Sendable (String?) -> Void) {
        // Stop AVFoundation session first if it was running (e.g. switching from front -> back)
        avSessionQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            if self.avSession.isRunning {
                self.avSession.stopRunning()
            }
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped, let hostView = self.hostView else { return }
                let arView = hostView.activateARView()
                let config = ARWorldTrackingConfiguration()
                config.planeDetection = [.horizontal]
                config.isAutoFocusEnabled = true
                if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
                    config.frameSemantics = []
                }
                arView.session.delegate = self.detector
                arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
                let orientation = hostView.window?.windowScene?.interfaceOrientation ?? .portrait
                self.updateViewport(size: hostView.bounds.size, orientation: orientation)
                onStatus(nil)
            }
        }
    }

    private func startAVCaptureBackend(
        position: AVCaptureDevice.Position,
        onStatus: @escaping @Sendable (String?) -> Void
    ) {
        Task { @MainActor [weak self] in
            guard let self, !self.isStopped else { return }
            self.hostView?.teardownARView()
            self.hostView?.activatePreviewLayer(for: self.avSession)
        }

        avSessionQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }

            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                    ?? AVCaptureDevice.default(for: .video) else {
                onStatus("No camera available on this device.")
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                self.avSession.beginConfiguration()
                self.avSession.sessionPreset = .high

                for existing in self.avSession.inputs {
                    self.avSession.removeInput(existing)
                }
                for existing in self.avSession.outputs {
                    self.avSession.removeOutput(existing)
                }

                guard self.avSession.canAddInput(input) else {
                    self.avSession.commitConfiguration()
                    onStatus("Could not attach camera input.")
                    return
                }
                self.avSession.addInput(input)

                let videoOutput = AVCaptureVideoDataOutput()
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ]
                videoOutput.setSampleBufferDelegate(self.detector, queue: self.videoOutputQueue)
                if self.avSession.canAddOutput(videoOutput) {
                    self.avSession.addOutput(videoOutput)
                }

                self.avSession.commitConfiguration()

                if !self.avSession.isRunning {
                    self.avSession.startRunning()
                }
                onStatus(nil)
            } catch {
                onStatus("Could not start camera preview.")
            }
        }
    }
}
#endif
