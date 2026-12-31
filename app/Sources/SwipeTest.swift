import CoreGraphics
import Foundation

/// A guided recording of a movement. Numbers only, only in memory.
protocol MotionRecorder {
    var isDone: Bool { get }
    var title: String { get }
    var detail: String { get }
    var report: String { get }
    mutating func step(_ frame: TrackedFrame)
}

/// Records swipes with the hand held sideways.
struct SwipeTest: MotionRecorder {
    enum Phase: String { case ready, left = "Left", rest, right = "Right", rest2, still = "Still", done }
    static let schedule: [(Phase, Double)] = [(.ready, 5), (.left, 13), (.rest, 16), (.right, 24), (.rest2, 27), (.still, 31)]
    static let recorded: [Phase] = [.left, .right, .still]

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
        let c = hand.palmCentre(aspect: frame.aspect), palm = hand.palmSize(aspect: frame.aspect), tip = hand.points[.middleTip]
        let reach = hand.reaches(aspect: frame.aspect).map { $0.map { String(Int(($0 * 100).rounded())) } ?? "?" }
        let pose: String
        switch hand.pose(aspect: frame.aspect) { case .openPalm: pose = "p"; case .fist: pose = "f"; case .other: pose = "o" }
        return ([n(c?.x), n(c?.y), n(tip.map { $0.x * frame.aspect }), n(tip?.y), n(palm),
                 hand.knuckleWidth(aspect: frame.aspect).map { String(Int(($0 * 100).rounded())) } ?? "?"] + reach + [pose]).joined(separator: ",")
    }

    var title: String {
        switch phase {
        case .ready: return "Get ready: hand sideways (\(secondsLeft))"
        case .left: return "Swipe LEFT, several times (\(secondsLeft))"
        case .rest: return "Pause. Next: swipe RIGHT (\(secondsLeft))"
        case .right: return "Swipe RIGHT, several times (\(secondsLeft))"
        case .rest2: return "Next: sideways, hold still (\(secondsLeft))"
        case .still: return "Sideways, hold still (\(secondsLeft))"
        case .done: return "Done: see Copy in the Tuning menu"
        }
    }

    var detail: String { isDone ? "Numbers only, for tuning the limits" : "Small, comfortable swipes.\nPages won't change during this test" }

    var report: String {
        (["Swipe test. Per frame: palm x, y, middle tip x, y, palm length (1/1000 of height), knuckle width (% of palm), reach x4 (%), pose"]
            + Self.recorded.map { "\($0.rawValue): " + (rows[$0] ?? []).joined(separator: " ") }).joined(separator: "\n")
    }
}
