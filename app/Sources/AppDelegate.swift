import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Key { static let autoOff = "autoOffMinutes", speed = "scrollSpeed", off = "gesturesOff" }
    private static let countdown = 5.0, measureFor = 10.0

    private let camera = BuiltInCamera()
    private lazy var power = PowerController(
        camera: camera, autoOffMinutes: UserDefaults.standard.object(forKey: Key.autoOff) as? Int ?? 60)
    private let panel = IndicatorPanel()
    private var item: NSStatusItem!
    private var recent: [TrackedFrame] = []

    private enum Measuring { case no, waiting(TimeInterval), running(TimeInterval, [TrackedFrame]), done(String) }
    private var measuring = Measuring.no
    private var machine = WakeMachine()
    private var cooking: CookingTest?
    private var fingers: FingerTest?
    private let sender = ScrollSender()
    private lazy var driver = HandDriver(
        sensitivity: UserDefaults.standard.object(forKey: Key.speed) as? Double ?? 1, output: sender, shortcuts: ShortcutSender())
    private static let speeds: [(String, Double)] = [("Slow", 0.6), ("Medium", 1), ("Fast", 1.6)]
    private var motion: MotionRecorder?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        sender.ownPanel = { [weak self] in self.flatMap { $0.panel.isVisible ? $0.panel.frame : nil } }
        let off = UserDefaults.standard.stringArray(forKey: Key.off) ?? []
        driver.gestures.enabled = Set(GestureKind.allCases.filter { !off.contains($0.rawValue) })
        camera.onFrame = { [weak self] in self?.received($0) }
        power.onChange = { [weak self] in self?.powerChanged() }
        powerChanged()
        // Being told to quit from outside must also let go of Command.
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        driver.stop() // lets go of Command if the app switcher is open
        power.turnOff()
    }

    private func powerChanged() {
        recent = []
        measuring = .no
        machine = WakeMachine()
        driver.stop()
        cooking = nil
        fingers = nil
        motion = nil
        panel.view.hands = []
        panel.view.active = false
        panel.view.wakeProgress = 0
        let on = power.state == .on
        item.button?.image = NSImage(systemSymbolName: on ? "hand.raised.fill" : "hand.raised",
                                     accessibilityDescription: on ? "Hands-free, camera on" : "Hands-free, camera off")
        switch power.state {
        case .starting:
            panel.view.title = "Starting camera…"
            panel.view.detail = ""
            panel.show()
        case .on:
            panel.view.title = "Watching for an open palm"
            panel.show()
        case .off:
            if let problem = power.problem {
                panel.view.title = "Camera off"
                panel.view.detail = problem.message
                panel.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    if self?.power.state == .off { self?.panel.orderOut(nil) }
                }
            } else {
                panel.orderOut(nil)
            }
        }
    }

    private func received(_ frame: TrackedFrame) {
        guard power.state == .on else { return }
        recent.append(frame)
        recent.removeAll { frame.time - $0.time > 3 }
        let event = machine.step(frame)
        cooking?.step(time: frame.time, event: event)
        if event != nil { updateRate() }
        if fingers == nil && motion == nil { driver.process(frame, event: event, machine: &machine) } else { driver.stop() }
        panel.view.active = machine.mode == .active
        panel.view.controllingHand = machine.controllingHand
        panel.view.wakeProgress = machine.wakeProgress
        panel.view.hands = frame.hands
        panel.view.title = machine.isFrozen ? "Fist: stopping…"
            : machine.mode == .active && !ScrollSender.isAllowed ? "Can't scroll: allow it in Accessibility"
            : machine.mode == .active ? activeTitle(at: frame.time)
            : machine.wakeProgress > 0 ? "Hold still…"
            : frame.hands.isEmpty ? "Watching for an open palm" : "Watching: hold up an open palm"

        if motion != nil {
            let was = motion!.isDone
            motion!.step(frame)
            if motion!.isDone, !was { updateRate() }
            panel.view.title = motion!.title
            panel.view.detail = motion!.detail
            return
        }
        if fingers != nil {
            fingers!.step(frame)
            panel.view.title = fingers!.title
            panel.view.detail = fingers!.detail
            return
        }
        switch measuring {
        case .no:
            panel.view.detail = cooking?.text(at: frame.time) ?? TrackingSummary(recent)?.text ?? ""
        case .waiting(let start):
            let left = start - frame.time
            if left > 0 {
                panel.view.title = "Measuring in \(Int(left.rounded(.up)))…"
                panel.view.detail = "Hold up an open hand"
            } else {
                measuring = .running(frame.time + Self.measureFor, [frame])
            }
        case .running(let end, var frames):
            frames.append(frame)
            if frame.time >= end {
                let text = TrackingSummary(frames)?.text ?? "No frames arrived"
                measuring = .done(text)
            } else {
                measuring = .running(end, frames)
                panel.view.title = "Measuring, \(Int((end - frame.time).rounded(.up))) s left"
                panel.view.detail = "Keep your hand up"
            }
        case .done(let text):
            panel.view.title = "10-second result"
            panel.view.detail = text
        }
    }

    private func activeTitle(at time: TimeInterval) -> String {
        if driver.gestures.switcher.isOpen { return "Flick to move, fist to choose" }
        if let l = driver.latest, time - l.time < 1 {
            return l.sent ? l.shortcut.rawValue : "\(l.shortcut.rawValue) isn't used in this app"
        }
        if driver.gestures.isPinching {
            switch driver.gestures.pinchUse {
            case .zoom: return "Zoom: move up or down"
            case .windows: return "Windows: move left or right"
            default: return "Pinch: up/down zooms, sideways switches window"
            }
        }
        return driver.isPointing ? "Scrolling with your finger" : "Active: point to scroll, fist to stop"
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, to m: NSMenu, tag: Int = 0, on: Bool = false) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.tag = tag
            i.state = on ? .on : .off
            m.addItem(i)
        }
        if power.state == .off {
            add("Turn Camera On", #selector(turnOn), to: menu)
        } else {
            add("Turn Camera Off", #selector(turnOff), to: menu)
            if let left = power.minutesLeft { add("Turns off in \(left) min", nil, to: menu) }
        }
        menu.addItem(.separator())
        let times = NSMenu()
        for m in [15, 30, 60, 120] {
            add("\(m) minutes", #selector(setAutoOff(_:)), to: times, tag: m, on: m == power.autoOffMinutes)
        }
        let parent = NSMenuItem(title: "Turn Off Automatically After", action: nil, keyEquivalent: "")
        parent.submenu = times
        menu.addItem(parent)
        menu.addItem(.separator())
        let speeds = NSMenu()
        for (i, s) in Self.speeds.enumerated() {
            add(s.0, #selector(setSpeed(_:)), to: speeds, tag: i, on: s.1 == driver.sensitivity)
        }
        let speed = NSMenuItem(title: "Scroll Speed", action: nil, keyEquivalent: "")
        speed.submenu = speeds
        menu.addItem(speed)
        let kinds = NSMenu()
        for (i, k) in GestureKind.allCases.enumerated() {
            add(k.title, #selector(toggleGesture(_:)), to: kinds, tag: i, on: driver.gestures.enabled.contains(k))
        }
        let gestures = NSMenuItem(title: "Gestures", action: nil, keyEquivalent: "")
        gestures.submenu = kinds
        menu.addItem(gestures)
        if power.state == .on { // these all need the camera
            let tools = NSMenu()
            add("Record Pinches (25 s)", #selector(startPinches), to: tools)
            add("Record Sideways Swipes (31 s)", #selector(startSwipes), to: tools)
            add("Record Scrolling Motion (30 s)", #selector(startMotion), to: tools)
            if let motion {
                if motion.isDone { add("Copy Motion Result", #selector(copyMotion), to: tools) }
                add("Clear Motion Result", #selector(clearMotion), to: tools)
            }
            tools.addItem(.separator())
            add("Compare Relaxed Hand and Fist", #selector(startFingers), to: tools)
            if let fingers {
                if fingers.phase == .done { add("Copy Finger Result", #selector(copyFingers), to: tools) }
                add("Clear Finger Result", #selector(clearFingers), to: tools)
            }
            tools.addItem(.separator())
            add("Measure Tracking (starts in 5 s)", #selector(measure), to: tools)
            if case .done = measuring { add("Clear Result", #selector(clearResult), to: tools) }
            if cooking == nil {
                add("Start 10-Minute Cooking Test", #selector(startCooking), to: tools)
            } else {
                add("Clear Cooking Test", #selector(clearCooking), to: tools)
            }
            let tuning = NSMenuItem(title: "Tuning", action: nil, keyEquivalent: "")
            tuning.submenu = tools
            menu.addItem(tuning)
        }
        if !ScrollSender.isAllowed { add("Allow Scrolling…", #selector(allowScrolling), to: menu) }
        menu.addItem(.separator())
        add("Quit Hands-free", #selector(quit), to: menu)
    }

    @objc private func turnOn() {
        ScrollSender.askPermission()
        power.turnOn()
    }
    @objc private func allowScrolling() { ScrollSender.askPermission() }
    @objc private func toggleGesture(_ sender: NSMenuItem) {
        driver.gestures.enabled.formSymmetricDifference([GestureKind.allCases[sender.tag]])
        UserDefaults.standard.set(GestureKind.allCases.filter { !driver.gestures.enabled.contains($0) }.map(\.rawValue), forKey: Key.off)
    }
    @objc private func setSpeed(_ sender: NSMenuItem) {
        driver.sensitivity = Self.speeds[sender.tag].1
        UserDefaults.standard.set(driver.sensitivity, forKey: Key.speed)
    }
    @objc private func turnOff() { power.turnOff() }
    @objc private func clearResult() { measuring = .no }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func measure() {
        guard let last = recent.last else { return }
        fingers = nil
        motion = nil
        measuring = .waiting(last.time + Self.countdown)
    }
    @objc private func startCooking() {
        guard let last = recent.last else { return }
        measuring = .no
        fingers = nil
        motion = nil
        cooking = CookingTest(start: last.time)
    }
    /// Faster while a hand is in control or its motion is being recorded.
    private func updateRate() {
        camera.setActive(machine.mode == .active || (motion != nil && !motion!.isDone))
    }
    @objc private func startMotion() { record { MotionTest(start: $0) } }
    @objc private func startPinches() { record { PinchTest(start: $0) } }
    @objc private func startSwipes() { record { SwipeTest(start: $0) } }
    private func record(_ make: (TimeInterval) -> MotionRecorder) {
        guard let last = recent.last else { return }
        measuring = .no
        fingers = nil
        motion = make(last.time)
        updateRate()
    }
    @objc private func clearMotion() { motion = nil; updateRate() }
    @objc private func copyMotion() {
        guard let motion else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(motion.report, forType: .string)
    }
    @objc private func startFingers() {
        guard let last = recent.last else { return }
        measuring = .no
        motion = nil
        fingers = FingerTest(start: last.time)
    }
    @objc private func clearFingers() { fingers = nil }
    @objc private func copyFingers() {
        guard let fingers else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fingers.report, forType: .string)
    }
    @objc private func clearCooking() { cooking = nil }
    @objc private func setAutoOff(_ sender: NSMenuItem) {
        power.autoOffMinutes = sender.tag
        UserDefaults.standard.set(sender.tag, forKey: Key.autoOff)
    }
}
