import Foundation

/// The music under one video.
struct Music: Codable, Sendable, Equatable {
    /// One of the app's own, such as "app:drift", or the name of a file in the project's Music folder.
    var track: String
    /// 0 is barely there, 1 comes close to your voice.
    var loudness = usual

    static let usual = 0.4

    var checked: Music? {
        guard track.hasPrefix(Bed.prefix) ? Bed.named(track) != nil : OwnFiles.isPlain(track, .music) else { return nil }
        return Music(track: track, loudness: loudness.isFinite ? min(max(loudness, 0), 1) : Self.usual)
    }
}

/// One video that you make from a recording: its shape, and every cut of it.
struct Video: Codable, Sendable, Equatable, Identifiable {
    var id: Int
    var format: VideoFormat
    var name: String
    var cuts: [Cut]
    /// Which cut is on screen.
    var current = 0
    var captions = true
    var music: Music?
    /// The finished video that was made last.
    var made: Made?
    /// What you need to post it.
    var post: Post?

    struct Made: Codable, Sendable, Equatable {
        /// Its name in the project's Full size or Shorts folder.
        var file: String
        /// What the video was like then, see `DirectingFile.fingerprint`.
        var fingerprint: String
        /// Its parts with their times, for under the description on YouTube.
        var chapters = ""
    }

    var cut: Cut? { cuts.indices.contains(current) ? cuts[current] : nil }

    static let most = 40, mostCuts = 1000
}

extension Video {
    private enum CodingKeys: String, CodingKey { case id, format, name, cuts, current, captions, music, made, post }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.value(.id, or: 0), format: try c.decode(VideoFormat.self, forKey: .format), name: c.value(.name, or: ""),
                  cuts: try c.decode([Cut].self, forKey: .cuts), current: c.value(.current, or: 0), captions: c.value(.captions, or: true),
                  music: c.value(.music, or: nil), made: c.value(.made, or: nil), post: c.value(.post, or: nil))
    }
}

/// What the Directing room remembers about one recording: the words, your clips, and every video
/// with its cuts. Saved next to the recording as "<name>.directing.json", owner-only. The recording
/// itself is never changed.
struct DirectingFile: Codable, Sendable, Equatable {
    static let currentVersion = 2

    var version = DirectingFile.currentVersion
    var lines: [TakeLine]
    var videos: [Video]
    /// Which video you are working on.
    var open = 0
    var clips: [Clip] = []
    var look = Look()

    /// Everything that can be in a cut: what you said, and your own clips.
    var material: [TakeLine] { lines + clips.map(\.line) }

    static func url(forVideo video: URL) -> URL {
        RecordingFiles.companionURL(forVideo: video, suffix: ".directing.json")
    }

    func write(forVideo video: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try RecordingFiles.writeSafely(encoder.encode(self), to: Self.url(forVideo: video))
    }

    enum Found {
        case none
        case good(DirectingFile)
        /// There is a file, but it is damaged.
        case unreadable
        /// Made by a later version of the app, which may keep things in it that this one doesn't know.
        case newer
    }

    /// Refuses links and files over 50 MB, and checks every value.
    static func find(forVideo video: URL) -> Found {
        let url = url(forVideo: video)
        guard FileManager.default.fileExists(atPath: url.path) || RecordingFiles.isSymbolicLink(url) else { return .none }
        struct Header: Decodable { var version: Int? }
        guard let data = try? JSONFileLimit.read(url, limit: JSONFileLimit.directingBytes) else { return .unreadable }
        if let version = (try? JSONDecoder().decode(Header.self, from: data))?.version, version > currentVersion { return .newer }
        return (try? JSONDecoder().decode(DirectingFile.self, from: data))?.checked.map(Found.good) ?? .unreadable
    }

    /// nil when there is nothing usable.
    static func load(forVideo video: URL) -> DirectingFile? {
        if case .good(let file) = find(forVideo: video) { return file }
        return nil
    }

    /// Gives a damaged file another name, so the cuts in it aren't lost when new ones are saved.
    static func setAsideUnreadable(forVideo video: URL) {
        guard case .unreadable = find(forVideo: video) else { return }
        let old = url(forVideo: video)
        for number in 1...99 {
            let new = RecordingFiles.companionURL(forVideo: video, suffix: ".directing.unreadable\(number == 1 ? "" : "\(number)").json")
            guard !FileManager.default.fileExists(atPath: new.path), !RecordingFiles.isSymbolicLink(new) else { continue }
            try? FileManager.default.moveItem(at: old, to: new)
            return
        }
    }

    private func inside(_ place: TakeClick) -> Bool {
        place.t.isFinite && (0...1).contains(place.x) && (0...1).contains(place.y)
    }

