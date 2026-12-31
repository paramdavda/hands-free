// Runs without the camera: drawn images, a fake camera, private notification centres.
import AppKit
import Vision

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

final class FakeCamera: CameraSource {
    var onStopped: ((CameraProblem) -> Void)?
    var pending: ((CameraProblem?) -> Void)?
    var stops = 0
    func start(_ completion: @escaping (CameraProblem?) -> Void) { pending = completion }
    func stop() { stops += 1 }
}

// Power
var clock = Date(timeIntervalSince1970: 0)
let workspace = NotificationCenter(), system = NotificationCenter()
func makePower(_ cam: FakeCamera) -> PowerController {
    PowerController(camera: cam, autoOffMinutes: 60, now: { clock }, workspace: workspace, system: system)
}
do {
    let cam = FakeCamera(), p = makePower(cam)
    check(p.state == .off && cam.pending == nil, "camera is off at launch")
    p.turnOn(); cam.pending?(nil)
    check(p.state == .on && p.minutesLeft == 60, "turning on starts a 60-minute limit")
    clock += 59 * 60; p.tick()
    check(p.state == .on, "still on at 59 minutes")
    clock += 60; p.tick()
    check(p.state == .off && cam.stops == 1, "off at 60 minutes")
}
for (center, name) in [(workspace, NSWorkspace.willSleepNotification), (workspace, NSWorkspace.screensDidSleepNotification),
                       (workspace, NSWorkspace.sessionDidResignActiveNotification), (system, Notification.Name("com.apple.screenIsLocked"))] {
    let cam = FakeCamera(), p = makePower(cam)
    p.turnOn(); cam.pending?(nil)
    center.post(name: name, object: nil)
    check(p.state == .off && cam.stops == 1, "off on \(name.rawValue)")
}
do {
    let cam = FakeCamera(), p = makePower(cam)
    p.turnOn()
    system.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    cam.pending?(nil)
    check(p.state == .off && cam.stops == 1, "locking while starting keeps it off")
    p.turnOn(); cam.pending?(.accessDenied)
    check(p.state == .off && p.problem == .accessDenied, "refused access is reported")
    p.turnOn(); cam.pending?(nil); cam.onStopped?(.failed("x"))
    check(p.state == .off && p.problem == .failed("x"), "a camera failure turns it off")
}

// Camera choice
check(BuiltInCamera.isAllowed(isContinuity: false, transportType: 0x626C_746E), "built-in camera is allowed")
check(!BuiltInCamera.isAllowed(isContinuity: true, transportType: 0x626C_746E), "iPhone posing as built-in is refused")
check(!BuiltInCamera.isAllowed(isContinuity: false, transportType: 0x7573_6220), "USB camera is refused")

// Frame rate
for source in [15.0, 30.0] {
    var limiter = FrameLimiter(framesPerSecond: 15)
    let kept = (0..<Int(source * 10)).filter { limiter.accepts(Double($0) / source + ($0 % 2 == 0 ? 0.002 : -0.002)) }.count
    check(kept == 150, "a \(Int(source)) fps camera gives 15 fps (\(kept) frames in 10 s)")
}

// Summary
let full = Hand(points: Dictionary(uniqueKeysWithValues: Hand.fingers.flatMap { $0.dropFirst() }.map { ($0, CGPoint(x: 0.5, y: 0.5)) } + [(.wrist, CGPoint(x: 0.5, y: 0.3))]))
let frames = (0...10).map { TrackedFrame(time: Double($0) / 10, hands: (4...6).contains($0) ? [] : [full], aspect: 16 / 9, processingMs: 5) }
let s = TrackingSummary(frames)!
check(s.percentTracked == 73 && abs(s.framesPerSecond - 10) < 0.01 && abs(s.longestGap - 0.4) < 0.01 && abs(s.medianPalm - 0.2) < 0.01, "summary numbers")
check(IndicatorView.place(CGPoint(x: 0, y: 0), in: NSRect(x: 0, y: 0, width: 100, height: 50)) == CGPoint(x: 100, y: 0), "indicator is mirrored")

