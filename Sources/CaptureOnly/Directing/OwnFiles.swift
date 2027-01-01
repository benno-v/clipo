@preconcurrency import AVFoundation
import Foundation

/// A video of your own that you dropped in. The app plays its own copy.
struct Clip: Codable, Sendable, Equatable, Identifiable {
    /// "c1", "c2" and so on. In a cut it counts as a line of its own.
    var id: String
    /// The name of the copy in the project's Clips folder. It never goes to Claude.
    var file: String
    /// What is in it, in your words. This is all that Claude knows about it.
    var about = ""
    var seconds: Double
    var hasSound = false

    /// The clip as a line of the take, so it can sit between the things you said.
    var line: TakeLine { TakeLine(id: id, start: 0, end: seconds, words: [], clicks: []) }
    /// What you see it as: your own words, or else the file's name.
    var name: String { about.isEmpty ? (file as NSString).deletingPathExtension : about }

    static let most = 60
}

/// Videos and music that you picked yourself. The app copies them into the project, readable only by
/// you, and plays the copies. So a video still works after you moved or deleted the original, and
/// the original is never touched.
enum OwnFiles {
    enum Kind: Sendable {
        case clip, music

        var part: Project.Part { self == .clip ? .clips : .music }
        var endings: [String] { self == .clip ? ["mov", "mp4", "m4v"] : ["mp3", "m4a", "wav", "aif", "aiff", "aac", "caf", "flac"] }
    }

    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    /// What kind of file this is by its name, or nil when the app can't use it.
    static func kind(of url: URL) -> Kind? {
        let ending = url.pathExtension.lowercased()
        return Kind.clip.endings.contains(ending) ? .clip : (Kind.music.endings.contains(ending) ? .music : nil)
    }

    /// The copy with this name. nil when it isn't there, is a link, or isn't a plain name.
    static func find(_ name: String, _ kind: Kind, in project: Project) -> URL? {
        guard isPlain(name, kind) else { return nil }
        let folder = project.folder(kind.part), url = folder.appendingPathComponent(name)
        var isFolder: ObjCBool = false
        guard ![project.folder, folder.deletingLastPathComponent(), folder, url].contains(where: RecordingFiles.isSymbolicLink),
              FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        return url
    }

    /// The names of all copies of one kind, in order.
    static func all(_ kind: Kind, in project: Project) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: project.folder(kind.part).path)) ?? []
        return names.filter { find($0, kind, in: project) != nil }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// True for a name that can only mean a file in the folder itself.
    static func isPlain(_ name: String, _ kind: Kind) -> Bool {
        let base = (name as NSString).deletingPathExtension
        return !base.isEmpty && name.count <= 200 && !name.hasPrefix(".") && !base.hasSuffix(".partial")
            && !name.contains(where: { "/:\\".contains($0) || $0.isNewline }) && kind.endings.contains((name as NSString).pathExtension.lowercased())
    }

    /// Copies a file you picked. Returns the name of the copy. The same file twice is one copy.
    static func add(_ original: URL, as kind: Kind, in project: Project) throws -> String {
        let fm = FileManager.default
        let shown = original.lastPathComponent, ending = original.pathExtension.lowercased()
        guard kind.endings.contains(ending) else {
            throw Refused(why: "\(shown) can't be used. The app takes \(kind.endings.map { "." + $0 }.joined(separator: ", ")) files here.")
        }
        guard !RecordingFiles.isSymbolicLink(original) else { throw Refused(why: "\(shown) is a link to another place. Pick the file itself.") }
        try project.check()
        let folder = project.folder(kind.part)
        for place in [folder.deletingLastPathComponent(), folder] { try RecordingFiles.prepareRecordingsFolder(at: place) }

        let base = base(from: original)
        for number in 1...500 {
            let name = number == 1 ? "\(base).\(ending)" : "\(base) \(number).\(ending)"
            let copy = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: copy.path) || RecordingFiles.isSymbolicLink(copy) {
                if RecordingFiles.isSameFile(original, copy) || fm.contentsEqual(atPath: original.path, andPath: copy.path) { return name }
                continue
            }
            let half = folder.appendingPathComponent(Project.hidden())
            defer { try? fm.removeItem(at: half) }
            try fm.copyItem(at: original, to: half)
            try RecordingFiles.finalizePartial(half, to: copy)
            return name
        }
        throw Refused(why: "There are too many files called \(base) already.")
    }

    /// The file's own name without anything that could lead somewhere else.
    private static func base(from url: URL) -> String {
        let name = CutCheck.plain(url.deletingPathExtension().lastPathComponent, limit: 80)
        let safe = String(name.map { "/:\\…".contains($0) ? " " : $0 }).replacingOccurrences(of: ".partial", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return safe.isEmpty ? "File" : safe
    }

    /// Opens a video to see how long it is and whether it has sound.
    static func look(at url: URL) async throws -> (seconds: Double, hasSound: Bool) {
        let asset = AVURLAsset(url: url)
        let pictures = try? await asset.loadTracks(withMediaType: .video), sound = try? await asset.loadTracks(withMediaType: .audio)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > Shot.leastLeft, pictures?.isEmpty == false else {
            throw Refused(why: "\(url.lastPathComponent) couldn't be opened as a video.")
        }
        return (min(seconds, 86_000), sound?.isEmpty == false)
    }
}
