import Foundation

/// One project: a folder with everything for one video, or for a few that belong together. The app
/// makes the folders in it by itself, so in Finder everything is where you expect it:
///
///     How to connect your files/
///       Recordings/Recording 2026-12-29 at 15.04.05/   the untouched files, and your cuts
///       Full size/      finished videos, 16:9
///       Shorts/         finished videos, 9:16
///       Ready to post/  for each video a folder with its thumbnails and texts, see `PostFolder`
///       Clips/          copies of your own videos
///       Music/          copies of your own songs
///       .project.json   hidden, shows that the app made this folder
///
/// A project is called what its folder is called. The folder you work from can hold other things
/// too, so a folder without the hidden file is never shown, changed or deleted.
struct Project: Identifiable, Hashable, Sendable {
    /// The folders that the app makes in every project.
    enum Part: String, CaseIterable, Sendable {
        case recordings = "Recordings", fullSize = "Full size", shorts = "Shorts", posts = "Ready to post", clips = "Clips", music = "Music"
    }

    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    let folder: URL
    /// Before there were projects, all recordings were next to each other in one folder. They still
    /// open from there, as if it were a project.
    let isEarlier: Bool

    var id: String { folder.path }
    var name: String { isEarlier ? "Earlier recordings" : folder.lastPathComponent }

    static let mark = ".project.json"
    static let longestName = 60

    private init(_ folder: URL, isEarlier: Bool) {
        self.folder = Self.plain(folder)
        self.isEarlier = isEarlier
    }

    // Some drives write a name with accents in another way than you typed it. It is still the same project.
    static func == (a: Project, b: Project) -> Bool { a.folder.path == b.folder.path && a.isEarlier == b.isEarlier }
    func hash(into hasher: inout Hasher) { hasher.combine(folder.path) }

    static func earlier(in folder: URL) -> Project { Project(folder, isEarlier: true) }

    /// The same folder is always written the same way.
    static func plain(_ folder: URL) -> URL { URL(fileURLWithPath: folder.standardizedFileURL.path, isDirectory: true) }

    // MARK: - Finding projects

    /// The project in this folder. nil when the app didn't make it.
    static func at(_ folder: URL) -> Project? {
        guard !folder.lastPathComponent.hasPrefix("."), isFolder(folder), isFile(folder.appendingPathComponent(mark)) else { return nil }
        return Project(folder, isEarlier: false)
    }