// Poses
let a169: CGFloat = 16 / 9
let closed: [CGFloat] = [1, 1, 1, 1]
check(madeUp().pose(aspect: a169) == .openPalm, "open palm")
check(madeUp(tilt: 0.45).pose(aspect: a169) == .openPalm, "open palm tilted 25 degrees")
check(madeUp(tilt: 1.57).pose(aspect: a169) == .other, "sideways hand is not a wake pose")
check(madeUp(tilt: 3.14).pose(aspect: a169) == .other, "hand pointing down is not a wake pose")
check(madeUp(width: 0.3).pose(aspect: a169) == .other, "edge-on hand is not a wake pose")
check(madeUp(palm: 0.05).pose(aspect: a169) == .other, "far-away hand is not a wake pose")
check(madeUp(thumbOut: false).pose(aspect: a169) == .other, "thumb tucked in is not a wake pose")
check(madeUp(curl: [0, 0, 1, 1]).pose(aspect: a169) == .other, "two fingers is neither pose")
check(madeUp(curl: [0.5, 0.5, 0.5, 0.5]).pose(aspect: a169) != .openPalm, "gripping hand is not a wake pose")
check(madeUp(curl: closed, thumbOut: false).pose(aspect: a169) == .fist, "fist")
check(madeUp(curl: closed, thumbOut: false, hideTips: 1).pose(aspect: a169) == .fist, "fist with a hidden fingertip")
do {
    let n = 2000
    let open = (0..<n).filter { _ in madeUp(noise: 0.05).pose(aspect: a169) == .openPalm }.count
    let fist = (0..<n).filter { _ in madeUp(curl: closed, thumbOut: false, noise: 0.05).pose(aspect: a169) == .fist }.count
    check(open > n * 95 / 100 && fist > n * 95 / 100, "poses survive shaky points (\(open * 100 / n)% and \(fist * 100 / n)%)")
}

// Wake and stop, at 15 fps
struct Script {
    var machine = WakeMachine(), t = 0.0, events: [WakeMachine.Event] = []
    mutating func play(_ seconds: Double, _ hands: (Double) -> [Hand]) {
        for i in 0..<Int((seconds * 15).rounded()) {
            if let e = machine.step(TrackedFrame(time: t, hands: hands(Double(i) / 15), aspect: a169, processingMs: 0)) { events.append(e) }
            t += 1 / 15.0
        }
    }
}
let palmUp = madeUp(), fistUp = madeUp(curl: closed, thumbOut: false)
do {
    var s = Script(); s.play(0.4) { _ in [palmUp] }
    check(s.events.isEmpty && s.machine.wakeProgress > 0.5, "0.4 s of open palm is not enough")
    s.play(0.3) { _ in [palmUp] }
    check(s.events == [.woke] && s.machine.mode == .active, "wakes after 0.5 s")
    s.play(0.2) { _ in [fistUp] }
    check(s.machine.mode == .active && s.machine.isFrozen, "a fist freezes at once")
    s.play(0.3) { _ in [fistUp] }
    check(s.events == [.woke, .stoppedByFist], "and stops it after 0.4 s")
    s.play(0.6) { _ in [palmUp] }
    check(s.machine.mode == .watching, "reopening the hand doesn't wake it straight away")
    s.play(1.0) { _ in [palmUp] }
    check(s.machine.mode == .active, "but holding it open does")
}
do {
    var s = Script(); s.play(3) { [madeUp(x: 0.2 + 0.2 * $0)] }
    check(s.events.isEmpty, "a waving or passing palm doesn't wake it")
    var f = Script(); f.play(0.7) { Int(($0 * 15).rounded()) == 4 ? [] : [palmUp] }
    check(f.events == [.woke], "one dropped frame doesn't spoil a wake")
}
do {
    var s = Script(); s.play(0.7) { _ in [palmUp] }; s.play(2.8) { _ in [] }
    check(s.machine.mode == .active, "still active 2.8 s after the hand leaves")
    s.play(0.4) { _ in [] }
    check(s.events == [.woke, .stoppedByAbsence], "stops after 3 s without a hand")
}
do {
    var s = Script(); s.play(0.7) { _ in [palmUp] }
    let other = madeUp(curl: closed, x: 0.1, y: 0.1, thumbOut: false)
    s.play(1) { _ in [other, palmUp] }
    check(s.machine.mode == .active && s.machine.controllingHand == 1, "a second hand's fist is ignored")
    s.play(1) { [madeUp(y: 0.4 + 0.3 * $0)] }
    check(s.machine.controllingHand == 0, "the controlling hand can move and stay in control")
}
let relaxed = madeUp(curl: [0.4, 0.5, 0.5, 0.4], thumbOut: false)
do {
    check(Hand.isFist(straightest: 0.75, tipToKnuckle: 0.35), "curled fingers are a fist")
    check(!Hand.isFist(straightest: 0.95, tipToKnuckle: 0.5), "loosely bent fingers are not")
    var s = Script(); s.play(0.7) { _ in [palmUp] }
    s.play(8) { [madeUp(curl: [0.4, 0.5, 0.5, 0.4], y: 0.4 + 0.1 * sin($0 * 3), thumbOut: false)] }
    check(s.events == [.woke], "a relaxed hand can keep moving without stopping it")
    s.play(3.3) { _ in [relaxed] }
    check(s.events == [.woke, .stoppedByIdle], "a relaxed hand held still lets go after 3 s")
    s.play(3) { _ in [relaxed] }
    check(s.machine.mode == .watching, "and a relaxed hand doesn't wake it")
    var b = Script(); b.play(0.7) { _ in [palmUp] }; b.play(0.2) { _ in [fistUp] }; b.play(0.5) { _ in [relaxed] }
    check(b.machine.mode == .active && !b.machine.isFrozen, "a brief fist only pauses")
    var o = Script(); o.play(10) { _ in [palmUp] }
    check(o.events == [.woke], "an open palm held still stays in control")
}
do {
    var c = CookingTest(start: 100)
    c.step(time: 200, event: .woke); c.step(time: 300, event: .stoppedByFist)
    check(c.text(at: 300) == "Cooking test, 6:40 left\n1 accidental wake", "cooking test counts down")
    c.step(time: 700, event: nil); c.step(time: 800, event: .woke)
    check(c.finished && c.wakes == 1, "cooking test ends at 10 minutes")
}

