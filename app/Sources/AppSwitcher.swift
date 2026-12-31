import CoreGraphics
import Foundation

/// Two open palms open the app switcher, flicks move along it, a fist chooses. Pure logic.
struct AppSwitcher {
    struct Settings {
        var palmsHold = 0.6
        var fistHold = 0.2
        var fistDrift = 0.5      // a hand on its way down can look like a fist, so a choosing fist keeps still
        var absence = 1.0        // no hands for this long closes it without switching
        var patience = 10.0      // so does this long without a flick
        var flicker = 0.15
    }

    private struct Track {
        var position: CGPoint, palm: CGFloat, lastSeen: Double
        var flick = FlickDetector(travel: 0.6, speed: 3.0, rest: 0.4)
        var fist: (since: Double, lastSeen: Double, start: CGPoint)?
        var flickedAt = -Double.infinity
    }

    var settings = Settings()
    private(set) var isOpen = false
    /// The hand to follow while open: the one that flicked last.
    private(set) var leader: Int?

    private var palms: (since: Double, lastSeen: Double)?
    private var used = false
    private var tracks: [Track] = []
    private var lastHand = 0.0, lastUse = 0.0

    /// Both palms are up, or were a moment ago.
    var isWaiting: Bool { palms != nil }

    mutating func step(_ frame: TrackedFrame, enabled: Bool) -> Shortcut? {
        let t = frame.time
        leader = nil
        guard enabled else {
            palms = nil
            return isOpen ? close(.closeSwitcher) : nil
        }
        if frame.hands.filter({ $0.pose(aspect: frame.aspect) == .openPalm }).count >= 2 {
            palms = (palms?.since ?? t, t)
        } else if let p = palms, t - p.lastSeen > settings.flicker {
            palms = nil
            used = false
        }
        guard isOpen else {
            guard let p = palms, !used, t - p.since >= settings.palmsHold else { return nil }
            used = true
            isOpen = true
            tracks = []
            lastHand = t
            lastUse = t
            _ = follow(frame)
            return .openSwitcher
        }

        let seen = follow(frame)
        if !seen.isEmpty { lastHand = t }
        if t - lastHand >= settings.absence || t - lastUse >= settings.patience { return close(.closeSwitcher) }
        leader = seen.max { tracks[$0.track].flickedAt < tracks[$1.track].flickedAt }?.hand

        for (hand, i) in seen {
            let h = frame.hands[hand], isFist = h.pose(aspect: frame.aspect) == .fist
            if isFist {
                let f = tracks[i].fist
                tracks[i].fist = (f?.since ?? t, t, f?.start ?? tracks[i].position)
                tracks[i].flick.forgetTrail()
                let fist = tracks[i].fist!
                if tracks[i].position.distance(to: fist.start) > CGFloat(settings.fistDrift) * tracks[i].palm {
                    tracks[i].fist = (t, t, tracks[i].position)
                } else if t - fist.since >= settings.fistHold,
                          !seen.contains(where: { tracks[$0.track].flickedAt > tracks[i].flickedAt }) {
                    leader = hand
                    return close(.chooseApp)
                }
                continue
            }
            if let f = tracks[i].fist, t - f.lastSeen > settings.flicker { tracks[i].fist = nil }
            // The fingertip moves with a turn of the wrist as well as with the arm.
            guard let tip = h.points[.middleTip] else { continue }
            let palm = Double(tracks[i].palm)
            if let d = tracks[i].flick.step(x: Double(tip.x * frame.aspect) / palm, y: Double(tip.y) / palm, counts: true, time: t) {
                tracks[i].flickedAt = t
                lastUse = t
                leader = hand
                return d == .right ? .nextApp : .previousApp
            }
        }
        return nil
    }

    private mutating func close(_ how: Shortcut) -> Shortcut {
        isOpen = false
        tracks = []
        return how
    }

    /// Matches this frame's hands to the ones seen before, nearest first.
    private mutating func follow(_ frame: TrackedFrame) -> [(hand: Int, track: Int)] {
        let t = frame.time
        tracks.removeAll { t - $0.lastSeen > 0.5 }
        let hands = frame.hands.enumerated().compactMap { i, h -> (Int, CGPoint, CGFloat)? in
            guard let c = h.palmCentre(aspect: frame.aspect), let p = h.palmSize(aspect: frame.aspect), p > 0.03 else { return nil }
            return (i, c, p)
        }
        var pairs: [(d: CGFloat, hand: Int, track: Int)] = []
        for (n, h) in hands.enumerated() {
            for (k, track) in tracks.enumerated() {
                let d = h.1.distance(to: track.position)
                if d <= 2.5 * track.palm { pairs.append((d, n, k)) }
            }
        }
        var result: [(hand: Int, track: Int)] = [], doneHands = Set<Int>(), doneTracks = Set<Int>()
        for p in pairs.sorted(by: { $0.d < $1.d }) where !doneHands.contains(p.hand) && !doneTracks.contains(p.track) {
            doneHands.insert(p.hand)
            doneTracks.insert(p.track)
            tracks[p.track].position = hands[p.hand].1
            tracks[p.track].lastSeen = t // palm length stays as first seen, so distances don't wobble
            result.append((hands[p.hand].0, p.track))
        }
        for (n, h) in hands.enumerated() where !doneHands.contains(n) {
            tracks.append(Track(position: h.1, palm: h.2, lastSeen: t))
            result.append((h.0, tracks.count - 1))
        }
        return result
    }
}
