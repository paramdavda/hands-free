import CoreGraphics
import Vision

enum Pose: Equatable { case openPalm, fist, other }

extension Hand {
    /// Joint position in units of image height, so distances are the same in every direction.
    private func at(_ joint: Joint, _ aspect: CGFloat) -> CGPoint? {
        points[joint].map { CGPoint(x: $0.x * aspect, y: $0.y) }
    }

    func palmCentre(aspect: CGFloat) -> CGPoint? {
        guard let w = at(.wrist, aspect), let m = at(.middleMCP, aspect) else { return nil }
        return CGPoint(x: (w.x + m.x) / 2, y: (w.y + m.y) / 2)
    }

    /// How far each fingertip reaches from the wrist compared with its middle joint.
    /// About 1.3 or more when straight, below 1 when curled. nil where a joint wasn't seen.
    func reaches(aspect: CGFloat) -> [CGFloat?] {
        let pairs: [(Joint, Joint)] = [(.indexTip, .indexPIP), (.middleTip, .middlePIP), (.ringTip, .ringPIP), (.littleTip, .littlePIP)]
        return pairs.map { tip, middle in
            guard let w = at(.wrist, aspect), let t = at(tip, aspect), let m = at(middle, aspect) else { return nil }
            let base = m.distance(to: w)
            return base > 0 ? t.distance(to: w) / base : nil
        }
    }

    /// Index finger out and at least two of the others less so. Once pointing, only an open palm or a
    /// curled index ends it: mid-stroke the other fingers open up and the index looks shorter.
    func isPointing(aspect: CGFloat, already: Bool) -> Bool {
        let r = reaches(aspect: aspect)
        guard let index = r[0] else { return false }
        if already { return index > 0.8 && pose(aspect: aspect) == .other }
        return index > 1.1 && r.dropFirst().compactMap { $0 }.filter { $0 < index - 0.12 }.count >= 2
    }

    /// Index knuckle to little knuckle, in palm lengths. Small when the hand is edge-on.
    func knuckleWidth(aspect: CGFloat) -> CGFloat? {
        guard let palm = palmSize(aspect: aspect), palm > 0,
              let index = at(.indexMCP, aspect), let little = at(.littleMCP, aspect) else { return nil }
        return index.distance(to: little) / palm
    }

    func pose(aspect: CGFloat) -> Pose {
        guard let palm = palmSize(aspect: aspect), palm >= 0.07,
              let wrist = at(.wrist, aspect), let knuckle = at(.middleMCP, aspect) else { return .other }
        let reach = reaches(aspect: aspect)

        if reach.allSatisfy({ ($0 ?? 0) > 1.18 }),
           (knuckle.y - wrist.y) / palm > 0.75, // fingers point up, within about 40 degrees
           let index = at(.indexMCP, aspect), let little = at(.littleMCP, aspect),
           index.distance(to: little) / palm > 0.45, // flat to the camera, not edge-on
           let thumb = at(.thumbTip, aspect), thumb.distance(to: index) / palm > 0.4 { // thumb out
            return .openPalm
        }
        // Curled fingertips can be hidden, so three of four is enough.
        let seen = reach.compactMap { $0 }
        if seen.count >= 3, let straightest = seen.max(), let gap = tipToKnuckle(aspect: aspect),
           Self.isFist(straightest: straightest, tipToKnuckle: gap) { return .fist }
        return .other
    }

    /// Limits sit midway between a measured fist and a measured relaxed hand.
    static func isFist(straightest: CGFloat, tipToKnuckle: CGFloat) -> Bool {
        straightest < 0.84 && tipToKnuckle < 0.41
    }

    /// Average distance from fingertip to its own knuckle, in palm lengths.
    func tipToKnuckle(aspect: CGFloat) -> CGFloat? {
        guard let palm = palmSize(aspect: aspect), palm > 0 else { return nil }
        let pairs: [(Joint, Joint)] = [(.indexTip, .indexMCP), (.middleTip, .middleMCP), (.ringTip, .ringMCP), (.littleTip, .littleMCP)]
        let gaps = pairs.compactMap { tip, knuckle -> CGFloat? in
            guard let t = at(tip, aspect), let k = at(knuckle, aspect) else { return nil }
            return t.distance(to: k) / palm
        }
        return gaps.isEmpty ? nil : gaps.reduce(0, +) / CGFloat(gaps.count)
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}