    static func all(in work: URL) -> [Project] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
        return names.compactMap { at(work.appendingPathComponent($0, isDirectory: true)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func folder(_ part: Part) -> URL {
        guard isEarlier else { return folder.appendingPathComponent(part.rawValue, isDirectory: true) }
        switch part {
        case .recordings, .fullSize, .shorts: return folder
        case .posts: return folder.appendingPathComponent(part.rawValue, isDirectory: true)
        case .clips, .music: return folder.appendingPathComponent("Your files", isDirectory: true).appendingPathComponent(part.rawValue, isDirectory: true)
        }
    }

    /// Makes sure that the project is still there before anything in it is changed.
    func check() throws {
        guard isEarlier ? Self.isFolder(folder) : Self.at(folder) != nil else {
            throw Refused(why: "“\(name)” isn't where it was. It may have been moved, renamed or thrown away in Finder.")
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue && !RecordingFiles.isSymbolicLink(url)
    }

    static func isFile(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue && !RecordingFiles.isSymbolicLink(url)
    }

    // MARK: - Making one

    private struct Mark: Encodable {
        var version = 1
        var made = Date()
    }

    /// Makes a project with all its folders. A name that is taken gets a number.
    static func make(_ name: String, in work: URL) throws -> Project {
        let name = clean(name)
        guard !name.isEmpty else { throw Refused(why: "Give the project a name first.") }
        guard isFolder(work) else { throw Refused(why: "The folder “\(work.lastPathComponent)” isn't there.") }
        let project = Project(try free(name, in: work), isEarlier: false)
        do {
            try RecordingFiles.prepareRecordingsFolder(at: project.folder)
            for part in Part.allCases { try RecordingFiles.prepareRecordingsFolder(at: project.folder(part)) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try RecordingFiles.writeSafely(encoder.encode(Mark()), to: project.folder.appendingPathComponent(mark))
        } catch {
            // Only takes away folders with nothing in them.
            for place in Part.allCases.map(project.folder(_:)) + [project.folder] { rmdir(place.path) }
            throw Refused(why: "The project couldn't be made: \(error.localizedDescription)")
        }
        return project
    }

    /// A name that works as a folder on every kind of drive.
    static func clean(_ name: String) -> String {
        let kept = CutCheck.plain(name, limit: 1000).map { "/\\:*?\"<>|".contains($0) ? " " : $0 }
        var short = String(String(kept).split(separator: " ").joined(separator: " ").prefix(longestName))
        // Some letters and most emoji take more room than others.
        while short.utf8.count > 180 { short.removeLast() }
        return short.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }

    /// A place that isn't taken yet.
    static func free(_ name: String, in folder: URL, ending: String = "", number: (Int) -> String = { " \($0)" }) throws -> URL {
        for n in 1...9999 {
            let url = folder.appendingPathComponent(name + (n == 1 ? "" : number(n)) + ending, isDirectory: ending.isEmpty)
            if !FileManager.default.fileExists(atPath: url.path), !RecordingFiles.isSymbolicLink(url) { return url }
        }
        throw Refused(why: "There are too many things called “\(name)” already.")
    }

    /// Gives the project, and so its folder, another name.
    func renamed(to name: String) throws -> Project {
        try check()
        let name = Self.clean(name)
        guard !isEarlier, !name.isEmpty, name != self.name else { return self }
        return Project(try Self.rename(folder, to: name), isEarlier: false)
    }

    /// Gives a folder, or a file with this ending, another name. One that is taken gets a number.
    static func rename(_ old: URL, to name: String, ending: String = "") throws -> URL {
        let place = old.deletingLastPathComponent()
        var from = old, to = place.appendingPathComponent(name + ending, isDirectory: ending.isEmpty)
        if RecordingFiles.isSameFile(from, to) {
            // Only other capitals. To most drives that is the same name, so it goes by way of another one.
            let between = try free(name + " (new name)", in: place, ending: ending)
            try FileManager.default.moveItem(at: from, to: between)
            from = between
        } else {
            to = try free(name, in: place, ending: ending)
        }
        try FileManager.default.moveItem(at: from, to: to)
        return to
    }

    // MARK: - New files

    /// The date and time in the name of a recording, the same in every language.
    private static var clock: DateFormatter {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return clock
    }

    static func date(in name: String) -> Date? {
        name.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2} at [0-9]{2}[.][0-9]{2}[.][0-9]{2}", options: .regularExpression).flatMap { clock.date(from: String(name[$0])) }
    }

    /// Makes a folder for one new recording. Returns what its screen video will be called.
    func newRecording(at now: Date = Date()) throws -> URL {
        guard !isEarlier else { throw Refused(why: "Choose a project to record into.") }
        try check()
        let place = folder(.recordings)
        try RecordingFiles.prepareRecordingsFolder(at: place)
        let home = try Self.free("Recording " + Self.clock.string(from: now), in: place)
        try RecordingFiles.prepareRecordingsFolder(at: home)
        return home.appendingPathComponent(home.lastPathComponent + ".mov")
    }

    /// Where a finished video goes: "Shorts/The one-minute setup, cut 3.mp4". One that is already
    /// there is never written over.
    func place(for video: Video, cut: Int, of recording: DirectableRecording) throws -> URL {
        guard !isEarlier else {
            let kind = video.format == .wide ? "full" : "short"
            return RecordingFiles.companionURL(forVideo: recording.screen, suffix: ".\(kind)\(video.id).cut\(cut).mp4")
        }
        try check()
        let place = folder(video.format == .wide ? .fullSize : .shorts)
        try RecordingFiles.prepareRecordingsFolder(at: place)
        return try Self.free("\(title(of: video)), cut \(cut)", in: place, ending: ".mp4") { " (\($0))" }
    }

    /// The finished video that was made last, if it is still there.
    func finished(_ video: Video) -> URL? {
        guard let made = video.made, PostFolder.isPlain(made.file) else { return nil }
        let place = folder(video.format == .wide ? .fullSize : .shorts), file = place.appendingPathComponent(made.file)
        return !RecordingFiles.isSymbolicLink(place) && Self.isFile(file) ? file : nil
    }

    /// The name you gave the video, or else the project's name.
    func title(of video: Video) -> String {
        let title = Self.clean(video.name), usual = video.format.name
        if title.isEmpty || title == usual { return name }
        if title.hasPrefix(usual + " "), let number = Int(title.dropFirst(usual.count + 1)) { return "\(name) \(number)" }
        return title
    }

    /// Clears away what a crash left behind. Runs when the app starts, before anything is being made
    /// and after `Rescue`. Half a copy or half a finished video can be made again, so it is deleted.
    /// Half a recording can't, so that goes to the Bin.
    func tidy(bin: Bin) {
        guard !isEarlier, Self.at(folder) != nil else { return }
        _ = try? RecordingFiles.prepareFolder(at: folder)
        removeHalfMade()
        for home in homes {
            for partial in RecordingFiles.partials(in: home) { try? bin.put(partial) }
            Self.removeEmpty(home)
        }
    }

    /// Takes away the folder of a recording that came to nothing. When there is a video in it, or
    /// anything else of yours, it stays.
    static func removeEmpty(_ home: URL) {
        // How the camera is timed is written down while recording. Without a video it means nothing.
        let small = [".DS_Store", home.lastPathComponent + ".webcam.json"]
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: home.path), names.allSatisfy(small.contains) else { return }
        for name in names { try? FileManager.default.removeItem(at: home.appendingPathComponent(name)) }
        rmdir(home.path)
    }

    /// The same for all projects in the folder you work from.
    static func tidy(_ work: URL, bin: Bin) {
        guard isFolder(work) else { return }
        removeHalfMade(in: work)
        all(in: work).forEach { $0.tidy(bin: bin) }
    }

    /// While something is copied, or a video is being made, it has a hidden name that only the app
    /// uses. So a file of yours is never taken for a leftover, whatever you call it.
    static func hidden(ending: String = "") -> String { ".\(UUID().uuidString)\(half)\(ending)" }
    private static let half = ".half-moved-by-CaptureOnly"

    /// Deletes what has such a name, and nothing else.
    func removeHalfMade() { Part.allCases.map(folder(_:)).forEach(Self.removeHalfMade(in:)) }

    private static func removeHalfMade(in folder: URL) {
        guard isFolder(folder) else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".") && name.contains(half) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: - What is in it

    /// The folders directly inside Recordings.
    private var homes: [URL] {
        let place = folder(.recordings)
        guard !RecordingFiles.isSymbolicLink(place) else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.map { place.appendingPathComponent($0, isDirectory: true) }.filter(Self.isFolder)
    }

    /// Every recording, newest first. Each has a folder of its own, but one that you put into
    /// Recordings yourself counts too.
    var recordings: [DirectableRecording] {
        ([folder(.recordings)] + homes).flatMap(DirectableRecording.all(in:)).sorted { $0.date > $1.date }
    }

    /// Files of recordings that were never finished, each with the name that it should have had. The
    /// screen comes last, because once that has its name it counts as a recording.
    var unfinished: [(partial: URL, whole: URL, isScreen: Bool)] {
        homes.flatMap(RecordingFiles.partials(in:)).map { partial in
            let base = partial.deletingPathExtension().deletingPathExtension(), whole = base.appendingPathExtension(partial.pathExtension)
            return (partial, whole, !["webcam", "mic"].contains(base.pathExtension))
        }
        .sorted { !$0.isScreen && $1.isScreen }
    }

    /// The files of one recording, with your cuts but without the videos that were made from it.
    func files(of recording: DirectableRecording) -> [URL] {
        let home = recording.screen.deletingLastPathComponent(), start = recording.screen.deletingPathExtension().lastPathComponent + "."
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.filter { $0.hasPrefix(start) && Self.older($0) == nil }.sorted().map(home.appendingPathComponent(_:))
    }

    /// Before there were projects, a finished video was called after its recording: "Recording
    /// X.full1.cut2.mp4", "Recording X.short3.cut1.mp4", or in version 1.1 "Recording X.cut2.mp4".
    fileprivate static func older(_ name: String) -> (format: VideoFormat, video: Int, cut: Int)? {
        func number(_ part: Substring, after word: String) -> Int? { part.hasPrefix(word) ? Int(part.dropFirst(word.count)) : nil }
        let parts = Array(name.split(separator: ".").suffix(4))
        guard parts.count > 2, parts.last == "mp4", let cut = number(parts[parts.count - 2], after: "cut") else { return nil }
        if let video = number(parts[parts.count - 3], after: "full") { return (.wide, video, cut) }
        return (.tall, number(parts[parts.count - 3], after: "short") ?? 1, cut)
    }

    // MARK: - Throwing away

    /// Puts something from this project in the Bin. Nothing outside it, and never by way of a link.
    func discard(_ item: URL, into bin: Bin) throws {
        try check()
        guard !RecordingFiles.isSymbolicLink(item), RecordingFiles.isInside(item, folder: folder) else {
            throw Refused(why: "“\(item.lastPathComponent)” isn't in this project, so it stays where it is.")
        }
        try bin.put(item)
    }

    /// A recording goes as one folder, so one "Put Back" in the Bin brings all of it back. The videos
    /// that were made from it stay.
    func discard(_ recording: DirectableRecording, into bin: Bin) throws {
        try check()
        try discard(home(for: recording), into: bin)
    }

    func discard(_ video: ProjectContents.Finished, into bin: Bin) throws { try discard(video.file, into: bin) }
    func discard(_ own: ProjectContents.Own, into bin: Bin) throws { try discard(own.file, into: bin) }
    func discard(_ package: ProjectContents.Package, into bin: Bin) throws { try discard(package.folder, into: bin) }

    /// All recordings at once. They take up most of the room, and the finished videos stay.
    func discardRecordings(into bin: Bin) throws {
        guard !isEarlier else { return }
        try discard(folder(.recordings), into: bin)
    }

    /// The whole project, with everything in its folder.
    func discard(into bin: Bin) throws {
        guard !isEarlier else { return }
        try check()
        try bin.put(folder)
    }

    /// True when a recording has a folder to itself. That goes along with it, also with what you put
    /// in there yourself.
    func hasOwnFolder(_ recording: DirectableRecording) -> Bool {
        let home = Self.plain(recording.screen.deletingLastPathComponent()), place = Self.plain(folder(.recordings))
        return home != place && Self.plain(home.deletingLastPathComponent()) == place && DirectableRecording.all(in: home).count == 1
    }

    /// The folder that holds this recording and no other. An older recording gets one now.
    private func home(for recording: DirectableRecording) throws -> URL {
        if hasOwnFolder(recording) { return Self.plain(recording.screen.deletingLastPathComponent()) }
        let place = Self.plain(folder(.recordings)), files = files(of: recording)
        guard files.contains(where: { $0.lastPathComponent == recording.screen.lastPathComponent }),
              files.allSatisfy({ RecordingFiles.isInside($0, folder: folder) || RecordingFiles.isSymbolicLink($0) }) else {
            throw Refused(why: "This recording isn't where it was.")
        }
        let new = try Self.free(recording.screen.deletingPathExtension().lastPathComponent, in: place)
        try RecordingFiles.prepareRecordingsFolder(at: new)
        var moved: [URL] = []
        do {
            for file in files {
                try FileManager.default.moveItem(at: file, to: new.appendingPathComponent(file.lastPathComponent))
                moved.append(file)
            }
        } catch {
            for file in moved { try? FileManager.default.moveItem(at: new.appendingPathComponent(file.lastPathComponent), to: file) }
            rmdir(new.path)
            throw error
        }
        return new
    }

    // MARK: - Moving

    /// Moves a file or folder. To another drive it is copied and checked first, and only then does
    /// the old one go to the Bin. Returns false when the old one is still there too.
    @discardableResult
    static func move(_ old: URL, to new: URL, bin: Bin, isSameDrive: Bool? = nil) throws -> Bool {
        let fm = FileManager.default, place = new.deletingLastPathComponent(), here = Drive(of: old).number
        if isSameDrive ?? (here != nil && here == Drive(of: place).number) {
            try fm.moveItem(at: old, to: new)
            return true
        }
        let copy = place.appendingPathComponent(hidden(), isDirectory: isFolder(old))
        do {
            try fm.copyItem(at: old, to: copy)
            guard sizes(in: copy) == sizes(in: old) else { throw Refused(why: "The copy of “\(old.lastPathComponent)” wasn't complete, so nothing was moved.") }
            try fm.moveItem(at: copy, to: new)
        } catch {
            try? fm.removeItem(at: copy)
            throw error
        }
        return (try? bin.put(old)) != nil
    }

    /// The size of every file in a folder, or of one file. Files that macOS adds by itself, and that
    /// differ between kinds of drives, don't count.
    static func sizes(in url: URL) -> [String: Int] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        func size(_ file: URL) -> Int? {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true, !RecordingFiles.isSymbolicLink(file) else { return nil }
            return values.fileSize
        }
        guard isFolder(url) else { return size(url).map { ["": $0] } ?? [:] }
        var found: [String: Int] = [:]
        let names = FileManager.default.enumerator(atPath: url.path)
        while let name = names?.nextObject() as? String {
            let own = (name as NSString).lastPathComponent
            if !own.hasPrefix("._"), own != ".DS_Store" { found[name] = size(url.appendingPathComponent(name)) }
        }
        return found
    }

    /// Moves the whole project to another folder to work from.
    func moved(to work: URL, bin: Bin) throws -> (project: Project, isOldOneGone: Bool) {
        try check()
        let new = try Self.free(name, in: work)
        let isGone = try Self.move(folder, to: new, bin: bin)
        return (Project(new, isEarlier: false), isGone)
    }

    /// Takes over a recording from another project, with your cuts and the clips and songs they
    /// use. Returns its screen video in its new place.
    func take(_ recording: DirectableRecording, from old: Project, bin: Bin) throws -> URL {
        guard !isEarlier, old != self else { return recording.screen }
        try check()
        try old.check()
        let made = old.isEarlier ? ProjectContents(of: old).finished.filter { $0.isFrom(recording) } : []
        // Other recordings can use the same clip, so the old project keeps its copy.
        let before = DirectingFile.load(forVideo: recording.screen)
        var cuts = before
        for i in before?.clips.indices ?? 0..<0 {
            if let clip = before?.clips[i], let copy = OwnFiles.find(clip.file, .clip, in: old) { cuts?.clips[i].file = try OwnFiles.add(copy, as: .clip, in: self) }
        }
        for i in before?.videos.indices ?? 0..<0 {
            if let song = before?.videos[i].music, let copy = OwnFiles.find(song.track, .music, in: old) { cuts?.videos[i].music?.track = try OwnFiles.add(copy, as: .music, in: self) }
        }
        try RecordingFiles.prepareRecordingsFolder(at: folder(.recordings))
        let from = try old.home(for: recording), to = try Self.free(from.lastPathComponent, in: folder(.recordings))
        try Self.move(from, to: to, bin: bin)
        let screen = to.appendingPathComponent(recording.screen.lastPathComponent)
        if let cuts, cuts != before { try cuts.write(forVideo: screen) }
        // The recording is safe by now. A finished video that can't come along stays where it was.
        for video in made {
            let place = folder(video.format == .wide ? .fullSize : .shorts)
            let title = cuts?.videos.first { $0.id == video.number && $0.format == video.format }.map(title(of:)) ?? name
            guard (try? RecordingFiles.prepareRecordingsFolder(at: place)) != nil,
                  let new = try? Self.free("\(title), cut \(video.cut)", in: place, ending: ".mp4", number: { " (\($0))" }) else { continue }
            _ = try? Self.move(video.file, to: new, bin: bin)
        }
        return screen
    }
}

/// Where thrown-away things go. The app never deletes anything of yours for good. You do that
/// yourself, by emptying the Bin.
struct Bin: Sendable {
    var put: @Sendable (URL) throws -> Void
}

/// What is in a project, and how much room it takes.
struct ProjectContents: Identifiable, Sendable, Equatable {
    struct Recording: Identifiable, Sendable, Equatable {
        var recording: DirectableRecording
        var bytes: Int
        var id: URL { recording.screen }
    }

