import CoreGraphics
import Foundation

enum GestureKind: String, CaseIterable {
    case swipe, zoom, windows, switchApp
    var title: String {
        switch self {
        case .swipe: return "Turn Wrist Left or Right: Back and Forward"
        case .zoom: return "Pinch, Up or Down: Zoom"
        case .windows: return "Pinch, Left or Right: Switch Window"
        case .switchApp: return "Two Palms: Switch App"
        }
    }
}

/// Everything the app can do besides scrolling.
enum Shortcut: String, CaseIterable {
    case back = "Back", forward = "Forward", zoomIn = "Zoom in", zoomOut = "Zoom out"
    case nextWindow = "Next window", previousWindow = "Previous window" // of the same app
    // The app switcher holds Command down from opening until an app is chosen or it is closed.
    case openSwitcher = "Switch app", nextApp = "Next app", previousApp = "Previous app", chooseApp = "App chosen", closeSwitcher = "Closed"
}

protocol ShortcutOutput: AnyObject {
    /// Returns false if the shortcut isn't safe in the front app, and nothing was sent.
    func send(_ shortcut: Shortcut) -> Bool
}

/// Recognises the gestures that aren't scrolling. Pure logic; distances are in palm lengths.
/// Zoom and window limits are guesses; swipe limits were fitted to recorded motion.
struct GestureDetector {
    struct Settings {
        // Zoom: thumb and index touching, other fingers up, moved up or down
        var pinchClose = 0.3
        var pinchOpen = 0.45
        var pinchHold = 0.25
        var zoomStep = 0.35
        var zoomEvery = 0.15       // seconds between steps, at most
        // Windows: the same pinch, moved sideways. Guesses, not measured.
        var windowStep = 0.7
        var windowEvery = 0.3
        var afterPinch = 0.4       // a pinch lost to blur mid-move mustn't turn into a back or forward swipe
        var flicker = 0.15
    }

    var settings = Settings()
    var enabled = Set(GestureKind.allCases)
    private(set) var isPinching = false

    private(set) var switcher = AppSwitcher()
    /// A swipe is about twice as fast as the hand coming back, which these limits rely on.
    /// A repeat may be slower, as the way back is ignored by then.
    private var flick: FlickDetector = {
        var f = FlickDetector(travel: 0.9, speed: 11, repeatSpeed: 9, rest: 0.5)
        f.reversal = 0.75 // the hand comes back slower than this
        return f
    }()
    private var centre: (x: Double, t: Double)?
    private var sweptAt = -Double.infinity
    private var pinch: (since: Double, lastSeen: Double)?
    /// What the current pinch is for, once it has moved.
    private(set) var pinchUse: GestureKind?
    private var zoomAnchor = 0.0
    private var windowAnchor = 0.0
    private var lastWindow = -Double.infinity
    private var pinchedAt = -Double.infinity
    private var lastZoom = -Double.infinity

    mutating func reset() {
        let (s, e) = (settings, enabled)
        self = GestureDetector()
        settings = s
        enabled = e
    }

    /// Looks at every hand, not only the one in control. Call before `step`, on every frame.
    mutating func switchApps(_ frame: TrackedFrame) -> Shortcut? {
        switcher.step(frame, enabled: enabled.contains(.switchApp))
    }

    /// `index` is the hand in control and `palm` its length when it took control.
    mutating func step(_ frame: TrackedFrame, index: Int, palm: Double, scrolling: Bool = false) -> Shortcut? {
        let t = frame.time, hand = frame.hands[index]
        if switcher.isWaiting { flick.forgetTrail(); return nil } // both hands up: don't read either as a swipe
        if let s = pinched(hand, frame.aspect, palm, t) { return s }
        if isPinching || t - pinchedAt < settings.afterPinch { flick.forgetTrail(); return nil }
        if scrolling { flick.forgetTrail(); return nil }
        return swipe(hand, frame.aspect, palm, t)
    }

    /// One pinch does one thing: whichever way it moves first decides, until it lets go.
    private mutating func pinched(_ hand: Hand, _ aspect: CGFloat, _ palm: Double, _ t: Double) -> Shortcut? {
        let zooms = enabled.contains(.zoom), switches = enabled.contains(.windows)
        guard zooms || switches else { pinch = nil; isPinching = false; pinchUse = nil; return nil }
        let reach = hand.reaches(aspect: aspect)
        let fingersUp = (reach[1] ?? 0) > 1.15 && (reach[2] ?? 0) > 1.15
        var gap = Double.infinity, height = 0.0, across = 0.0
        if let a = hand.points[.thumbTip], let b = hand.points[.indexTip], let wrist = hand.points[.wrist] {
            gap = Double(hypot((a.x - b.x) * aspect, a.y - b.y)) / palm
            height = Double(wrist.y) / palm
            across = -Double((a.x + b.x) / 2 * aspect) / palm // the camera isn't mirrored: this grows to the user's right
        }
        if fingersUp, gap < (isPinching ? settings.pinchOpen : settings.pinchClose) {
            pinch = (pinch?.since ?? t, t)
        } else if let p = pinch, t - p.lastSeen > settings.flicker {
            pinch = nil
            isPinching = false
            pinchUse = nil
        }
        if isPinching { pinchedAt = t }
        guard let p = pinch, p.lastSeen == t else { return nil }
        if !isPinching {
            if t - p.since >= settings.pinchHold { isPinching = true; pinchedAt = t; zoomAnchor = height; windowAnchor = across }
            return nil
        }
        let up = height - zoomAnchor, right = across - windowAnchor
        if pinchUse == nil {
            if zooms, abs(up) >= settings.zoomStep, !switches || abs(up) >= abs(right) { pinchUse = .zoom }
            else if switches, abs(right) >= settings.windowStep, !zooms || abs(right) >= 1.5 * abs(up) { pinchUse = .windows }
        }
        switch pinchUse {
        case .zoom:
            guard abs(up) >= settings.zoomStep, t - lastZoom >= settings.zoomEvery else { return nil }
            zoomAnchor += up > 0 ? settings.zoomStep : -settings.zoomStep
            lastZoom = t
            return up > 0 ? .zoomIn : .zoomOut
        case .windows:
            guard abs(right) >= settings.windowStep, t - lastWindow >= settings.windowEvery else { return nil }
            windowAnchor += right > 0 ? settings.windowStep : -settings.windowStep
            lastWindow = t
            return right > 0 ? .nextWindow : .previousWindow
        default: return nil
        }
    }

    /// A quick turn of the wrist: the fingertips sweep sideways while the palm stays put.
    /// Moving the whole arm doesn't count, because the fingertip is measured from the palm.
    private mutating func swipe(_ hand: Hand, _ aspect: CGFloat, _ palm: Double, _ t: Double) -> Shortcut? {
        guard enabled.contains(.swipe), let tip = hand.points[.middleTip] else { return nil }
        if let c = hand.palmCentre(aspect: aspect) { centre = (Double(c.x), t) } // blur can hide the palm mid-swipe
        guard let centre, t - centre.t < 0.3 else { return nil }
        let straight = (hand.reaches(aspect: aspect)[0] ?? 0) > 1.05
        let d = flick.step(x: (Double(tip.x * aspect) - centre.x) / palm, y: Double(tip.y) / palm, counts: straight, time: t)
        if abs(flick.velocity) > 4 { sweptAt = t }
        return d.map { $0 == .left ? .back : .forward }
    }

    /// The fingers are sweeping sideways, or just were, so their height shouldn't scroll.
    func isSweeping(at time: Double) -> Bool { time - sweptAt < 0.25 }
}
