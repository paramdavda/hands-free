import AppKit

/// Decides when the camera is on. Off at launch; off again on the timer, sleep, or lock. Main thread only.
final class PowerController {
    enum State: Equatable { case off, starting, on }

    private(set) var state = State.off { didSet { if state != oldValue { onChange?() } } }
    private(set) var problem: CameraProblem?
    private(set) var deadline: Date?
    var onChange: (() -> Void)?

    var autoOffMinutes: Int {
        didSet { if state != .off { deadline = now().addingTimeInterval(Double(autoOffMinutes) * 60) } }
    }

    private let camera: CameraSource
    private let now: () -> Date
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(camera: CameraSource, autoOffMinutes: Int, now: @escaping () -> Date = Date.init,
         workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         system: NotificationCenter = DistributedNotificationCenter.default()) {
        self.camera = camera
        self.autoOffMinutes = autoOffMinutes
        self.now = now
        camera.onStopped = { [weak self] in self?.turnOff(because: $0) }
        let offEvents: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (system, Notification.Name("com.apple.screenIsLocked")),
        ]
        for (center, name) in offEvents {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.turnOff()
            }))
        }
    }

    deinit {
        timer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }

    func turnOn() {
        guard state == .off else { return }
        problem = nil
        deadline = now().addingTimeInterval(Double(autoOffMinutes) * 60)
        state = .starting
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common) // keeps counting while a menu is open
        timer = t
        camera.start { [weak self] problem in
            guard let self, self.state == .starting else { return }
            if let problem { self.turnOff(because: problem) } else { self.state = .on }
        }
    }

    func turnOff(because problem: CameraProblem? = nil) {
        guard state != .off else { return }
        camera.stop()
        timer?.invalidate()
        timer = nil
        deadline = nil
        self.problem = problem
        state = .off
    }

    func tick() {
        if let deadline, now() >= deadline { turnOff() }
    }

    var minutesLeft: Int? { deadline.map { max(1, Int(($0.timeIntervalSince(now()) / 60).rounded(.up))) } }
}