    struct Finished: Identifiable, Sendable, Equatable {
        var file: URL
        var format: VideoFormat
        var name: String
        var date: Date
        var bytes: Int
        /// Only for videos from before there were projects: the numbers in their name.
        var number = 0, cut = 0
        var id: URL { file }

        /// Those were called after their recording.
        func isFrom(_ recording: DirectableRecording) -> Bool {
            file.lastPathComponent.hasPrefix(recording.screen.deletingPathExtension().lastPathComponent + ".")
        }
    }

    /// A copy of one of your own clips or songs.
    struct Own: Identifiable, Sendable, Equatable {
        var file: URL
        var kind: OwnFiles.Kind
        var bytes: Int
        var name: String { file.deletingPathExtension().lastPathComponent }
        var id: URL { file }
    }

    /// A folder with everything to post one video, see `PostFolder`.
    struct Package: Identifiable, Sendable, Equatable {
        var folder: URL
        var date: Date
        /// Without the copy of the video in it, because that takes no room of its own on the drive of a Mac.
        var bytes: Int
        var copied: Int
        /// The thumbnail, to see which one it is.
        var picture: URL?
        var name: String { folder.lastPathComponent }
        var id: URL { folder }
    }

    let project: Project
    var recordings: [Recording]
    var finished: [Finished]
    var packages: [Package]
    var own: [Own]
    var bytes: Int
    /// When something was last added or directed.
    var changed: Date

