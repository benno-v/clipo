import Foundation

/// The folder that your projects are in: one in Movies, until you choose another. That can be any
/// folder, also on another drive. macOS only lets the app into it because you picked it, and a
/// bookmark makes that last. The app looks nowhere else.
@MainActor
final class WorkFolder {
    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    /// How macOS remembers that you let the app into a folder.
    struct Bookmarks: Sendable {
        var make: @Sendable (URL) throws -> Data
        var find: @Sendable (Data) throws -> (folder: URL, isOld: Bool)
    }

    private static let pathKey = "projects.folder", bookmarkKey = "projects.folder.bookmark"

    /// The one in Movies.
    let standard: URL
    private let defaults: UserDefaults
    private let bookmarks: Bookmarks
    private var isLetIn = false

    init(standard: URL = RecordingFiles.movies.appendingPathComponent(Brand.name), defaults: UserDefaults = .standard, bookmarks: Bookmarks = .mac) {
        self.standard = Project.plain(standard)
        self.defaults = defaults
        self.bookmarks = bookmarks
    }

    var url: URL { defaults.string(forKey: Self.pathKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? standard }
    var isStandard: Bool { url == standard }

    /// Lets the app into the folder. Throws when it isn't there, and never goes on in another one by
    /// itself: you would wonder where your projects are.
    func open() async throws {
        let folder = url
        if !isLetIn, let saved = defaults.data(forKey: Self.bookmarkKey), let found = try? bookmarks.find(saved),
           // A bookmark follows a folder, even into the Bin.
           Project.plain(found.folder) == folder {
            isLetIn = found.folder.startAccessingSecurityScopedResource()
            if found.isOld, let new = try? bookmarks.make(found.folder) { defaults.set(new, forKey: Self.bookmarkKey) }
        }
        guard !isStandard else { return }
        // Not on the main thread, because a drive on the network can take its time.
        guard await Task.detached(operation: { Self.canSave(in: folder) }).value else {
            // When the drive is back, macOS wants to see the bookmark again.
            isLetIn = false
            throw Refused(why: "The app can't get to “\(folder.lastPathComponent)”, the folder with your projects. Its drive may not be connected, or the folder was moved or renamed.")
        }
    }

    /// Called before a project is made. The folder in Movies is only there once you need it. The app
    /// remembers its name, so your projects are still found when the app is called something else.
    func prepare() throws {
        guard isStandard else { return }
        try RecordingFiles.prepareRecordingsFolder(at: standard)
        defaults.set(standard.path, forKey: Self.pathKey)
    }

    /// Works from the folder that you picked. When it can't be used, nothing changes.
    func choose(_ picked: URL) throws {
        let bookmark = try? bookmarks.make(picked)
        // A path can be written in more than one way. This is how the bookmark writes it.
        let folder = Project.plain(bookmark.flatMap { try? bookmarks.find($0) }?.folder ?? picked)
        if folder != standard { try Self.check(folder) }
        defaults.set(folder.path, forKey: Self.pathKey)
        defaults.set(bookmark, forKey: Self.bookmarkKey)
        // Picking it let the app in until it quits. After that, the bookmark does.
        isLetIn = true
    }

    /// Back to the one in Movies.
    func useStandard() {
        for key in [Self.pathKey, Self.bookmarkKey] { defaults.removeObject(forKey: key) }
        isLetIn = false
    }

    // MARK: - Which folders can be used

    /// Says no to a folder that would go wrong later.
    nonisolated static func check(_ folder: URL) throws {
        let name = folder.lastPathComponent
        guard canSave(in: folder) else { throw Refused(why: "The app can't save anything in “\(name)”. Choose another folder.") }
        var above = Project.plain(folder)
        while above.path != "/" {
            if let project = Project.at(above) {
                throw Refused(why: "“\(name)” belongs to your project “\(project.name)”. Choose the folder that your projects are in.")
            }
            if above == Project.plain(RecordingFiles.movies.appendingPathComponent(RecordingFiles.legacyAppName)) {
                throw Refused(why: "“\(name)” belongs to a very old version of the app, which is never changed. Choose another folder.")
            }
            above = Project.plain(above.deletingLastPathComponent())
        }
        if let most = Drive(of: folder).biggestFile, most < 8_000_000_000 {
            throw Refused(why: "The drive of “\(name)” can't hold big files, and a long recording is one. Choose another drive.")
        }
    }

    /// Really tries it, because macOS has more to say about this than the folder's own permissions.
    nonisolated private static func canSave(in folder: URL) -> Bool {
        guard !RecordingFiles.isSymbolicLink(folder), FileManager.default.isWritableFile(atPath: folder.path) else { return false }
        let test = folder.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: test, withIntermediateDirectories: false)) != nil else { return false }
        rmdir(test.path)
        return true
    }

    /// What you should know before you work in this folder.
    nonisolated static func advice(for folder: URL) -> [String] { Drive(of: folder).advice }
}

extension Int {
    /// A number of bytes the way Finder writes it, such as "2.4 GB".
    var asSize: String { formatted(.byteCount(style: .file)) }
}

/// What the app needs to know about the drive that a folder is on.
struct Drive: Sendable, Equatable {
    /// Folders with the same number are on the same drive.
    var number: Int?
    /// The room that is left, in bytes. nil when macOS doesn't say.
    var room: Int?
    var biggestFile: Int?
    var isInside = true
    var isLocal = true
    var isInACloud = false
    /// False for a kind of drive that can't keep a file to yourself, such as ExFAT.
    var hasPermissions = true

    /// Empty when only you can open what is on it.
    var advice: [String] {
        var advice: [String] = []
        if isInACloud { advice.append("This folder is synced, so your recordings get uploaded too.") }
        if !isLocal {
            advice.append("This folder is on the network. A recording can fail when the connection is slow, and others who can open the folder can also open your recordings.")
        } else if !isInside {
            advice.append("Anyone who gets hold of this drive can open what is on it, unless you encrypt it.")
        } else if !hasPermissions {
            advice.append("Everybody who uses this Mac can open what is on this drive.")
        }
        return advice
    }

    /// An hour of screen and face takes up to 20 GB, so with less than this you get a warning.
    static let little = 10_000_000_000
    /// With less than this, no recording is started.
    static let least = 2_000_000_000
    /// With less than this, a running recording is stopped while it can still be saved.
    static let last = 500_000_000

    init(of folder: URL) {
        // The folder may still have to be made.
        var place = URL(fileURLWithPath: folder.path, isDirectory: true)
        while place.path != "/", !FileManager.default.fileExists(atPath: place.path) { place.deleteLastPathComponent() }
        number = ((try? FileManager.default.attributesOfItem(atPath: place.path))?[.systemNumber] as? NSNumber)?.intValue
        let about = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeMaximumFileSizeKey,
                                                        .volumeIsInternalKey, .volumeIsLocalKey, .volumeSupportsAccessPermissionsKey, .isUbiquitousItemKey])
        // The first one also counts what macOS can clear away by itself. It is 0 on some drives.
        room = about?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? Int($0) : nil } ?? about?.volumeAvailableCapacity
        biggestFile = about?.volumeMaximumFileSize
        isInside = about?.volumeIsInternal ?? true
        isLocal = about?.volumeIsLocal ?? true
        hasPermissions = about?.volumeSupportsAccessPermissions ?? true
        isInACloud = about?.isUbiquitousItem ?? false
        if place.pathComponents.contains(where: { part in ["Mobile Documents", "CloudStorage", "Dropbox", "OneDrive", "Google Drive"].contains { part.hasPrefix($0) } }) {
            isInACloud = true
        }
    }
}
