import AVFoundation

enum CameraProblem: Error, Equatable {
    case accessDenied, noBuiltInCamera, failed(String)

    var message: String {
        switch self {
        case .accessDenied: return "Allow the camera in System Settings,\nPrivacy & Security, Camera"
        case .noBuiltInCamera: return "The built-in camera wasn't found"
        case .failed(let why): return "Camera stopped: \(why)"
        }
    }
}

/// Skips frames beyond the wanted rate, in case the camera ignores the rate it was asked for.
struct FrameLimiter {
    let framesPerSecond: Double
    private var last = -Double.infinity

    init(framesPerSecond: Double) { self.framesPerSecond = framesPerSecond }

    mutating func accepts(_ time: TimeInterval) -> Bool {
        // The slack absorbs jitter. Going backwards means the clock restarted.
        guard time < last || time - last >= 1 / framesPerSecond - 0.01 else { return false }
        last = time
        return true
    }
}

/// Main thread only. After stop() returns, the camera is off and no pending start can turn it on.
protocol CameraSource: AnyObject {
    var onStopped: ((CameraProblem) -> Void)? { get set }
    func start(_ completion: @escaping (CameraProblem?) -> Void)
    func stop()
}

final class BuiltInCamera: NSObject, CameraSource, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let watchingRate: Int32 = 15, activeRate: Int32 = 30

    var onStopped: ((CameraProblem) -> Void)?
    /// Called on the main thread with hand points only.
    var onFrame: ((TrackedFrame) -> Void)?

    private let control = DispatchQueue(label: "camera.control")
    private let frames = DispatchQueue(label: "camera.frames", qos: .userInteractive)
    private let tracker = HandTracker()
    private var limiter = FrameLimiter(framesPerSecond: Double(watchingRate)) // frames queue only
    private var session: AVCaptureSession?   // control queue only
    private var device: AVCaptureDevice?     // control queue only
    private var attempt = 0                  // main thread only

    /// Never an iPhone: with Continuity Camera it can otherwise pass for a built-in one.
    static func isAllowed(isContinuity: Bool, transportType: Int32) -> Bool {
        let builtIn: Int32 = 0x626C_746E // 'bltn'
        return !isContinuity && transportType == builtIn
    }

    private static func device() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified)
            .devices.first { isAllowed(isContinuity: $0.isContinuityCamera, transportType: $0.transportType) }
    }

    func start(_ completion: @escaping (CameraProblem?) -> Void) {
        attempt += 1
        let mine = attempt
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard mine == self.attempt else { return }
                guard granted else { return completion(.accessDenied) }
                self.control.async {
                    let problem = self.open()
                    DispatchQueue.main.async { if mine == self.attempt { completion(problem) } }
                }
            }
        }
    }

    func stop() {
        attempt += 1
        control.sync {
            session?.stopRunning()
            session = nil
            device = nil
        }
    }

    /// Faster while a hand is in control, to keep scrolling responsive.
    func setActive(_ active: Bool) {
        control.async {
            if let device = self.device { self.setRate(active ? Self.activeRate : Self.watchingRate, of: device) }
        }
    }

    private func open() -> CameraProblem? {
        guard let device = Self.device() else { return .noBuiltInCamera }
        // Centre Stage would reframe around your face; keep the view fixed.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false

        let session = AVCaptureSession()
        do {
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: frames)
            session.beginConfiguration()
            guard session.canAddInput(input), session.canAddOutput(output) else { return .failed("it is unavailable") }
            session.addInput(input)
            session.addOutput(output)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            session.commitConfiguration()
        } catch {
            return .failed(error.localizedDescription)
        }
        NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.onStopped?(.failed(error?.localizedDescription ?? "unknown error"))
        }
        session.startRunning()
        guard session.isRunning else { return .failed("it did not start") }
        setRate(Self.watchingRate, of: device)
        self.device = device
        self.session = session
        return nil
    }

    /// Asks the camera itself for this many frames. Done once running, because starting with a preset can reset it.
    private func setRate(_ framesPerSecond: Int32, of device: AVCaptureDevice) {
        let rate = Double(framesPerSecond)
        frames.async { self.limiter = FrameLimiter(framesPerSecond: rate) }
        guard device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= rate && rate <= $0.maxFrameRate }),
              (try? device.lockForConfiguration()) != nil else { return }
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: framesPerSecond)
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: framesPerSecond)
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        autoreleasepool {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard limiter.accepts(time), let image = CMSampleBufferGetImageBuffer(sample),
                  let frame = try? tracker.track(image, time: time)
            else { return }
            DispatchQueue.main.async { self.onFrame?(frame) }
        }
    }
}