    var id: String { project.id }
    var isEmpty: Bool { recordings.isEmpty && finished.isEmpty && packages.isEmpty && own.isEmpty }

    func finished(_ format: VideoFormat) -> [Finished] { finished.filter { $0.format == format } }

    init(of project: Project) {
        self.project = project
        func size(_ url: URL) -> Int { Project.sizes(in: url).values.reduce(0, +) }
        func date(_ url: URL, _ key: URLResourceKey = .creationDateKey) -> Date? {
            let values = try? url.resourceValues(forKeys: [key])
            return key == .creationDateKey ? values?.creationDate : values?.contentModificationDate
        }

        recordings = project.recordings.map { item in Recording(recording: item, bytes: project.files(of: item).map(size).reduce(0, +)) }

        finished = [(VideoFormat.wide, Project.Part.fullSize), (.tall, .shorts)].flatMap { format, part -> [Finished] in
            let place = project.folder(part)
            guard !RecordingFiles.isSymbolicLink(place) else { return [] }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
            return names.compactMap { name -> Finished? in
                let file = place.appendingPathComponent(name), ending = file.pathExtension.lowercased()
                guard !name.hasPrefix("."), ["mp4", "mov", "m4v"].contains(ending), !RecordingFiles.isPartialFile(file), Project.isFile(file) else { return nil }
                var video = Finished(file: file, format: format, name: file.deletingPathExtension().lastPathComponent, date: date(file) ?? .distantPast, bytes: size(file))
                guard project.isEarlier else { return video }
                guard let older = Project.older(name), older.format == format else { return nil }
                (video.number, video.cut) = (older.video, older.cut)
                video.name = "\(format.name) \(older.video), cut \(older.cut)"
                return video
            }
        }
        .sorted { $0.date > $1.date }

        let posts = project.folder(.posts), videos = Set(finished.map(\.bytes))
        packages = (RecordingFiles.isSymbolicLink(posts) ? [] : (try? FileManager.default.contentsOfDirectory(atPath: posts.path)) ?? []).compactMap { name in
            let folder = posts.appendingPathComponent(name, isDirectory: true)
            guard !name.hasPrefix("."), Project.isFolder(folder) else { return nil }
            let sizes = Project.sizes(in: folder).values, copied = sizes.filter(videos.contains).reduce(0, +)
            return Package(folder: folder, date: date(folder) ?? .distantPast, bytes: sizes.reduce(0, +) - copied, copied: copied, picture: PostFolder.picture(in: folder))
        }
        .sorted { $0.date > $1.date }

        own = [OwnFiles.Kind.clip, .music].flatMap { kind in
            OwnFiles.all(kind, in: project).compactMap { OwnFiles.find($0, kind, in: project) }.map { Own(file: $0, kind: kind, bytes: size($0)) }
        }

        // Files that you put in the project yourself count too.
        bytes = project.isEarlier ? (recordings.map(\.bytes) + finished.map(\.bytes) + packages.map(\.bytes) + own.map(\.bytes)).reduce(0, +)
            : size(project.folder) - packages.map(\.copied).reduce(0, +)

        let directed = recordings.compactMap { date(DirectingFile.url(forVideo: $0.recording.screen), .contentModificationDateKey) }
        changed = (recordings.map(\.recording.date) + directed + finished.map(\.date)).max() ?? date(project.folder) ?? .distantPast
    }
}
