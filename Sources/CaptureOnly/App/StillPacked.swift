import AppKit

/// Somebody can open the app in the window that it came in, before it is in Applications. That copy is only there until the
/// window closes, and macOS can't quit and reopen it for a permission. So it says what to do first, and closes.
@MainActor
enum StillPacked {
    /// The window it comes in is read-only. So is the temporary place where macOS puts an app that you open straight from a download.
    nonisolated static func isTemporary(_ app: URL) -> Bool {
        var place = statfs()
        return statfs(app.path, &place) == 0 && place.f_flags & UInt32(MNT_RDONLY) != 0
    }

    static func sayWhatToDo() {
        let alert = NSAlert()
        alert.messageText = "Put \(Brand.name) in Applications first"
        alert.informativeText = """
            This copy is still in the window or the folder that it came in. In Finder, drag the \(Brand.name) icon onto Applications. \
            Then open Applications, and open \(Brand.name) there.
            """
        alert.addButton(withTitle: "OK")
        alert.runModal()
        NSApp.terminate(nil)
    }
}
