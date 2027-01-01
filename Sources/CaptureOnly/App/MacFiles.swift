import AppKit

/// What only macOS can do. The code that needs it takes it as a value, so tests can bring their own.

extension Bin {
    /// The real one. A drive without a Bin says so, and then nothing is deleted.
    static let mac = Bin { item in
        do {
            try FileManager.default.trashItem(at: item, resultingItemURL: nil)
        } catch {
            throw Project.Refused(why: "“\(item.lastPathComponent)” couldn't go to the Bin, so nothing was deleted. \(error.localizedDescription)")
        }
    }
}

extension WorkFolder.Bookmarks {
    static let mac = WorkFolder.Bookmarks(
        make: { try $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) },
        find: { data in
            var isOld = false
            // Never asks for a password and never connects to a drive by itself.
            let folder = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &isOld)
            return (folder, isOld)
        })
}

extension ClaudeLink.Mac {
    static let real = ClaudeLink.Mac(
        claudeApp: { NSWorkspace.shared.urlForApplication(toOpen: Links.newChat("", inApp: true)) },
        open: { NSWorkspace.shared.open($0) },
        openFile: { file, app in NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) },
        copy: { text in
            // Stays on this Mac. macOS would otherwise share it with your iPhone and your other Macs. The second type asks
            // apps that keep a list of what you copy to leave it out (nspasteboard.org).
            NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
            NSPasteboard.general.setString(text, forType: .string)
            NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        },
        copied: { NSPasteboard.general.string(forType: .string) },
        call: { NSApp.requestUserAttention(.informationalRequest) })
}