// Scrolling. 1 is a palm length.
/// Pixels per camera frame, at 30 frames per second.
func play(_ frames: [(tip: Double?, knuckle: Double?)], noise: Double = 0, speed: Double = 1) -> [Int] {
    var e = ScrollEngine(); e.sensitivity = speed; e.begin(palm: 1)
    return frames.enumerated().map { i, f in
        _ = e.track(tip: f.tip.map { $0 + Double.random(in: -1...1) * noise }, knuckle: f.knuckle, time: Double(i) / 30)
        return e.tick(1 / 60) + e.tick(1 / 60)
    }
}
func sum(_ v: [Int]) -> Int { v.reduce(0, +) }
/// Moves from a to b between t0 and t1, smoothly.
func move(_ t: Double, _ t0: Double, _ t1: Double, _ a: Double, _ b: Double) -> Double {
    let x = min(1, max(0, (t - t0) / (t1 - t0))); return a + (b - a) * x * x * (3 - 2 * x)
}
func made(_ seconds: Double, _ f: (Double) -> (tip: Double, knuckle: Double)) -> [(tip: Double?, knuckle: Double?)] {
    (0..<Int(seconds * 30)).map { let v = f(Double($0) / 30); return (v.tip, v.knuckle) }
}
/// Strokes with a wind-up the other way first and a slower return, as real ones have.
func strokes(_ direction: Double) -> [(tip: Double?, knuckle: Double?)] {
    made(6) { t in
        let d = (0..<5).reduce(0.0) { sum, n in
            let s = 0.6 + Double(n)
            return sum - move(t, s, s + 0.2, 0, 0.25) + move(t, s + 0.2, s + 0.35, 0, 1.25) - move(t, s + 0.45, s + 0.85, 0, 1)
        }
        return (1.2 + direction * d, 0.85)
    }
}
let downPage = strokes(1), upPage = strokes(-1)
check(play(downPage).allSatisfy { $0 >= 0 } && sum(play(downPage)) > 800, "strokes down the page never scroll the wrong way (\(sum(play(downPage))) px)")
check(play(upPage).allSatisfy { $0 <= 0 } && sum(play(upPage)) < -800, "strokes up the page never scroll the wrong way (\(sum(play(upPage))) px)")
/// Finishing: a last stroke, a pause to read, then the hand goes away.
func checkFinishing(_ name: String, _ part: [(tip: Double?, knuckle: Double?)]) {
    let end = part.last { $0.0 != nil }!, tip = end.0!, k = end.1!
    let lower = part + made(4) { t in let d = move(t, 2.5, 2.9, 0, 4); return (tip - d, k - d) }
    let quick = part + made(2) { t in let d = move(t, 0.1, 0.5, 0, 4); return (tip - d, k - d) }
    let curl = part + made(4) { t in (tip + move(t, 1.6, 2.2, 0, 0.9 - tip), k) }
    let settled = part + made(4) { _ in (tip, k) }
    let expected = sum(play(settled))
    check(abs(sum(play(lower)) - expected) < 3, "scrolling \(name), reading, then lowering the hand: no extra scroll")
    check(abs(sum(play(quick)) - expected) < 3, "scrolling \(name), then lowering the hand at once: no extra scroll")
    check(abs(sum(play(curl)) - expected) < 3, "scrolling \(name), then relaxing the finger: no extra scroll")
}
checkFinishing("down", downPage); checkFinishing("up", upPage)
let single = made(4) { (move($0, 1, 1.25, 0.8, 1.9), 0.85) }, one = sum(play(single))
check(one > 150 && one < 500, "one stroke scrolls part of a screen (\(one) px)")
let turnBack = sum(play(made(5) { (move($0, 1, 1.25, 0.8, 1.9) - move($0, 3, 3.15, 0, 1.1), 0.85) }))
check(turnBack < one - 100, "after a pause, a stroke the other way scrolls back (\(one) then \(turnBack - one) px)")
let small = sum(play(made(5) { (move($0, 1, 1.25, 0.8, 1.9) - move($0, 1.6, 2.2, 0, 1) + move($0, 2.6, 2.7, 0, 0.5), 0.85) }))
check(small > one + 60, "once scrolling, a small stroke the same way counts (\(small - one) px)")
check(sum(play(made(3) { (move($0, 1, 1.3, 0.96, 1.69), 0.85) })) == 0, "a wind-up on its own doesn't scroll")
check(play(made(30) { _ in (1.0, 0.85) }, noise: 0.06).allSatisfy { $0 == 0 }, "a shaky still finger doesn't scroll")
check(sum(play(single, speed: 0.6)) < one * 7 / 10, "slow speed scrolls less")
do {
    var e = ScrollEngine(); e.begin(palm: 1)
    for i in 0..<36 { _ = e.track(tip: single[i].tip, knuckle: 0.85, time: Double(i) / 30) }
    check(e.isScrolling, "stroke is under way"); e.halt()
    check(e.tick(1 / 60) == 0 && !e.isScrolling, "halting stops it at once")
}
let pointing = madeUp(curl: [0, 0.8, 1, 1], thumbOut: false)
check(pointing.isPointing(aspect: a169, already: false) && pointing.pose(aspect: a169) == .other, "pointing is recognised, and isn't a fist or palm")
check(madeUp(curl: [0.1, 0.1, 0.3, 0.9], thumbOut: false).isPointing(aspect: a169, already: true), "other fingers opening mid-stroke doesn't end pointing")
check(!palmUp.isPointing(aspect: a169, already: true) && !fistUp.isPointing(aspect: a169, already: true), "palm and fist aren't pointing")
final class FakeKeys: ShortcutOutput { var sent: [Shortcut] = []; func send(_ s: Shortcut) -> Bool { sent.append(s); return true } }
final class FakeOutput: ScrollOutput { var aims = 0; func aim() { aims += 1 }; func scroll(_ p: Int) {} }
do {
    let out = FakeOutput(), d = HandDriver(sensitivity: 1, output: out, shortcuts: FakeKeys()); var m = WakeMachine(), stops = 0
    for i in 0..<(30 * 9) {
        let t = Double(i) / 30
        let hand = t < 1 ? palmUp : madeUp(curl: [0, 0.8, 1, 1], thumbOut: false, tipLift: CGFloat(move(t, 1.6, 1.75, -0.3, 0.7)))
        let f = TrackedFrame(time: t, hands: [hand], aspect: a169, processingMs: 0)
        let e = m.step(f); if let e, e != .woke { stops += 1 }
        d.process(f, event: e, machine: &m)
        if i == 54 { check(d.engine.isScrolling && out.aims == 1, "palm, point, move: it scrolls the front window") }
    }
    check(m.mode == .active && stops == 0, "pointing still keeps control for 7 s of reading")
    d.stop(); check(!d.engine.isScrolling, "stopping the driver stops scrolling")
}

