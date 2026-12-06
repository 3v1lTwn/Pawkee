#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// 100% offline live camera backdrop for "Photo Booth" mode on iOS.
/// Gracefully handles denied permissions or unavailable cameras (e.g. Simulator) without crashing.
struct CameraBackdropView: View {
    @State private var statusMessage: String?

    var body: some View {
        ZStack {
            CameraPreviewRepresentable(statusMessage: $statusMessage)
                .ignoresSafeArea()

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

private struct CameraPreviewRepresentable: UIViewRepresentable {
    @Binding var statusMessage: String?

    func makeCoordinator() -> CameraSessionController {
        CameraSessionController()
    }

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = context.coordinator.session
        view.updateVideoRotation()
        context.coordinator.startIfAuthorized { message in
            statusMessage = message
            view.updateVideoRotation()
        }
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.previewLayer.session !== context.coordinator.session {
            uiView.previewLayer.session = context.coordinator.session
        }
        uiView.updateVideoRotation()
    }

    static func dismantleUIView(_ uiView: CameraPreviewUIView, coordinator: CameraSessionController) {
        coordinator.stop()
        uiView.previewLayer.session = nil
    }
}

private final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // Safe because `layerClass` is `AVCaptureVideoPreviewLayer.self`.
        layer as! AVCaptureVideoPreviewLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoRotation()
    }

    func updateVideoRotation() {
        guard let connection = previewLayer.connection else { return }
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

private final class CameraSessionController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.3v1ltwn.pawkee.camera", qos: .userInitiated)
    private var isConfigured = false
    private var isStopped = false

    func startIfAuthorized(onStatus: @escaping @MainActor (String?) -> Void) {
        let deliver: @Sendable (String?) -> Void = { message in
            Task { @MainActor in
                onStatus(message)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart(onStatus: deliver)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    self?.configureAndStart(onStatus: deliver)
                } else {
                    deliver("Camera access is off. Enable Camera in Settings to use Photo Booth mode.")
                }
            }
        case .denied, .restricted:
            deliver("Camera access is off. Enable Camera in Settings to use Photo Booth mode.")
        @unknown default:
            deliver("Camera unavailable on this device.")
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureAndStart(onStatus: @escaping @Sendable (String?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            if !self.isConfigured {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                        ?? AVCaptureDevice.default(for: .video) else {
                    onStatus("No camera available on this device.")
                    return
                }
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .high
                    guard self.session.canAddInput(input) else {
                        self.session.commitConfiguration()
                        onStatus("Could not attach camera input.")
                        return
                    }
                    self.session.addInput(input)
                    self.session.commitConfiguration()
                    self.isConfigured = true
                } catch {
                    onStatus("Could not start camera preview.")
                    return
                }
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            onStatus(nil)
        }
    }
}
#endif
