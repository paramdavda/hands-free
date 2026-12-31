import CoreGraphics
import Foundation

/// Guided comparison of a relaxed hand and a fist. Keeps a few ratios per frame, only in memory.
struct FingerTest {
    enum Phase: Equatable { case ready, relaxed, change, fist, done }

    struct Sample {
        var averageReach: CGFloat  // fingertip reach, averaged over the fingers seen
        var straightest: CGFloat   // reach of the least curled finger
        var tipToKnuckle: CGFloat  // average, in palm lengths
        var tipsSeen: Int
        var readsAsFist: Bool

        init?(_ hand: Hand, aspect: CGFloat) {
            let reach = hand.reaches(aspect: aspect).compactMap { $0 }
            guard let gap = hand.tipToKnuckle(aspect: aspect), !reach.isEmpty else { return nil }
            averageReach = reach.reduce(0, +) / CGFloat(reach.count)
            straightest = reach.max()!
            tipToKnuckle = gap
            tipsSeen = reach.count
            readsAsFist = hand.pose(aspect: aspect) == .fist
        }
    }

    /// Phase and when it ends, in seconds from the start.
    static let schedule: [(Phase, Double)] = [(.ready, 5), (.relaxed, 13), (.change, 16), (.fist, 24)]
    let start: TimeInterval
    private(set) var phase = Phase.ready
    private(set) var secondsLeft = 5
    private var samples: [Phase: [Sample?]] = [.relaxed: [], .fist: []] // nil: no readable hand in that frame

    init(start: TimeInterval) { self.start = start }

    mutating func step(_ frame: TrackedFrame) {
        guard phase != .done else { return }
        let elapsed = frame.time - start
        guard let (now, end) = Self.schedule.first(where: { elapsed < $0.1 }) else { phase = .done; return }
        phase = now
        secondsLeft = Int((end - elapsed).rounded(.up))
        guard now == .relaxed || now == .fist else { return }
        let size = { (h: Hand) in h.palmSize(aspect: frame.aspect) ?? 0 }
        let closest = frame.hands.max { size($0) < size($1) }
        samples[now]!.append(closest.flatMap { Sample($0, aspect: frame.aspect) })
    }

    var title: String {
        switch phase {
        case .ready: return "Get ready: relaxed hand (\(secondsLeft))"
        case .relaxed: return "Relaxed: move as if scrolling (\(secondsLeft))"
        case .change: return "Now make a fist (\(secondsLeft))"
        case .fist: return "Keep your fist up (\(secondsLeft))"
        case .done: return "Done: see Copy in the Tuning menu"
        }
    }

    var detail: String {
        guard phase == .done else { return "Face the camera, hand at chest height" }
        return "Relaxed read as fist: \(fistPercent(.relaxed))\nFist read as fist: \(fistPercent(.fist))"
    }

    private func fistPercent(_ p: Phase) -> String {
        let seen = samples[p]!.compactMap { $0 }
        return seen.isEmpty ? "no hand seen" : "\(seen.filter(\.readsAsFist).count * 100 / seen.count)%"
    }

    /// Low / middle / high are the 5th, 50th and 95th percentiles.
    var report: String {
        var lines = ["Finger test (low / middle / high)"]
        for (name, p) in [("Relaxed", Phase.relaxed), ("Fist", .fist)] {
            let all = samples[p]!, seen = all.compactMap { $0 }
            guard !seen.isEmpty else { lines.append("\(name): no hand seen in \(all.count) frames"); continue }
            func spread(_ value: (Sample) -> CGFloat) -> String {
                let v = seen.map(value).sorted()
                return [0.05, 0.5, 0.95].map { String(format: "%.2f", v[Int((Double(v.count - 1) * $0).rounded())]) }.joined(separator: " / ")
            }
            lines.append("\(name): hand seen in \(seen.count) of \(all.count) frames, read as fist \(fistPercent(p))")
            lines.append("  average reach \(spread(\.averageReach))")
            lines.append("  straightest finger \(spread(\.straightest))")
            lines.append("  tip to knuckle \(spread(\.tipToKnuckle))")
            lines.append("  fingertips seen \(spread { CGFloat($0.tipsSeen) })")
        }
        return lines.joined(separator: "\n")
    }
}
