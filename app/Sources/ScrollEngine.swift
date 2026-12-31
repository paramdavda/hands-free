import CoreGraphics
import Foundation

/// Scrolls the page with strokes of the index finger, with a trackpad-like glide.
/// Finger up moves the page up (positive pixels, further down the page).
///
/// Tuned on recorded motion, which showed that strokes are fast, the way back is slower, the finger often winds up the other way first, and
/// the knuckles hardly move. Pure logic: distances are in palm lengths, speeds per second.
struct ScrollEngine {
    struct Settings {
        // Speeds that count as a stroke: above wind-ups and returns. Downward ones are naturally faster.
        var upSpeed = 6.0
        var downSpeed = 8.4
        var repeatSpeed = 4.0      // for another stroke the same way
        var repeatWithin = 6.0
        var travel = 0.15          // least movement in a stroke
        var turn = 0.08            // movement back that counts as turning round
        var handShare = 0.6        // more knuckle than this, relative to fingertip, is the whole hand moving
        var calmSpeed = 1.0        // a pause this slow...
        var calmTime = 1.0         // ...and this long allows the other direction
        var settle = 0.3           // after the finger appears
        // Pixels
        var gain = 190.0           // per palm length
        var glideTime = 0.2
        var glideTop = 900.0       // pixels per second
        var stale = 0.3            // stop if no hand has been seen for this long
    }

    /// Movement since the finger last turned round.
    private struct Run { var direction: Double; var start, furthest: Double; var startKnuckle: Double; var used = false }

    var settings = Settings()
    var sensitivity = 1.0

    private var palm = 0.1
    private var seenSince: Double?
    private var history: [(t: Double, tip: Double, knuckle: Double)] = []
    private var run: Run?
    private var anchor = (tip: 0.0, knuckle: 0.0)
    private var stroke: (direction: Double, peak: Double)?
    private var lastDirection: (direction: Double, time: Double)?
    private var locked = false     // the way back from a stroke must not scroll
    private var lastFast = -Double.infinity
    private var pending = 0.0      // pixels not sent yet
    private var glide = 0.0        // pixels per second
    private var remainder = 0.0
    private var sinceSeen = 0.0

    var isScrolling: Bool { stroke != nil || glide != 0 || abs(pending) >= 0.5 }

    mutating func begin(palm: Double) {
        halt()
        self.palm = palm
        lastDirection = nil
        locked = false
        lastFast = -.infinity
    }

    /// Stops everything at once, glide included.
    mutating func halt() {
        pending = 0; glide = 0; remainder = 0
        forgetFinger()
    }

    private mutating func forgetFinger() {
        stroke = nil; run = nil; seenSince = nil; history = []
    }

    /// Heights of the index fingertip and its knuckle, or nil when they can't be used in this frame.
    /// Returns true when a stroke starts.
    mutating func track(tip rawTip: Double?, knuckle rawKnuckle: Double?, time: Double) -> Bool {
        guard let rawTip, let rawKnuckle else {
            // Fast fingers blur, so a few missing frames are normal; tick() gives up after longer.
            if stroke != nil { stroke = nil; run?.used = true }
            return false
        }
        sinceSeen = 0
        let tip = rawTip / palm, knuckle = rawKnuckle / palm
        history.append((time, tip, knuckle))
        history.removeAll { time - $0.t > 0.16 }
        if seenSince == nil { seenSince = time }
        guard time - seenSince! >= settings.settle, let old = history.last(where: { time - $0.t >= 0.055 }) else {
            anchor = (tip, knuckle)
            return false
        }
        let speed = (tip - old.tip) / (time - old.t)

        if time - lastFast >= settings.calmTime { locked = false }
        if abs(speed) >= settings.calmSpeed { lastFast = time }

        // Follow the finger from one turn to the next.
        if var r = run {
            if (tip - r.furthest) * r.direction >= 0 {
                let advance = (tip - r.furthest) * r.direction
                r.furthest = tip
                run = r
                if let s = stroke { pending += s.direction * advance * settings.gain * sensitivity }
            } else if (r.furthest - tip) * r.direction >= settings.turn {
                let turned = history.last { $0.tip == r.furthest } ?? old
                stroke = nil
                run = Run(direction: -r.direction, start: r.furthest, furthest: tip, startKnuckle: turned.knuckle)
            }
        } else if abs(tip - anchor.tip) >= settings.turn {
            run = Run(direction: tip > anchor.tip ? 1 : -1, start: anchor.tip, furthest: tip, startKnuckle: anchor.knuckle)
        } else {
            anchor.tip += (tip - anchor.tip) * 0.05 // forget slow drift
            anchor.knuckle += (knuckle - anchor.knuckle) * 0.05
        }
        guard let r = run else { return false }
        let ahead = speed * r.direction
        let wholeHand = abs(knuckle - r.startKnuckle) > settings.handShare * abs(tip - r.start)

        if let s = stroke {
            let peak = max(s.peak, ahead)
            stroke = (s.direction, peak)
            if wholeHand {
                stroke = nil; run?.used = true
            } else if ahead < peak * 0.5 { // slowing down: let the page carry on from its present speed
                glide = s.direction * min(settings.glideTop, max(0, ahead) * settings.gain) * sensitivity
                stroke = nil; run?.used = true
            }
            return false
        }

        if time - lastFast > 0.2 { // resting: whatever comes next is a new movement
            run = nil
            anchor = (tip, knuckle)
            return false
        }
        let repeating = lastDirection.map { $0.direction == r.direction && time - $0.time < settings.repeatWithin } ?? false
        let needed = repeating ? settings.repeatSpeed : r.direction > 0 ? settings.upSpeed : settings.downSpeed
        let goingBack = locked && lastDirection?.direction != r.direction
        let travelled = abs(r.furthest - r.start)
        guard !r.used, !goingBack, !wholeHand, ahead >= needed, travelled >= settings.travel else { return false }
        glide = 0
        pending += r.direction * travelled * settings.gain * sensitivity // nothing is lost while making sure
        stroke = (r.direction, ahead)
        lastDirection = (r.direction, time)
        locked = true
        return true
    }

    /// Whole pixels to scroll for the next `dt` seconds.
    mutating func tick(_ dt: Double) -> Int {
        sinceSeen += dt
        if sinceSeen > settings.stale { forgetFinger() }
        let part = pending * (1 - exp(-dt / 0.04)) // spreads each camera frame's movement over several screen frames
        pending -= part
        var amount = part + glide * dt
        glide *= exp(-dt / settings.glideTime)
        if abs(glide) < 20 { glide = 0 }
        if abs(pending) < 0.5 { amount += pending; pending = 0 }
        remainder += amount
        let whole = remainder.rounded()
        remainder -= whole
        return Int(whole)
    }
}
