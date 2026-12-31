import CoreGraphics
import Foundation

/// Turns frames into "someone deliberately took control" and "they let go".
/// Pure logic: no camera, clock or system calls.
struct WakeMachine {
    enum Mode: Equatable { case watching, active }
    enum Event: Equatable { case woke, stoppedByFist, stoppedByAbsence, stoppedByIdle }

    struct Settings {
        var wakeHold = 0.5         // seconds of still, open palm
        var fistHold = 0.4
        var absence = 3.0
        var idle = 3.0             // a relaxed hand that stays put this long lets go
        var idlePointing = 10.0    // longer while pointing, to allow for reading between strokes
        var idleMove: CGFloat = 0.5  // moving this far counts as using it, in palm lengths
        var cooldown = 0.5         // after a fist, so reopening your hand doesn't wake it again
        var flicker = 0.15         // a hold survives misread frames this short
        var stillness: CGFloat = 0.6 // how far a palm may drift while waking, in palm lengths
        var follow: CGFloat = 3.0  // how far the hand in control may jump between sightings, in palm lengths
    }

    private struct Hold { var since, lastSeen: TimeInterval; var start, position: CGPoint; var palm: CGFloat }

    var settings = Settings()
    private(set) var mode = Mode.watching
    /// 0...1 while an open palm is being held.
    private(set) var wakeProgress = 0.0
    /// Index into the latest frame's hands of the one in control.
    private(set) var controllingHand: Int?

    /// True from the first frame of a possible fist, so scrolling can freeze before the stop is certain.
    var isFrozen: Bool { mode == .active && fist != nil }

    private var wake: Hold?
    private var activity: (position: CGPoint, time: TimeInterval)?
    private var control: (position: CGPoint, palm: CGFloat, lastSeen: TimeInterval)?
    private var fist: (since: TimeInterval, lastSeen: TimeInterval)?
    private var fistTaken = false
    private var fistSeen = -Double.infinity
    private var quietUntil = -Double.infinity

    mutating func step(_ frame: TrackedFrame) -> Event? {
        let hands = frame.hands.enumerated().compactMap { i, h -> (index: Int, pose: Pose, pointing: Bool, position: CGPoint, palm: CGFloat)? in
            guard let c = h.palmCentre(aspect: frame.aspect), let p = h.palmSize(aspect: frame.aspect) else { return nil }
            return (i, h.pose(aspect: frame.aspect), h.isPointing(aspect: frame.aspect, already: false), c, p)
        }
        let t = frame.time
        controllingHand = nil

        switch mode {
        case .watching:
            guard t >= quietUntil else { return nil }
            let palms = hands.filter { $0.pose == .openPalm }
            if var hold = wake {
                let near = palms.min { $0.position.distance(to: hold.position) < $1.position.distance(to: hold.position) }
                if let near, near.position.distance(to: hold.start) <= settings.stillness * hold.palm {
                    hold.lastSeen = t
                    hold.position = near.position
                    wake = hold
                    wakeProgress = min(1, (t - hold.since) / settings.wakeHold)
                    if t - hold.since >= settings.wakeHold {
                        mode = .active
                        control = (near.position, near.palm, t)
                        controllingHand = near.index
                        endHolds()
                        activity = (near.position, t)
                        return .woke
                    }
                    return nil
                }
                // A palm that moved away starts again at once; a missing one gets a moment's grace.
                if near == nil, t - hold.lastSeen <= settings.flicker { return nil }
                endHolds()
            }
            // The biggest palm is the closest to the screen.
            if let p = palms.max(by: { $0.palm < $1.palm }) {
                wake = Hold(since: t, lastSeen: t, start: p.position, position: p.position, palm: p.palm)
            }

        case .active:
            guard let c = control else { mode = .watching; return nil }
            let near = hands.min { $0.position.distance(to: c.position) < $1.position.distance(to: c.position) }
            guard let near, near.position.distance(to: c.position) <= settings.follow * c.palm else {
                if t - c.lastSeen >= settings.absence { release(); return .stoppedByAbsence }
                return nil
            }
            control = (near.position, near.palm, t)
            controllingHand = near.index
            if near.pose == .fist { fistSeen = t } else if t - fistSeen > settings.flicker { fistTaken = false }
            if near.pose == .fist, !fistTaken {
                fist = (fist?.since ?? t, t)
                if let f = fist, t - f.since >= settings.fistHold {
                    release()
                    quietUntil = t + settings.cooldown
                    return .stoppedByFist
                }
            } else if let f = fist, t - f.lastSeen > settings.flicker {
                fist = nil
            }
            // An open palm or a moving hand is in use. A relaxed hand hanging still is not.
            // The open palm must count: otherwise it would let go and wake again, over and over.
            if near.pose == .openPalm || near.position.distance(to: activity?.position ?? .zero) > settings.idleMove * near.palm {
                activity = (near.position, t)
            } else if let a = activity, t - a.time >= (near.pointing ? settings.idlePointing : settings.idle) {
                release()
                return .stoppedByIdle
            }
        }
        return nil
    }

    /// Scrolling counts as using it, even with the hand held still.
    mutating func noteActivity(_ time: TimeInterval) { activity?.time = time }

    /// While the app switcher is open: control follows the hand using it, and a fist means "choose".
    /// That fist has to open again before a fist can mean "stop".
    mutating func lend(to index: Int?, in frame: TrackedFrame) {
        guard mode == .active else { return }
        fist = nil
        fistTaken = true
        fistSeen = frame.time
        noteActivity(frame.time)
        guard let index, let c = frame.hands[index].palmCentre(aspect: frame.aspect),
              let p = frame.hands[index].palmSize(aspect: frame.aspect) else { return }
        control = (c, p, frame.time)
        controllingHand = index
        activity = (c, frame.time)
    }

    private mutating func endHolds() { wake = nil; fist = nil; wakeProgress = 0 }
    private mutating func release() { mode = .watching; control = nil; controllingHand = nil; activity = nil; fistTaken = false; endHolds() }
}

/// Counts wakes over a stretch of ordinary cooking, when every wake is an accident.
struct CookingTest {
    static let length = 600.0
    let start: TimeInterval
    private(set) var wakes = 0
    private(set) var finished = false

    init(start: TimeInterval) { self.start = start }

    mutating func step(time: TimeInterval, event: WakeMachine.Event?) {
        guard !finished else { return }
        if event == .woke { wakes += 1 }
        if time - start >= Self.length { finished = true }
    }

    func text(at time: TimeInterval) -> String {
        let count = "\(wakes) accidental wake\(wakes == 1 ? "" : "s")"
        if finished { return "Cooking test done:\n\(count) in 10 minutes" }
        let left = max(0, Int(Self.length - (time - start)))
        return String(format: "Cooking test, %d:%02d left\n%@", left / 60, left % 60, count)
    }
}
