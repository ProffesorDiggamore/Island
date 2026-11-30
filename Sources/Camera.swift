import AVFoundation
import AppKit
import SwiftUI

/// Front camera as a mirror. The session only runs while the mirror is open.
final class CameraMirror {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "island.camera")
    private var configured = false

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() {
        queue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .high
        let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
                                                      mediaType: .video, position: .unspecified).devices.first
            ?? AVCaptureDevice.default(for: .video)
        if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        session.commitConfiguration()
        configured = true
    }
}

final class CameraPreviewNSView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    var mirrored = true

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        preview.backgroundColor = NSColor(white: 0.08, alpha: 1).cgColor
        layer?.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = mirrored
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var mirrored = true
    func makeNSView(context: Context) -> CameraPreviewNSView { CameraPreviewNSView(session: session) }
    func updateNSView(_ v: CameraPreviewNSView, context: Context) { v.mirrored = mirrored; v.needsLayout = true }
}
