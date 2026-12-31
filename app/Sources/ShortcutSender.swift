import AppKit

/// The only code that presses keys. It can send what is listed in `Shortcut` and nothing else.
final class ShortcutSender: ShortcutOutput {
    /// Command-[ goes back in these apps, but changes text in others, such as code editors.
    static let backAndForwardApps: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox", "com.brave.Browser",
        "com.microsoft.edgemac", "com.apple.finder", "com.apple.Preview",
    ]

    private static func key(for shortcut: Shortcut) -> CGKeyCode { // positions on a US-style keyboard
        switch shortcut {
        case .back: return 33        // [
        case .forward: return 30     // ]
        case .zoomIn: return 24      // =
        case .zoomOut: return 27     // -
        case .nextWindow, .previousWindow: return 50 // `, the key with ~
        case .openSwitcher, .nextApp, .previousApp: return 48 // Tab
        case .chooseApp, .closeSwitcher: return escape
        }
    }

    static func isSafe(_ shortcut: Shortcut, in app: String?) -> Bool {
        shortcut != .back && shortcut != .forward || app.map(backAndForwardApps.contains) ?? false
    }

    private let post: (CGKeyCode, Bool, CGEventFlags) -> Void
    private var holdingCommand = false
    private static let command: CGKeyCode = 55, escape: CGKeyCode = 53

    init(post: @escaping (CGKeyCode, Bool, CGEventFlags) -> Void = ShortcutSender.postKey) { self.post = post }
    deinit { release() }

    func send(_ shortcut: Shortcut) -> Bool {
        switch shortcut {
        case .openSwitcher:
            guard !holdingCommand else { return false }
            holdingCommand = true
            post(Self.command, true, .maskCommand)
            tap(Self.key(for: shortcut), .maskCommand)
        case .nextApp, .previousApp:
            guard holdingCommand else { return false }
            tap(Self.key(for: shortcut), shortcut == .nextApp ? .maskCommand : [.maskCommand, .maskShift])
        case .chooseApp:
            release() // letting go of Command is what switches
        case .closeSwitcher:
            guard holdingCommand else { return false }
            tap(Self.escape, .maskCommand)
            release()
        case .back, .forward, .zoomIn, .zoomOut, .nextWindow, .previousWindow:
            guard !holdingCommand, Self.isSafe(shortcut, in: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) else { return false }
            post(Self.command, true, .maskCommand)
            tap(Self.key(for: shortcut), shortcut == .previousWindow ? [.maskCommand, .maskShift] : .maskCommand)
            post(Self.command, false, [])
        }
        return true
    }

    private func release() {
        guard holdingCommand else { return }
        holdingCommand = false
        post(Self.command, false, [])
    }

    private func tap(_ key: CGKeyCode, _ flags: CGEventFlags) {
        post(key, true, flags)
        post(key, false, flags)
    }

    private static func postKey(_ key: CGKeyCode, down: Bool, flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }
}
