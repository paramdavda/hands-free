import CoreGraphics
import Vision

// Poses, on made-up hands. curl: 0 straight, 1 closed.
func madeUp(curl: [CGFloat] = [0, 0, 0, 0], x: CGFloat = 0.5, y: CGFloat = 0.4, palm: CGFloat = 0.13,
            tilt: CGFloat = 0, width: CGFloat = 1, thumbOut: Bool = true, hideTips: Int = 0, tipLift: CGFloat = 0, pinch: Bool = false, noise: CGFloat = 0) -> Hand {
    let aspect: CGFloat = 16 / 9
    var p: [Joint: CGPoint] = [:]
    func put(_ j: Joint, _ px: CGFloat, _ py: CGFloat) { // palm lengths, wrist at the origin
        let a = px * width * palm, b = py * palm
        let n = { CGFloat.random(in: -1...1) * noise * palm }
        p[j] = CGPoint(x: x + (a * cos(tilt) - b * sin(tilt) + n()) / aspect, y: y + a * sin(tilt) + b * cos(tilt) + n())
    }
    put(.wrist, 0, 0)
    let names: [[Joint]] = [[.indexMCP, .indexPIP, .indexDIP, .indexTip], [.middleMCP, .middlePIP, .middleDIP, .middleTip],
                            [.ringMCP, .ringPIP, .ringDIP, .ringTip], [.littleMCP, .littlePIP, .littleDIP, .littleTip]]
    for (i, n) in names.enumerated() {
        let fx = 0.35 - 0.25 * CGFloat(i) + (i == 1 ? -0.1 : 0), base: CGFloat = [0.97, 1, 0.93, 0.83][i], len: CGFloat = [0.9, 1, 0.92, 0.72][i]
        let c = curl[i]
        put(n[0], fx, base)
        put(n[1], fx, base + len * (0.45 - 0.25 * c))
        put(n[2], fx, base + len * (0.75 - 0.75 * c))
        put(n[3], fx, base + len * (1 - 1.35 * c))
    }
    p[.indexTip]!.y += tipLift * palm
    for (i, j) in [Joint.thumbCMC, .thumbMP, .thumbIP, .thumbTip].enumerated() {
        let f = CGFloat(i + 1) / 4
        put(j, (thumbOut ? 0.95 : 0.3) * f, (thumbOut ? 0.75 : 0.85) * f)
    }
    if pinch { put(.indexTip, 0.62, 1.1); put(.thumbTip, 0.68, 1.02) }
    for j in [Joint.littleTip, .ringTip].prefix(hideTips) { p[j] = nil }
    return Hand(points: p)
}