// Gestures, through the whole chain: half a second of palm to wake, then `hands`.
func gestures(_ seconds: Double, off: Set<GestureKind> = [], noise: CGFloat = 0, _ hands: (Double) -> [Hand]) -> (keys: [Shortcut], mode: WakeMachine.Mode, scrolled: Int) {
    let keys = FakeKeys(), out = CountingOutput(), d = HandDriver(sensitivity: 1, output: out, shortcuts: keys)
    d.gestures.enabled.subtract(off)
    var m = WakeMachine(), strokes = 0
    for i in 0..<Int((seconds + 0.7) * 30) {
        let t = Double(i) / 30
        let f = TrackedFrame(time: t, hands: t < 0.7 ? [palmUp] : hands(t - 0.7), aspect: a169, processingMs: 0)
        let e = m.step(f)
        d.process(f, event: e, machine: &m)
        strokes = out.aims
    }
    d.stop()
    return (keys.sent, m.mode, strokes)
}
final class CountingOutput: ScrollOutput { var aims = 0; func aim() { aims += 1 }; func scroll(_ p: Int) {} }
func palmAt(_ dx: Double, _ dy: Double = 0) -> Hand { madeUp(x: 0.5 + CGFloat(dx * 0.13) / a169, y: 0.4 + CGFloat(dy * 0.13)) }
/// A hand turned at the wrist: the palm stays, the fingertips move `dx` palm lengths towards the user's right.
func turned(_ dx: Double, _ dy: Double = 0, arm: Double = 0) -> Hand {
    var h = madeUp(x: 0.5 - CGFloat(arm * 0.13) / a169, y: 0.4 + CGFloat(dy * 0.13), width: 0.6, thumbOut: false)
    for f in Hand.fingers.dropFirst() { for (k, j) in f.dropFirst(2).enumerated() { h.points[j]!.x -= CGFloat(dx * 0.13 * Double(k + 1) / 3) / a169 } }
    return h
}
/// Four quick swipes, each with a slower return.
let fourSwipes = { (t: Double) in (0..<4).reduce(0.0) { sum, n in let s = 0.5 + 0.7 * Double(n); return sum + move(t, s, s + 0.2, 0, 1.8) - move(t, s + 0.2, s + 0.6, 0, 1.8) } }
do {
    let left = gestures(4) { [turned(-fourSwipes($0))] }, right = gestures(4) { [turned(fourSwipes($0))] }
    check(left.keys == Array(repeating: .back, count: 4) && right.keys == Array(repeating: .forward, count: 4), "repeated swipes each count once, and the returns don't")
    check(left.scrolled == 0 && right.scrolled == 0, "swipes don't scroll the page")
}
check(gestures(2) { [turned(-move($0, 0.5, 0.7, 0, 1.8))] }.keys == [.back], "turning the wrist left goes back")
check(gestures(2) { [turned(move($0, 0.5, 0.7, 0, 1.8))] }.keys == [.forward], "turning it right goes forward")
check(gestures(4) { [turned(-move($0, 0.5, 0.7, 0, 1.8) + move($0, 1.8, 2, 0, 1.8))] }.keys == [.back, .forward], "after a rest, the other way counts")
check(gestures(4) { [turned(-move($0, 0.5, 0.7, 0, 1.8) + move($0, 1.8, 2.3, 0, 1.8))] }.keys == [.back], "coming back slowly after a rest does nothing")
check(gestures(3) { [turned(-move($0, 0.5, 0.7, 0, 1.8) + move($0, 0.8, 1.2, 0, 1.8))] }.keys == [.back], "coming back at your usual pace does nothing")
check(gestures(4) { [turned(-move($0, 0.5, 0.7, 0, 1.8) + move($0, 0.9, 1.1, 0, 3.4))] }.keys == [.back, .forward], "a full-speed swipe straight back the other way counts")
check(gestures(3) { [turned(0, arm: move($0, 0.5, 0.75, 0, 1.8))] }.keys == [], "moving the whole arm sideways does nothing")
check(gestures(2) { [turned(0, -move($0, 0.5, 0.75, 0, 2))] }.keys == [], "lowering the hand does nothing")
check(gestures(2) { [palmAt(move($0, 0.5, 0.75, 0, -1.8))] }.keys == [], "an open palm moving across does nothing")
check(gestures(2) { [madeUp(curl: [0.4, 0.5, 0.5, 0.4], x: 0.5 - CGFloat(move($0, 0.5, 0.75, 0, 0.13)), thumbOut: false)] }.keys == [], "a relaxed hand moving sideways does nothing")
let ok = { (y: Double) in madeUp(y: 0.4 + CGFloat(y * 0.13), pinch: true) }
check(gestures(3) { [ok(move($0, 0.5, 1.5, 0, 1.2))] }.keys == [.zoomIn, .zoomIn, .zoomIn], "pinch and raise zooms in, step by step")
check(gestures(3) { [ok(-move($0, 0.5, 1.5, 0, 1.2))] }.keys == [.zoomOut, .zoomOut, .zoomOut], "pinch and lower zooms out")
check(gestures(4) { $0 < 1.6 ? [ok(move($0, 0.5, 1.5, 0, 1.2))] : [palmAt(0, 1.2 - move($0, 1.9, 2.9, 0, 1.2))] }.keys == [.zoomIn, .zoomIn, .zoomIn], "letting go of the pinch to move back doesn't zoom")
check(gestures(8) { _ in [ok(0)] }.keys == [], "a still pinch does nothing")
let okAt = { (right: Double, up: Double) in madeUp(x: 0.5 - CGFloat(right * 0.13) / a169, y: 0.4 + CGFloat(up * 0.13), pinch: true) }
check(gestures(3) { [okAt(move($0, 0.5, 1.5, 0, 1.6), 0)] }.keys == [.nextWindow, .nextWindow], "pinch and move right steps through windows")
check(gestures(3) { [okAt(-move($0, 0.5, 1.5, 0, 0.9), 0)] }.keys == [.previousWindow], "pinch and move left goes to the previous window")
check(gestures(3) { [okAt(move($0, 0.5, 0.7, 0, 0.9), 0)] }.keys == [.nextWindow], "a fast sideways pinch switches once, and isn't a swipe")
check(gestures(3) { t in [okAt(move(t, 0.5, 1.5, 0, 0.8), move(t, 0.5, 1.5, 0, 1.2))] }.keys == [.zoomIn, .zoomIn, .zoomIn], "zooming with a sideways drift only zooms")
check(gestures(3) { t in [okAt(move(t, 0.5, 1.5, 0, 1.6), move(t, 0.5, 1.5, 0, 0.6))] }.keys == [.nextWindow, .nextWindow], "moving sideways with a drift upwards only switches windows")
check(gestures(5) { t in [okAt(move(t, 2, 3, 0, 1.6), move(t, 0.5, 1.5, 0, 0.8))] }.keys == [.zoomIn, .zoomIn], "once zooming, moving sideways does nothing until you let go")
check(gestures(6) { t in t < 1.8 ? [okAt(0, move(t, 0.5, 1.5, 0, 0.8))] : t < 2.3 ? [palmAt(0, 0.8)] : [okAt(move(t, 3, 4, 0, 0.9), 0.8)] }.keys == [.zoomIn, .zoomIn, .nextWindow], "letting go lets the next pinch do the other thing")
check(gestures(3) { t in t > 0.6 ? [turned(move(t, 0.75, 0.95, 0, 1.8))] : [okAt(0, 0)] }.keys == [], "a pinch lost to blur mid-move doesn't go back or forward")
check(gestures(3, off: [.windows]) { [okAt(move($0, 0.5, 1.5, 0, 1.6), 0)] }.keys == [], "switching windows can be turned off")
check(gestures(3, off: [.zoom]) { [okAt(move($0, 0.5, 1.5, 0, 1.6), 0)] }.keys == [.nextWindow, .nextWindow], "and works with zoom turned off")
// App switcher. The second hand is `left`; `r` is the hand that woke it.
let left = madeUp(x: 0.25)
func r(_ dx: Double) -> Hand { palmAt(-dx) }
check(gestures(3) { _ in [palmUp, left] }.keys == [.openSwitcher, .closeSwitcher], "two palms open the switcher once, and stopping closes it")
check(gestures(2) { $0 < 0.4 ? [palmUp, left] : [palmUp] }.keys == [], "a second palm passing by does nothing")
let flicks = { (t: Double) in move(t, 1, 1.2, 0, 0.9) - move(t, 1.3, 1.5, 0, 0.9) + move(t, 1.6, 1.8, 0, 0.9) - move(t, 1.9, 2.1, 0, 0.9) }
do {
    let g = gestures(4) { t in t > 2.5 ? [fistUp, left] : [r(flicks(t)), left] }
    check(g.keys == [.openSwitcher, .nextApp, .nextApp, .chooseApp], "two flicks right, then a fist: moves twice and chooses")
    check(g.mode == .active, "and the choosing fist doesn't stop it, even when held")
    let h = gestures(5) { t in t > 3.4 ? [fistUp] : t > 2.9 ? [palmUp] : t > 2.5 ? [fistUp] : [r(flicks(t))] + (t < 0.9 ? [left] : []) }
    check(h.keys == [.openSwitcher, .nextApp, .nextApp, .chooseApp] && h.mode == .watching, "one hand is enough once open, and the next fist stops as usual")
}
check(gestures(3) { t in [r(-move(t, 1, 1.2, 0, 0.9)), left] }.keys == [.openSwitcher, .previousApp, .closeSwitcher], "a flick left moves back")
check(gestures(4) { t in t < 0.9 ? [palmUp, left] : t < 2.5 ? [madeUp(x: 0.25 - CGFloat(flicks(t) * 0.13) / a169)] : [madeUp(curl: closed, x: 0.25, thumbOut: false)] }.keys
    == [.openSwitcher, .nextApp, .nextApp, .chooseApp], "the hand that didn't wake it can flick and choose")
