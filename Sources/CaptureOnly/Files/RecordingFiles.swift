import Foundation

/// Keeps recordings private:
/// - Every folder the app makes is owner-only (0700): other user accounts on this Mac cannot list or
///   open it. A folder that you made is never given other permissions.
/// - Every file the app writes is owner-only (0600) once written.
/// - Recordings are written under a temporary "<name>.partial.mov" (webcam:
///   "<name>.webcam.partial.mov", separate microphone file: "<name>.mic.partial.m4a") name and
///   renamed when they are complete. After a crash, what still opens is kept (see `Rescue`) and the
///   rest of the recording goes to the Bin.
/// - Nothing here ever deletes or rewrites a finished recording or its sidecar files
///   (including `.ssproject.json` files made by older versions). What you throw away yourself goes
///   to the Bin (see `Project`).
/// - Half-made copies and half-made finished videos are deleted, because they can be made again. They
///   have a hidden name that only the app uses (`Project.hidden`). So are the work folders of exports
///   in versions before the app was renamed.
/// - The folder the app used before it was renamed (in ~/Movies, under the old name) is never
///   opened, moved, changed or cleaned: older recordings stay exactly where they are.
enum RecordingFiles {
    static let folderPermissions: Int16 = 0o700
    static let filePermissions: Int16 = 0o600

    /// The real Movies folder in your home folder, also when the app runs in the App Sandbox. Inside
    /// the sandbox, macOS would otherwise hand out the app's private container
    /// (~/Library/Containers/…/Data/Movies). The sandbox lets the app into the real Movies folder
    /// through the `com.apple.security.assets.movies.read-write` entitlement, and nowhere else in
    /// your home folder, except in a folder that you pick yourself (see `WorkFolder`).
    static var movies: URL { realHomeDirectory.appendingPathComponent("Movies", isDirectory: true) }

    /// ~/Movies/CaptureOnly, where recordings went before there were projects.
    static var earlierFolder: URL { movies.appendingPathComponent("CaptureOnly", isDirectory: true) }

