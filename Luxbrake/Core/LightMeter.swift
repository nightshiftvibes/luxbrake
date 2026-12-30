import AVFoundation
import Observation
import SwiftUI

/// Reflected-light meter based on the iPhone camera's auto exposure.
/// Reads ISO, shutter and aperture chosen by AE and converts them to EV100.
@MainActor
@Observable
final class LightMeter {
    enum State: Equatable {
        case idle, running, denied
        case unavailable(String)
    }

    private(set) var state: State = .idle
    /// Calmed-down EV100 (without calibration offset), see `LightSmoothing`. Nil until the
    /// first reading after each start.
    private(set) var stableEV: Double?
    /// The last value before the camera stopped, for the comparison with the drone. Not live.
    private(set) var lastEV: Double?
    @ObservationIgnored private var smoothing = LightSmoothing()
    private(set) var iso: Double = 0
    private(set) var shutter: Double = 0
    private(set) var aperture: Double = 0

    let session = AVCaptureSession()
    private var device: AVCaptureDevice?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "lightmeter.session")

    func start() async {
        guard state != .running else { return }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        default:
            state = .denied; return
        }

        if device == nil {
            guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: cam)
            else {
                state = .unavailable(String(localized: "No camera available – in the Simulator, use “Drone” or “Scene”."))
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .high
            if session.canAddInput(input) { session.addInput(input) }
            session.commitConfiguration()
            device = cam
            setMeteringPoint(CGPoint(x: 0.5, y: 0.5))
        }

        let session = self.session
        queue.async { session.startRunning() }
        state = .running
        // Keep the screen on while metering.
        UIApplication.shared.isIdleTimerDisabled = true

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        UIApplication.shared.isIdleTimerDisabled = false
        let session = self.session
        queue.async { session.stopRunning() }
        if state == .running {
            state = .idle
            lastEV = stableEV ?? lastEV
        }
        restartSmoothing()
    }

    /// Spot metering at a normalized device point (0…1).
    func setMeteringPoint(_ point: CGPoint) {
        guard let device, device.isExposurePointOfInterestSupported else { return }
        do {
            try device.lockForConfiguration()
            device.exposurePointOfInterest = point
            device.exposureMode = .continuousAutoExposure
            device.unlockForConfiguration()
            restartSmoothing()
        } catch {}
    }

    private func restartSmoothing() {
        smoothing = LightSmoothing()
        stableEV = nil
    }

    private func sample() {
        // A tick may still be waiting when the meter stops.
        guard timer != nil, let device else { return }
        let t = CMTimeGetSeconds(device.exposureDuration)
        let iso = Double(device.iso)
        let n = Double(device.lensAperture)
        guard t > 0, iso > 0, n > 0 else { return }

        // exposureTargetOffset: how far the metered scene deviates from AE's target (EV).
        let measured = Exposure.ev100(aperture: n, shutter: t, iso: iso) + Double(device.exposureTargetOffset)
        self.iso = iso
        shutter = t
        aperture = n
        smoothing.add(measured)
        if stableEV != smoothing.stable { stableEV = smoothing.stable }
    }
}

/// Live camera preview; tap to set spot metering point.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onTap: (_ devicePoint: CGPoint, _ viewPoint: CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onTap = onTap
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.onTap = onTap
    }

    final class PreviewView: UIView {
        var onTap: ((CGPoint, CGPoint) -> Void)?
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        }

        required init?(coder: NSCoder) { fatalError() }

        @objc private func tapped(_ gr: UITapGestureRecognizer) {
            let p = gr.location(in: self)
            onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: p), p)
        }
    }
}
