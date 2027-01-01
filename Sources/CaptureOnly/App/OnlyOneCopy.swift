import AppKit

/// Only one copy of the app at a time. A second one would throw away the unfinished files of a
/// recording that the first one is still making. That is easy to do while an older copy, still
/// called Capture Only, is on the same Mac.
@MainActor
enum OnlyOneCopy {
    /// The same as in Info.plist. Written out, so it also works without a bundle (`swift run`).
    nonisolated static let bundleID = "com.benvermeulen.CaptureOnly"

    /// The other copy, if one is open. One that is just closing gets a few seconds for that, so
    /// "Quit and Reopen" from macOS works.
    static func other(patience: TimeInterval = 4) -> NSRunningApplication? {
        let end = Date().addingTimeInterval(patience)
        while let app = openNow() {
            if Date() >= end { return app }
            // macOS only updates its list while the main run loop turns.
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    private static func openNow() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
    }

    /// Says so in plain words, brings the other copy to the front and closes this one.
    static func makeWay(for other: NSRunningApplication) {
        let words = explanation(otherName: other.localizedName)
        let alert = NSAlert()
        alert.messageText = words.title
        alert.informativeText = words.text
        alert.addButton(withTitle: "Show me")
        alert.runModal()
        NSApp.yieldActivation(to: other)
        other.activate(options: [])
        NSApp.terminate(nil)
    }

    nonisolated static func explanation(otherName: String?) -> (title: String, text: String) {
        let name = otherName ?? Brand.name
        let oldName = name == Brand.name ? "" : "It is an older copy of \(Brand.name). "
        return ("\(name) is already open",
                oldName + "Two copies at once could spoil a recording, so this one closes now. When the other one isn't recording, press Command and Q there. Then open this one again.")
    }
}