    var checked: DirectingFile? {
        var ids = Set<String>()
        let goodLines = lines.compactMap { line -> TakeLine? in
            guard line.id.range(of: "^p[0-9]{1,6}$", options: .regularExpression) != nil, line.start.isFinite, line.end.isFinite,
                  line.start > -86_400, line.end > line.start, line.end < 86_400, ids.insert(line.id).inserted else { return nil }
            var good = line
            good.words = line.words.filter { $0.start.isFinite && $0.end.isFinite && $0.end >= $0.start }
                .map { SpokenWord(text: CutCheck.plain($0.text, limit: 80), start: $0.start, end: $0.end) }
            good.clicks = line.clicks.filter(inside)
            good.rests = line.rests.filter(inside)
            return good
        }
        let goodClips = clips.prefix(Clip.most).compactMap { clip -> Clip? in
            guard clip.id.range(of: "^c[0-9]{1,4}$", options: .regularExpression) != nil, OwnFiles.isPlain(clip.file, .clip),
                  clip.seconds.isFinite, clip.seconds > Shot.leastLeft, clip.seconds < 86_400, ids.insert(clip.id).inserted else { return nil }
            var good = clip
            good.about = CutCheck.plain(clip.about, limit: 120)
            return good
        }
        let material = goodLines + goodClips.map(\.line)
        var goodVideos: [Video] = []
        var opened = 0
        for (index, video) in videos.prefix(Video.most).enumerated() {
            var cuts: [Cut] = []
            for cut in video.cuts.prefix(Video.mostCuts) {
                let shots = CutCheck.shots(cut.shots, lines: material)
                guard !shots.isEmpty else { continue }
                let fixes = cut.fixes.prefix(CutCheck.maxFixes).filter { ids.contains($0.line) }
                    .map { WordFix(line: $0.line, heard: CutCheck.plain($0.heard, limit: 60), meant: CutCheck.plain($0.meant, limit: 60)) }
                cuts.append(Cut(id: cuts.count + 1, shots: shots, broll: CutCheck.broll(cut.broll, lines: material),
                                said: String(cut.said.prefix(800)), ask: String(cut.ask.prefix(400)), fixes: fixes, byHand: cut.byHand))
            }
            guard !cuts.isEmpty else { continue }
            if index == open { opened = goodVideos.count }
            var good = video
            // Each video keeps its own number, because its finished file is called after it.
            if good.id < 1 || good.id > 9999 || goodVideos.contains(where: { $0.id == good.id }) { good.id = (goodVideos.map(\.id).max() ?? 0) + 1 }
            good.name = CutCheck.plain(video.name, limit: 60)
            if good.name.isEmpty { good.name = video.format.name }
            good.cuts = cuts
            good.current = min(max(video.current, 0), cuts.count - 1)
            good.music = video.music?.checked
            good.made = video.made.flatMap { PostFolder.isPlain($0.file) ? Video.Made(file: $0.file, fingerprint: $0.fingerprint, chapters: CutCheck.text($0.chapters, limit: 5000)) : nil }
            good.post = video.post?.checked
            goodVideos.append(good)
        }
        guard !goodLines.isEmpty, !goodVideos.isEmpty else { return nil }
        return DirectingFile(lines: goodLines, videos: goodVideos, open: opened, clips: goodClips, look: look.checked)
    }
}

extension DirectingFile {
    private enum CodingKeys: String, CodingKey { case version, lines, videos, open, clips, look }
    /// Version 1 made one short from each recording, so its cuts were on their own.
    private enum OldKeys: String, CodingKey { case cuts, current }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var videos = c.value(.videos, or: [Video]())
        if videos.isEmpty {
            let old = try decoder.container(keyedBy: OldKeys.self)
            videos = [Video(id: 1, format: .tall, name: VideoFormat.tall.name, cuts: try old.decode([Cut].self, forKey: .cuts), current: old.value(.current, or: 0))]
        }
        self.init(lines: try c.decode([TakeLine].self, forKey: .lines), videos: videos, open: c.value(.open, or: 0), clips: c.value(.clips, or: []),
                  look: c.value(.look, or: Look()))
    }
}

/// A finished recording that can be opened in the Directing room.
struct DirectableRecording: Identifiable, Sendable, Equatable {
    var screen: URL
    var webcam: URL?
    /// The file that holds your voice: the webcam video, or the separate microphone file.
    var voice: URL?
    /// Seconds from the first screen frame to the start of the webcam file.
    var webcamOffset = 0.0
    var voiceOffset = 0.0
    var mirror = true
    var date: Date
    var hasCuts = false

    var id: URL { screen }
    var about: String { voice == nil ? "No voice, so it can't be directed" : (webcam != nil ? "Screen, face and voice" : "Screen and voice") }

    static func load(screen: URL) -> DirectableRecording {
        let fm = FileManager.default
        func real(_ url: URL) -> URL? { fm.fileExists(atPath: url.path) && !RecordingFiles.isSymbolicLink(url) ? url : nil }
        // The name says when it was made. A copy on another drive can have a newer date.
        let date = Project.date(in: screen.lastPathComponent) ?? (try? screen.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        var item = DirectableRecording(screen: screen, date: date)
        item.webcam = real(WebcamTrackInfo.videoURL(forVideo: screen))
        let info = try? WebcamTrackInfo.load(from: WebcamTrackInfo.url(forVideo: screen))
        // Older webcam files have no sound of their own.
        let soundInWebcam = item.webcam != nil && info?.audio?.hasAudio == true
        item.webcamOffset = MicTrackInfo.cleanOffset(info?.offset ?? 0)
        item.mirror = info?.bubble?.mirror ?? true
        if soundInWebcam {
            item.voice = item.webcam
            item.voiceOffset = item.webcamOffset
        } else if let mic = real(MicTrackInfo.audioURL(forVideo: screen)) {
            item.voice = mic
            item.voiceOffset = (try? MicTrackInfo.load(from: MicTrackInfo.url(forVideo: screen)))?.offset ?? 0
        }
        item.hasCuts = real(DirectingFile.url(forVideo: screen)) != nil
        return item
    }

    /// Finished recordings in the folder, newest first.
    static func all(in folder: URL) -> [DirectableRecording] {
        guard !RecordingFiles.isSymbolicLink(folder) else { return [] }
        // By name, so a recording is always written the same way as the folder it is in.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { name in
            let small = name.lowercased()
            return small.hasSuffix(".mov") && !small.hasSuffix(".webcam.mov") && !name.hasPrefix(".")
        }
        .map(folder.appendingPathComponent(_:))
        .filter { !RecordingFiles.isPartialFile($0) && !RecordingFiles.isSymbolicLink($0) }
        .map(load(screen:))
        .sorted { $0.date > $1.date }
    }
}
