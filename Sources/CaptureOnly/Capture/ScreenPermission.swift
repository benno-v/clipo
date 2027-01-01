import AppKit
import CoreGraphics

/// Checks and requests the macOS "Screen Recording" permission.
enum ScreenPermission {
    /// True if the app is already allowed to record the screen. Never shows a prompt.
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Asks macOS for permission. The first time, macOS shows its own prompt.
    /// macOS usually only applies a new "allow" after the app is quit and reopened,
    /// so this often returns false even when the user just said yes.
    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Opens System Settings at Privacy & Security > Screen Recording.
    @MainActor
    static func openSystemSettings() {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    /// How to turn it on, one step at a time.
    static let steps = [
        "Press Ask for permission. macOS shows a question: choose Open System Settings.",
        "Turn on \(Brand.name) in the list. If it isn't there, press + and pick it.",
        "Say yes when macOS offers to quit and reopen the app. If it doesn't, press Command and Q, then open it again.",
    ]

    /// macOS ties the permission to the signature of an app. So the switch of a version that was signed in another
    /// way stays on without counting for this one, and turning it off and on again doesn't help.
    static let switchIsOnAlready = """
        Is the switch on already, and does \(Brand.name) keep asking? Then it belongs to an earlier \(Brand.name). Click \(Brand.name) in \
        the list, press −, then press + and pick \(Brand.name) again.
        """
}
