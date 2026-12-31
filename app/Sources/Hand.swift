import CoreGraphics
import Foundation
import Vision

typealias Joint = VNHumanHandPoseObservation.JointName

/// Points on one hand, normalised 0...1 with the origin at the bottom left of the camera image.
struct Hand {
    var points: [Joint: CGPoint]

    /// Enough of the 21 points were found to be useful for poses.
    var isUsable: Bool { points.count >= 15 }

    /// Wrist to middle knuckle, as a fraction of image height. Grows as the hand gets closer.
    func palmSize(aspect: CGFloat) -> CGFloat? {
        guard let a = points[.wrist], let b = points[.middleMCP] else { return nil }
        return hypot((a.x - b.x) * aspect, a.y - b.y)
    }

    static let fingers: [[Joint]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
    ]
}

/// What is kept from one camera frame. The image itself is never part of this.
struct TrackedFrame {
    var time: TimeInterval
    var hands: [Hand]
    var aspect: CGFloat
    var processingMs: Double
}

/// Summary of a stretch of frames, used to judge whether tracking is good enough.
struct TrackingSummary: Equatable {
    var percentTracked: Int
    var framesPerSecond: Double
    var longestGap: TimeInterval
    var medianPalm: Double
    var medianMs: Double

    init?(_ frames: [TrackedFrame]) {
        guard let first = frames.first, let last = frames.last, frames.count > 1, last.time > first.time else { return nil }
        let tracked = frames.filter { $0.hands.contains(where: \.isUsable) }
        percentTracked = Int((Double(tracked.count) / Double(frames.count) * 100).rounded())
        framesPerSecond = Double(frames.count - 1) / (last.time - first.time)
        var gap = 0.0, lastSeen = first.time
        for f in tracked { gap = max(gap, f.time - lastSeen); lastSeen = f.time }
        longestGap = max(gap, last.time - lastSeen)
        func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        medianPalm = median(tracked.compactMap { f in
            f.hands.first(where: \.isUsable)?.palmSize(aspect: f.aspect).map(Double.init)
        })
        medianMs = median(frames.map(\.processingMs))
    }

    var text: String {
        String(format: "Tracked %d%%, longest gap %.1f s\nPalm %.0f%% of height, %.0f fps, %.0f ms",
               percentTracked, longestGap, medianPalm * 100, framesPerSecond, medianMs)
    }
}
