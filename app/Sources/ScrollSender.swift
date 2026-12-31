import AppKit

protocol ScrollOutput: AnyObject {
    /// Points the next scroll at the front window.
    func aim()
    func scroll(_ pixels: Int)
}

/// Sends scrolling to other apps, and nothing else. Keys are sent only by ShortcutSender.
final class ScrollSender: ScrollOutput {
    /// Our own panel, which must not swallow scrolls when the pointer rests on it.
    var ownPanel: () -> NSRect? = { nil }
    private var target: CGPoint?

    static var isAllowed: Bool { CGPreflightPostEventAccess() }
    static func askPermission() { if !isAllowed { _ = CGRequestPostEventAccess() } }

    /// Position and size only; titles and contents are not read.
    static func frontWindow() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as NSArray? as? [[String: Any]]
        else { return nil }
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
               r.width > 200, r.height > 200 { return r }
        }
        return nil
    }

    func aim() {
        guard let window = Self.frontWindow() else { target = nil; return }
        let pointer = CGEvent(source: nil)?.location ?? .zero
        var onPanel = false
        if let p = ownPanel(), let main = NSScreen.screens.first { // AppKit counts from the bottom, events from the top
            onPanel = CGRect(x: p.minX, y: main.frame.maxY - p.maxY, width: p.width, height: p.height).contains(pointer)
        }
        // Leave the pointer alone if it is already over the right window.
        target = window.contains(pointer) && !onPanel ? nil : CGPoint(x: window.midX, y: window.midY)
    }

    func scroll(_ pixels: Int) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-pixels), wheel2: 0, wheel3: 0)
        if let target { event?.location = target; self.target = nil } // this moves the pointer there
        event?.post(tap: .cghidEventTap)
    }
}

/// Connects the hand in control to scrolling and shortcuts. Main thread only.
final class HandDriver {
    private(set) var engine = ScrollEngine()
    private(set) var isPointing = false
    private let output: ScrollOutput
    private let shortcuts: ShortcutOutput
    var gestures = GestureDetector()
    /// The latest shortcut, for the panel. `sent` is false if the front app doesn't take it.
    private(set) var latest: (shortcut: Shortcut, sent: Bool, time: TimeInterval)?
    private var palm = 0.1
    private var timer: Timer?
    private var lastPointed = 0.0
    private var lastTick = 0.0
    private var lastFrame = 0.0

    init(sensitivity: Double, output: ScrollOutput, shortcuts: ShortcutOutput) {
        self.output = output
        self.shortcuts = shortcuts
        engine.sensitivity = sensitivity
    }

    var sensitivity: Double {
        get { engine.sensitivity }
        set { engine.sensitivity = newValue }
    }

    func process(_ frame: TrackedFrame, event: WakeMachine.Event?, machine: inout WakeMachine) {
        guard machine.mode == .active else { return stop() }
        lastFrame = ProcessInfo.processInfo.systemUptime
        if event != .woke, gestures.switcher.isOpen || !machine.isFrozen {
            let wasOpen = gestures.switcher.isOpen
            let shortcut = gestures.switchApps(frame)
            if let shortcut { latest = (shortcut, shortcuts.send(shortcut), frame.time) }
            if wasOpen || gestures.switcher.isOpen {
                engine.halt()
                isPointing = false
                machine.lend(to: gestures.switcher.leader, in: frame)
                return
            }
        }
        guard let i = machine.controllingHand else {
            _ = engine.track(tip: nil, knuckle: nil, time: frame.time)
            return
        }
        let hand = frame.hands[i]
        if event == .woke, let palm = hand.palmSize(aspect: frame.aspect) {
            self.palm = Double(palm)
            engine.begin(palm: Double(palm))
            gestures.reset()
            start()
        }
        if machine.isFrozen { engine.halt(); isPointing = false; return }
        if event != .woke, let shortcut = gestures.step(frame, index: i, palm: palm, scrolling: engine.isScrolling) {
            engine.halt()
            latest = (shortcut, shortcuts.send(shortcut), frame.time)
            machine.noteActivity(frame.time)
        }
        if gestures.isPinching {
            isPointing = false
            engine.halt()
            machine.noteActivity(frame.time)
            return
        }
        // A sideways hand looks like a pointing one.
        let sweeping = gestures.isSweeping(at: frame.time) && !engine.isScrolling
        if sweeping { machine.noteActivity(frame.time) } // the palm hardly moves, but the hand is in use
        let points = !sweeping && hand.isPointing(aspect: frame.aspect, already: isPointing)
        if points { lastPointed = frame.time }
        isPointing = points || (isPointing && frame.time - lastPointed < 0.25) // a misread frame or two doesn't let go
        if engine.track(tip: points ? hand.points[.indexTip].map { Double($0.y) } : nil,
                        knuckle: points ? hand.points[.indexMCP].map { Double($0.y) } : nil, time: frame.time) { output.aim() }
        if engine.isScrolling { machine.noteActivity(frame.time) }
    }

    func stop() {
        closeSwitcher()
        engine.halt()
        isPointing = false
        latest = nil
        gestures.reset()
        timer?.invalidate()
        timer = nil
    }

    /// Lets go of Command without switching. Every way of stopping comes through here.
    private func closeSwitcher() {
        guard gestures.switcher.isOpen else { return }
        _ = shortcuts.send(.closeSwitcher)
        gestures.reset()
    }

    private func start() {
        timer?.invalidate()
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let pixels = self.engine.tick(min(0.1, now - self.lastTick))
            self.lastTick = now
            if now - self.lastFrame > 1.5 { self.closeSwitcher() } // the camera went quiet
            if pixels != 0 { self.output.scroll(pixels) }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