check(gestures(2.5) { t in t < 1 ? [palmUp, left] : [palmUp] + (t < 1.4 ? [madeUp(curl: closed, x: 0.25, y: 0.4 - CGFloat(move(t, 1, 1.4, 0, 0.4)), thumbOut: false)] : []) }.keys == [.openSwitcher, .closeSwitcher],
      "a hand curling up on its way down doesn't choose")
check(gestures(3) { t in t < 1 ? [palmUp, left] : [] }.keys == [.openSwitcher, .closeSwitcher], "both hands leaving closes it without switching")
check(gestures(12) { _ in [palmUp, left] }.keys == [.openSwitcher, .closeSwitcher], "so do 10 s without a flick, and it doesn't reopen")
check(gestures(4, off: [.switchApp]) { _ in [palmUp, left] }.keys == [], "switched-off gestures do nothing")
do {
    // Command must never stay down.
    var log: [String] = [], down = false
    var sender: ShortcutSender? = ShortcutSender { k, d, f in
        if k == 55 { down = d }
        log.append("\(k)\(d ? "+" : "-")\(f.contains(.maskCommand) ? "c" : "")\(f.contains(.maskShift) ? "s" : "")")
    }
    _ = sender!.send(.openSwitcher); check(down && log == ["55+c", "48+c", "48-c"], "opening holds Command and taps Tab")
    _ = sender!.send(.nextApp); _ = sender!.send(.previousApp)
    check(down && log.suffix(4) == ["48+c", "48-c", "48+cs", "48-cs"], "Tab moves on, Shift-Tab moves back")
    _ = sender!.send(.chooseApp); check(!down, "choosing lets go of Command")
    log = []; check(!sender!.send(.nextApp) && !sender!.send(.closeSwitcher) && log.isEmpty, "with the switcher closed, Tab and Escape are never sent")
    _ = sender!.send(.openSwitcher); _ = sender!.send(.closeSwitcher)
    check(!down && log.suffix(3) == ["53+c", "53-c", "55-"], "closing presses Escape before letting go")
    _ = sender!.send(.zoomIn); check(!down, "zoom lets go of Command")
    log = []; _ = sender!.send(.nextWindow); _ = sender!.send(.previousWindow)
    check(!down && log == ["55+c", "50+c", "50-c", "55-", "55+c", "50+cs", "50-cs", "55-"], "window switching sends Command-` and Shift-Command-`, and lets go")
    _ = sender!.send(.openSwitcher); sender = nil; check(!down, "so does quitting halfway")

    let d = HandDriver(sensitivity: 1, output: FakeOutput(), shortcuts: ShortcutSender { k, on, _ in if k == 55 { down = on } })
    var m = WakeMachine()
    func open() {
        m = WakeMachine()
        for i in 0..<45 {
            let f = TrackedFrame(time: Double(i) / 30, hands: i < 18 ? [palmUp] : [palmUp, left], aspect: a169, processingMs: 0)
            let e = m.step(f); d.process(f, event: e, machine: &m)
        }
    }
    open(); check(down, "switcher open through the whole chain"); d.stop(); check(!down, "camera off, lock or quit lets go")
    open(); RunLoop.main.run(until: Date() + 2); check(!down, "so does the camera going quiet"); d.stop()
}
do {
    let r = gestures(6) { t in [madeUp(curl: [0, 0.8, 1, 1], thumbOut: false, tipLift: CGFloat(downPage[min(downPage.count - 1, Int(t * 30))].tip! - 1.2))] }
    check(r.keys.isEmpty && r.scrolled > 0, "scrolling sets off no shortcuts (\(r.scrolled) strokes)")
}
check(ShortcutSender.isSafe(.back, in: "com.apple.Safari") && !ShortcutSender.isSafe(.back, in: "com.apple.dt.Xcode") && !ShortcutSender.isSafe(.forward, in: nil), "back and forward only in browsers and viewers")