    /// The user's real home folder, read from the user account itself.
    /// Unlike `NSHomeDirectory()`, this is never the sandbox container.
    static var realHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            let path = String(cString: dir)
            if path.hasPrefix("/"), !path.contains("/Library/Containers/") {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Like `prepareFolder`, but refuses a folder that is a symbolic link: new recordings would then
    /// be written wherever the link points, which may not be private.
    @discardableResult
    static func prepareRecordingsFolder(at folder: URL) throws -> URL {
        if isSymbolicLink(folder) { throw FolderIsLink(path: folder.path) }
        return try prepareFolder(at: folder)
    }

    struct FolderIsLink: LocalizedError {
        let path: String
        var errorDescription: String? {
            "The folder \(path) is a link to another place, so nothing was saved there. Replace the link with a normal folder and try again."
        }
    }

    /// Creates `folder` with owner-only permissions, or tightens it to owner-only if it exists.
    /// A symbolic link is left alone, so the folder it points to (possibly shared) is not changed.
    @discardableResult
    static func prepareFolder(at folder: URL) throws -> URL {
        let fileManager = FileManager.default
        if let type = (try? fileManager.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType {
            if type == .typeDirectory { try setPermissions(folderPermissions, of: folder) }
            return folder
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: folderPermissions])
        // The umask can strip bits at creation; set them exactly.
        try setPermissions(folderPermissions, of: folder)
        return folder
    }

    /// Makes a file owner-only (0600).
    static func protectFile(at url: URL) throws { try setPermissions(filePermissions, of: url) }

    /// Some USB and network drives have no permissions at all. Before you choose such a drive the app
    /// tells you that others can open what is on it (see `WorkFolder`), so here it is no reason to stop.
    private static func setPermissions(_ permissions: Int16, of url: URL) throws {
        do {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        } catch where !hasPermissions(url) {}
    }

    private static func hasPermissions(_ url: URL) -> Bool {
        let drive = try? url.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey, .volumeIsLocalKey])
        return drive?.volumeSupportsAccessPermissions ?? true && drive?.volumeIsLocal ?? true
    }

    /// True if `url` is inside `folder` (at any depth), after resolving symbolic links.
    static func isInside(_ url: URL, folder: URL) -> Bool {
        let file = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return file.count > base.count && Array(file.prefix(base.count)) == base
    }

    // MARK: - Links and safe writes

    /// True if a symbolic link sits at `url` (the link itself is checked; it is not followed).
    static func isSymbolicLink(_ url: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == .typeSymbolicLink
    }

    /// True if `a` and `b` are the same file on disk: the same path after resolving links, or
    /// (when both exist) the very same file under another spelling, such as a different
    /// upper/lower case on a case-insensitive disk, or a hard link.
    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath() {
            return true
        }
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let idA = (try? a.resourceValues(forKeys: key))?.fileResourceIdentifier,
              let idB = (try? b.resourceValues(forKeys: key))?.fileResourceIdentifier else { return false }
        return idA.isEqual(idB)
    }

    /// The app refuses to write through a link: it could point anywhere.
    struct LinkRefused: LocalizedError {
        let fileName: String
        var errorDescription: String? {
            "\(fileName) is a link to another place, so it was not changed."
        }
    }

    /// Gives a finished file its final name, owner-only. Refuses (and never follows) a symbolic
    /// link at the final name, which could point anywhere. An existing file at the final name is
    /// never replaced (the move fails instead), unless there is a Bin for it to go to first. When
    /// anything goes wrong the unfinished file stays, because it can be a whole recording.
    static func finalizePartial(_ partialURL: URL, to url: URL, old bin: Bin? = nil) throws {
        if isSymbolicLink(url) { throw LinkRefused(fileName: url.lastPathComponent) }
        if isSymbolicLink(partialURL) { throw LinkRefused(fileName: partialURL.lastPathComponent) }
        // It is in a folder that only you can open, so this is no reason to stop.
        try? protectFile(at: partialURL)
        if let bin, FileManager.default.fileExists(atPath: url.path) { try bin.put(url) }
        try FileManager.default.moveItem(at: partialURL, to: url)
    }

    /// Writes one of the app's small files (project, cursor log, webcam timing): all at once
    /// (a crash never leaves half a file), never through a symbolic link, and owner-only.
    static func writeSafely(_ data: Data, to url: URL) throws {
        if isSymbolicLink(url) { throw LinkRefused(fileName: url.lastPathComponent) }
        try data.write(to: url, options: .atomic)
        // What you just made is worth more than its permissions, so this never stops a save.
        try? protectFile(at: url)
    }

    // MARK: - Partial recordings

    /// "…/Recording X.mov" → "…/Recording X.partial.mov" (same folder).
    static func partialURL(for finalURL: URL) -> URL {
        let finalURL = finalURL.standardizedFileURL
        let base = finalURL.deletingPathExtension().lastPathComponent
        let ext = finalURL.pathExtension.isEmpty ? "mov" : finalURL.pathExtension
        return finalURL.deletingLastPathComponent().appendingPathComponent("\(base).partial.\(ext)")
    }

    /// True for an unfinished recording: a screen or webcam video ("… .partial.mov") or a
    /// separate microphone file ("… .mic.partial.m4a"). Also for a video that a version before 2.4
    /// didn't finish ("… .partial.mp4").
    static func isPartialFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".partial.mov") || name.hasSuffix(".partial.m4a") || name.hasSuffix(".partial.mp4")
    }

    /// A companion file next to a video: "…/Recording X.mov" + ".mic.json" → "…/Recording X.mic.json".
    /// Normalised first, so a path ending in "." or ".." cannot put the file somewhere else.
    static func companionURL(forVideo videoURL: URL, suffix: String) -> URL {
        let videoURL = videoURL.standardizedFileURL
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + suffix)
    }

    /// Unfinished files ("*.partial.mov", "*.partial.m4a", "*.partial.mp4") directly inside `folder`.
    static func partials(in folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map(folder.appendingPathComponent(_:)).filter(isPartialFile)
    }

    // MARK: - Export work folders left by older versions

    /// The Directing room exports straight into your project. Versions before the app was
    /// renamed used temporary folders instead, and a crash during one
    /// of their exports could leave a temporary copy of a recording in the temporary folder.
    /// These are still cleaned up at launch, for privacy.
    ///
    /// HISTORICAL NAME: the exporter only existed while the app was still called
    /// "ScreenStudioLite", so its leftovers carry that old name. This app never
    /// makes these folders; it only cleans up what an older version may have left behind.
    static let legacyAppName = "ScreenStudioLite"
    /// Name prefix of the old exporter's own temporary folder.
    static let exportWorkFolderPrefix = "\(legacyAppName)-export-"

    /// True for a temporary export folder left behind by an older version: its own fallback
    /// folder, or a system "item replacement" folder made for it. Also for a question to Claude, with
    /// your words in it, that was still waiting for its answer when the app stopped.
    static func isLeftoverExportFolder(name: String, appName: String = legacyAppName) -> Bool {
        name.hasPrefix(exportWorkFolderPrefix)
            || name.hasPrefix(ClaudeConnector.deskPrefix)
            || name.hasPrefix("NSIRD_\(appName)_")
            || name.hasPrefix("(A Document Being Saved By \(appName)")
    }

    /// Where export work folders can be left: the temporary folder and its "TemporaryItems"
    /// folder (where macOS puts "item replacement" folders for the startup disk).
    static func exportWorkFolderLocations(temporaryFolder: URL) -> [URL] {
        [temporaryFolder, temporaryFolder.appendingPathComponent("TemporaryItems", isDirectory: true)]
    }

    /// Deletes leftover export work folders directly inside each of `folders`. A folder that
    /// cannot be read is skipped.
    @discardableResult
    static func removeLeftoverExportFolders(in folders: [URL]) -> [URL] {
        let fileManager = FileManager.default
        var removed: [URL] = []
        for folder in folders {
            let items = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for item in items where isLeftoverExportFolder(name: item.lastPathComponent) {
                if (try? fileManager.removeItem(at: item)) != nil { removed.append(item) }
            }
        }
        return removed
    }

    /// Run once when the app starts, for the folder from before there were projects (`Project.tidy`
    /// does the same for projects): tighten it (if it exists), put unfinished recordings in the Bin
    /// and delete export work folders left by older versions. Never creates the folder. Finished
    /// recordings and their sidecars (.cursor.json, .webcam.json, .webcam.mov, .mic.m4a, .mic.json,
    /// .ssproject.json) and the copies in "Your files" are never touched. Only the app's own folder
    /// is looked at, never the folder of the app's old name.
    /// A folder that is a symbolic link is left completely alone (nothing goes away wherever it
    /// points).
    static func cleanUpAtLaunch(folder: URL = earlierFolder,
                                temporaryFolder: URL = FileManager.default.temporaryDirectory, bin: Bin) {
        if !isSymbolicLink(folder), FileManager.default.fileExists(atPath: folder.path) {
            _ = try? prepareFolder(at: folder)
            for partial in partials(in: folder) { try? bin.put(partial) }
            Project.earlier(in: folder).removeHalfMade()
        }
        removeLeftoverExportFolders(in: exportWorkFolderLocations(temporaryFolder: temporaryFolder))
    }
}

