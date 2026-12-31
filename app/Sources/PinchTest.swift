import CoreGraphics
import Foundation

/// Records zooming and then window switching, both with a pinch, to see how far each drifts the other way.
struct PinchTest: MotionRecorder {
    enum Phase: String { case ready, zoom = "Zoom", rest, sideways = "Sideways", done }
    static let schedule: [(Phase, Double)] = [(.ready, 5), (.zoom, 13), (.rest, 17), (.sideways, 25)]
    static let recorded: [Phase] = [.zoom, .sideways]

    let start: TimeInterval
    private(set) var phase = Phase.ready
    private(set) var secondsLeft = 5
    private var rows: [Phase: [String]] = [:]

    init(start: TimeInterval) { self.start = start }
    var isDone: Bool { phase == .done }

    mutating func step(_ frame: TrackedFrame) {
        guard phase != .done else { return }
        let elapsed = frame.time - start
        guard let (now, end) = Self.schedule.first(where: { elapsed < $0.1 }) else { phase = .done; return }
        phase = now
        secondsLeft = Int((end - elapsed).rounded(.up))
        guard Self.recorded.contains(now) else { return }
        rows[now, default: []].append(Self.row(frame))
    }

    static func row(_ frame: TrackedFrame) -> String {
        guard let hand = frame.hands.max(by: { $0.points.count < $1.points.count }) else { return "-" }
        let n = { (v: CGFloat?) in v.map { String(Int(($0 * 1000).rounded())) } ?? "?" }
        let xy = { (j: Joint) in [n(hand.points[j].map { $0.x * frame.aspect }), n(hand.points[j]?.y)] }
        let reach = hand.reaches(aspect: frame.aspect).map { $0.map { String(Int(($0 * 100).rounded())) } ?? "?" }
        return (xy(.wrist) + xy(.thumbTip) + xy(.indexTip) + [n(hand.palmSize(aspect: frame.aspect))] + reach).joined(separator: ",")
    }

    var title: String {
        switch phase {
        case .ready: return "Get ready: pinch (\(secondsLeft))"
        case .zoom: return "Zoom IN and OUT, as usual (\(secondsLeft))"
        case .rest: return "Pause. Next: pinch, move sideways (\(secondsLeft))"
        case .sideways: return "Pinch: RIGHT and LEFT, repeat (\(secondsLeft))"
        case .done: return "Done: see Copy in the Tuning menu"
        }
    }

    var detail: String { isDone ? "Numbers only, for tuning the limits" : "Let go and pinch again between moves.\nNothing will change during this test" }

    var report: String {
        (["Pinch test. Per frame: wrist x, y, thumb tip x, y, index tip x, y, palm length (1/1000 of height), reach x4 (%)"]
            + Self.recorded.map { "\($0.rawValue): " + (rows[$0] ?? []).joined(separator: " ") }).joined(separator: "\n")
    }
}
