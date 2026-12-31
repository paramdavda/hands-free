import CoreGraphics
import Foundation

/// Records how the index finger moves while scrolling in the air. Heights only, only in memory.
struct MotionTest: MotionRecorder {
    enum Phase: String { case ready, down = "Down the page", rest, up = "Up the page", rest2, still = "Still", done }
    static let schedule: [(Phase, Double)] = [(.ready, 5), (.down, 13), (.rest, 16), (.up, 24), (.rest2, 26), (.still, 30)]
    static let recorded: [Phase] = [.down, .up, .still]

    let start: TimeInterval
    private(set) var phase = Phase.ready
    private(set) var secondsLeft = 5
    private var rows: [Phase: [String]] = [:]
    private var scale: (wrist: CGFloat, palm: CGFloat)?

    init(start: TimeInterval) { self.start = start }
    var isDone: Bool { phase == .done }

    mutating func step(_ frame: TrackedFrame) {
        guard phase != .done else { return }
        let elapsed = frame.time - start
        guard let (now, end) = Self.schedule.first(where: { elapsed < $0.1 }) else { phase = .done; return }
        phase = now
        secondsLeft = Int((end - elapsed).rounded(.up))
        guard Self.recorded.contains(now) else { return }
        let size = { (h: Hand) in h.palmSize(aspect: frame.aspect) ?? 0 }
        guard let hand = frame.hands.max(by: { size($0) < size($1) }), size(hand) > 0,
              let tip = hand.points[.indexTip], let knuckle = hand.points[.indexMCP], let wrist = hand.points[.wrist] else {
            rows[now, default: []].append("-")
            return
        }
        if scale == nil { scale = (wrist.y, size(hand)) }
        let s = scale!
        let h = { (y: CGFloat) in Int(((y - s.wrist) / s.palm * 100).rounded()) }
        let reach = hand.reaches(aspect: frame.aspect).map { $0.map { String(Int(($0 * 100).rounded())) } ?? "?" }
        rows[now, default: []].append("\(h(tip.y)),\(h(knuckle.y)),\(h(wrist.y)),\(reach[0]),\(reach[1]),\(reach[2])")
    }

    var title: String {
        switch phase {
        case .ready: return "Get ready: point your finger (\(secondsLeft))"
        case .down: return "Scroll DOWN the page (\(secondsLeft))"
        case .rest: return "Pause. Next: UP the page (\(secondsLeft))"
        case .up: return "Scroll UP the page (\(secondsLeft))"
        case .rest2: return "Next: point and hold still (\(secondsLeft))"
        case .still: return "Point and hold still (\(secondsLeft))"
        case .done: return "Done: see Copy in the Tuning menu"
        }
    }

    var detail: String {
        phase == .done ? "Numbers only, for tuning the limits" : "Several strokes, as on a trackpad.\nThe page won't move during this test"
    }

    var report: String {
        (["Motion test. Per frame: tip, knuckle, wrist height (% of palm), reach of index, middle, ring (%)"]
            + Self.recorded.map { p in
                let r = rows[p] ?? []
                let length = Self.schedule[Self.schedule.firstIndex { $0.0 == p }!].1 - Self.schedule[Self.schedule.firstIndex { $0.0 == p }! - 1].1
                return String(format: "%@ (%.0f fps): ", p.rawValue, Double(r.count) / length) + r.joined(separator: " ")
            }).joined(separator: "\n")
    }
}