do {
    var r = MotionTest(start: 0)
    for i in 0...(31 * 30) { r.step(TrackedFrame(time: Double(i) / 30, hands: [pointing], aspect: a169, processingMs: 0)) }
    let lines = r.report.split(separator: "\n")
    check(r.phase == .done && lines.count == 4 && lines[1].hasPrefix("Down the page (30 fps): "), "motion test records each part (\(r.report.count) characters)")
}

do {
    var r = PinchTest(start: 0)
    for i in 0...(26 * 30) { r.step(TrackedFrame(time: Double(i) / 30, hands: [okAt(0, 0)], aspect: a169, processingMs: 0)) }
    let lines = r.report.split(separator: "\n")
    check(r.isDone && lines.count == 3 && lines[2].hasPrefix("Sideways: "), "pinch recording has both parts (\(r.report.count) characters)")
}
do {
    var r = SwipeTest(start: 0)
    for i in 0...(32 * 30) { r.step(TrackedFrame(time: Double(i) / 30, hands: i % 9 == 0 ? [] : [turned(0)], aspect: a169, processingMs: 0)) }
    let lines = r.report.split(separator: "\n")
    check(r.isDone && lines.count == 4 && lines[1].hasPrefix("Left: 8") && lines[1].contains(" - "), "swipe recording has each part (\(r.report.count) characters)")
    print("info  one frame: \(SwipeTest.row(TrackedFrame(time: 0, hands: [turned(0)], aspect: a169, processingMs: 0)))")
}

