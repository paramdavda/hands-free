import AppKit

/// Draws hand points on a blank background. It is never given a camera image.
final class IndicatorView: NSView {
    static let size = NSSize(width: 256, height: 206)
    private static let drawing = NSRect(x: 0, y: 62, width: 256, height: 144) // 16:9, like the camera

    var hands: [Hand] = [] { didSet { needsDisplay = true } }
    var title = "" { didSet { needsDisplay = true } }
    var detail = "" { didSet { needsDisplay = true } }
    var active = false { didSet { needsDisplay = true } }
    var controllingHand: Int? { didSet { needsDisplay = true } }
    var wakeProgress = 0.0 { didSet { needsDisplay = true } }

    /// Mirrored, so moving your hand right moves the dots right.
    static func place(_ p: CGPoint, in r: NSRect) -> CGPoint {
        CGPoint(x: r.minX + (1 - p.x) * r.width, y: r.minY + p.y * r.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        if active {
            NSColor.systemBlue.setStroke()
            let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
            edge.lineWidth = 4
            edge.stroke()
        }
        for (i, hand) in hands.enumerated() {
            let color: NSColor = active ? (i == controllingHand ? .systemBlue : .systemGray)
                : hand.isUsable ? .systemGreen : .systemOrange
            color.withAlphaComponent(0.55).setStroke()
            for finger in Hand.fingers {
                let line = NSBezierPath()
                line.lineWidth = 2
                for p in finger.compactMap({ hand.points[$0] }).map({ Self.place($0, in: Self.drawing) }) {
                    line.isEmpty ? line.move(to: p) : line.line(to: p)
                }
                line.stroke()
            }
            color.setFill()
            for p in hand.points.values.map({ Self.place($0, in: Self.drawing) }) {
                NSBezierPath(ovalIn: NSRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)).fill()
            }
        }
        NSColor(white: 1, alpha: 0.15).setFill()
        NSRect(x: 12, y: 61, width: bounds.width - 24, height: 1).fill()
        NSColor.systemBlue.setFill()
        NSRect(x: 12, y: 60, width: (bounds.width - 24) * wakeProgress, height: 3).fill()
        title.draw(at: NSPoint(x: 12, y: 40), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        detail.draw(in: NSRect(x: 12, y: 4, width: bounds.width - 24, height: 34), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.75)])
    }
}

/// Floats above other windows without ever taking keyboard focus.
final class IndicatorPanel: NSPanel {
    let view = IndicatorView(frame: NSRect(origin: .zero, size: IndicatorView.size))

    init() {
        super.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        contentView = view
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Top right of the MacBook's own display, where the camera is.
    func show() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let builtIn = NSScreen.screens.first {
            ($0.deviceDescription[key] as? CGDirectDisplayID).map { CGDisplayIsBuiltin($0) != 0 } ?? false
        }
        if !isVisible, let area = (builtIn ?? NSScreen.main)?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.maxX - frame.width - 16, y: area.maxY - frame.height - 16))
        }
        orderFrontRegardless()
    }
}
