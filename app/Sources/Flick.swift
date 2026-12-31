import Foundation

/// Recognises quick sideways strokes, like flicking through pages. Distances are in palm lengths.
/// After a stroke, movement the other way is taken as the hand coming back until it has rested,
/// unless `reversal` is set and it is clearly too fast for that.
struct FlickDetector {
    enum Direction { case left, right } // as the user sees it

    var travel: Double
    var speed: Double
    var repeatSpeed: Double // for another stroke the same way
    var rest: Double
    var window = 0.3

    private var trail: [(t: Double, x: Double, y: Double, counts: Bool)] = []
    /// The share of the last stroke's speed that a stroke straight back the other way must reach. nil: never counts.
    var reversal: Double?
    private var last: Direction?
    private var peak = 0.0
    private var ready = true
    private var calmSince: Double?
    private(set) var velocity = 0.0

    init(travel: Double, speed: Double, repeatSpeed: Double? = nil, rest: Double) {
        self.travel = travel
        self.speed = speed
        self.repeatSpeed = repeatSpeed ?? speed
        self.rest = rest
    }

    mutating func forgetTrail() { trail = []; velocity = 0 }

    /// `counts` is whether the hand has the right shape in this frame. Blur can hide it, so half will do.
    mutating func step(x: Double, y: Double, counts: Bool, time t: Double) -> Direction? {
        trail.append((t, x, y, counts))
        trail.removeAll { t - $0.t > window }
        guard let before = trail.last(where: { t - $0.t >= 0.055 }), let now = trail.last else { return nil }
        let v = (now.x - before.x) / (t - before.t)
        velocity = v
        // The camera isn't mirrored: the user's right is its left.
        let direction: Direction = v < 0 ? .right : .left

        if abs(v) < 1 {
            calmSince = calmSince ?? t
            ready = true
            if t - calmSince! >= rest { last = nil }
        } else {
            calmSince = nil
            if let last, direction != last { ready = true } // on its way back, so the next stroke may count
        }
        if direction == last, !ready { peak = max(peak, abs(v)) }
        let needed: Double
        if last == nil { needed = speed } else if last == direction { needed = repeatSpeed }
        else if let reversal { needed = max(speed, reversal * min(peak, 1.5 * speed)) } else { return nil }
        guard ready, abs(v) >= needed else { return nil }
        // Measured from where the hand last turned, so a wind-up doesn't shorten the stroke.
        let start = v > 0 ? trail.min { $0.x < $1.x }! : trail.max { $0.x < $1.x }!
        let path = trail.filter { $0.t >= start.t }
        guard abs(now.x - start.x) >= travel, abs(now.y - start.y) < 0.6 * abs(now.x - start.x),
              path.filter(\.counts).count * 2 >= path.count else { return nil }
        ready = false
        last = direction
        peak = abs(v)
        trail = []
        return direction
    }
}