// MARK: - Size limits for JSON files

/// Refuses JSON files that are too big to be real (a damaged or planted file), so opening one
/// cannot use up all memory. Callers fall back to safe defaults with a plain message.
enum JSONFileLimit {
    static let cursorLogBytes = 50 * 1024 * 1024
    static let smallFileBytes = 5 * 1024 * 1024
    /// Every cut of a long recording is kept, so this file can grow.
    static let directingBytes = 50 * 1024 * 1024

    struct TooLarge: LocalizedError {
        let fileName: String
        let limit: Int
        var errorDescription: String? {
            "\(fileName) is larger than \(limit / (1024 * 1024)) MB, which is far too big to be right, so it was not opened."
        }
    }

    struct NotAFile: LocalizedError {
        let fileName: String
        var errorDescription: String? { "\(fileName) is not a normal file, so it was not opened." }
    }

    /// Reads at most `limit` bytes; throws `TooLarge` if the file is bigger.
    /// A symbolic link is refused (`NotAFile`): it could point outside the recording's folder.
    static func read(_ url: URL, limit: Int) throws -> Data {
        if RecordingFiles.isSymbolicLink(url) { throw NotAFile(fileName: url.lastPathComponent) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw NotAFile(fileName: url.lastPathComponent) }
        if let size = values.fileSize, size > limit {
            throw TooLarge(fileName: url.lastPathComponent, limit: limit)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw TooLarge(fileName: url.lastPathComponent, limit: limit) }
        return data
    }
}