// Finger comparison
do {
    var f = FingerTest(start: 0), phases: [FingerTest.Phase] = []
    for i in 0...(25 * 15) {
        let t = Double(i) / 15
        let hand = t < 14 ? madeUp(curl: [0.4, 0.4, 0.4, 0.4]) : fistUp
        f.step(TrackedFrame(time: t, hands: i % 10 == 0 ? [] : [hand], aspect: a169, processingMs: 0))
        if phases.last != f.phase { phases.append(f.phase) }
    }
    check(phases == [.ready, .relaxed, .change, .fist, .done], "finger test runs through its phases")
    check(f.detail == "Relaxed read as fist: 0%\nFist read as fist: 100%", "finger test tells the hands apart")
    print(f.report)
}

#if RECORDED
checkRecordings() // optional checks against real recordings, kept out of git
#endif

// Tracker on drawn images
func picture(_ text: String, size: CGFloat, x: CGFloat) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, nil, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: 1280, height: 720, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(gray: 0.6, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    text.draw(at: NSPoint(x: x, y: 150), withAttributes: [.font: NSFont.systemFont(ofSize: size)])
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}
let tracker = HandTracker()
check(try! tracker.track(picture("", size: 10, x: 0), time: 0).hands.isEmpty, "blank image has no hands")
check(try! tracker.track(picture("😀", size: 300, x: 450), time: 0).hands.isEmpty, "a face is ignored")
let drawn = try! tracker.track(picture("✋🏽", size: 300, x: 800), time: 0)
print("info  drawn hand: \(drawn.hands.map { $0.points.count }) points, \(Int(drawn.processingMs)) ms")
if let h = drawn.hands.first, let w = h.points[.wrist], let t = h.points[.middleTip] {
    check(w.x > 0.5 && t.y > w.y, "drawn hand is found on the right side, fingers up")
}

for (text, expected) in [("✋🏽", Pose.openPalm), ("✊🏽", .fist), ("👍🏽", nil), ("✌🏽", .other), ("☝🏽", .other), ("🤏🏽", .other)] as [(String, Pose?)] {
    let f = try! tracker.track(picture(text, size: 300, x: 450), time: 0)
    let reach = f.hands.first?.reaches(aspect: f.aspect).map { $0.map { String(format: "%.2f", $0) } ?? "-" } ?? []
    let pose = f.hands.first?.pose(aspect: f.aspect)
    print("info  drawn \(text): \(pose.map { "\($0)" } ?? "no hand found") \(reach)")
    if let expected, let pose, expected != .fist { check(pose == expected, "drawn \(text)") }
}

// Pictures of the indicator, for a look
let view = IndicatorView(frame: NSRect(origin: .zero, size: IndicatorView.size))
view.hands = drawn.hands
view.title = drawn.hands.isEmpty ? "Looking for a hand" : "Hand in view"
view.detail = s.text
if CommandLine.arguments.count > 2 { view.active = true; view.controllingHand = 0; view.title = "Active: make a fist to stop"; view.detail = "Cooking test, 6:40 left\n1 accidental wake" }
let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
view.cacheDisplay(in: view.bounds, to: rep)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
