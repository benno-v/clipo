import CoreGraphics
import Foundation

/// How the webcam bubble should look when an external editor later puts the webcam on top of the
/// screen video. Chosen in the recorder window and saved in the recording's `.webcam.json`
/// (key `bubble`). METADATA ONLY: this app never draws the bubble into either video, never
/// mirrors the webcam file and never merges the two files.
///
/// Every field has a default and is range-checked on load, so partial or damaged values still
/// load (defaults: bottom-right corner, medium size, circle, mirrored).
struct WebcamBubbleSettings: Codable, Sendable, Equatable {
    enum Corner: String, Codable, Sendable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var label: String {
            switch self {
            case .topLeft: "Top Left"
            case .topRight: "Top Right"
            case .bottomLeft: "Bottom Left"
            case .bottomRight: "Bottom Right"
            }
        }
    }

    enum Shape: String, Codable, Sendable, CaseIterable {
        case circle, roundedRectangle

        var label: String {
            switch self {
            case .circle: "Circle"
            case .roundedRectangle: "Rounded Rectangle"
            }
        }
    }

    /// Corner of the screen video the bubble sits in.
    var corner: Corner = .bottomRight
    /// Height of the bubble as a fraction of the screen video's shorter side (0.1…0.5).
    var size: Double = WebcamBubbleSettings.mediumSize
    var shape: Shape = .circle
    /// Flip the webcam left-right when showing it, like a mirror. The `.webcam.mov` itself is
    /// never flipped.
    var mirror = true

    static let smallSize = 0.18
    static let mediumSize = 0.26
    static let largeSize = 0.36
    static let sizeRange: ClosedRange<Double> = 0.1...0.5

    init() {}

    init(corner: Corner, size: Double, shape: Shape, mirror: Bool) {
        self.corner = corner
        self.size = size
        self.shape = shape
        self.mirror = mirror
        self = sanitized
    }

    private enum CodingKeys: String, CodingKey {
        case corner, size, shape, mirror, margin
    }

    /// Lenient: a missing, damaged or unknown value falls back to its default; unknown keys
    /// (such as `isVisible` or `customX` from older project files) are ignored.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WebcamBubbleSettings()
        corner = (try? c.decodeIfPresent(Corner.self, forKey: .corner)) ?? d.corner
        size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? d.size
        shape = (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? d.shape
        mirror = (try? c.decodeIfPresent(Bool.self, forKey: .mirror)) ?? d.mirror
        self = sanitized
    }

    /// Also writes `margin` (the gap to the frame edge as a fraction of the shorter side), so
    /// an external editor has every number it needs in the file. It is not read back.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let s = sanitized
        try c.encode(s.corner, forKey: .corner)
        try c.encode(s.size, forKey: .size)
        try c.encode(s.shape, forKey: .shape)
        try c.encode(s.mirror, forKey: .mirror)
        try c.encode(WebcamLayout.marginFraction, forKey: .margin)
    }

    /// Fixes values that are out of range (from a hand-edited or damaged file).
    var sanitized: WebcamBubbleSettings {
        var s = self
        s.size = s.size.isFinite ? min(max(s.size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound) : Self.mediumSize
        return s
    }
}

/// Where the webcam bubble goes in a frame. Pure maths, used by the recorder's preview, and the
/// reference for an external editor (also described in docs/RECORDING-FILES.md).
enum WebcamLayout {
    /// Gap between the bubble and the frame edge, as a fraction of the shorter side.
    static let marginFraction = 0.04

    /// Size of the bubble for a frame (`cameraAspect` = webcam width / height).
    static func bubbleSize(settings: WebcamBubbleSettings, frame: CGSize, cameraAspect: Double) -> CGSize {
        let shortSide = min(frame.width, frame.height)
        let height = shortSide * CGFloat(settings.sanitized.size)
        switch settings.shape {
        case .circle:
            return CGSize(width: height, height: height)
        case .roundedRectangle:
            let aspect = cameraAspect.isFinite && cameraAspect > 0 ? min(max(cameraAspect, 0.5), 2.5) : 16.0 / 9.0
            var width = height * CGFloat(aspect)
            // Never wider than the frame allows.
            let maxWidth = frame.width * (1 - 2 * CGFloat(marginFraction))
            if width > maxWidth, maxWidth > 0 { width = maxWidth }
            return CGSize(width: width, height: height)
        }
    }

    /// The bubble's rectangle in `frame` (top-left origin, y down).
    static func rect(settings: WebcamBubbleSettings, frame: CGRect, cameraAspect: Double) -> CGRect {
        let size = bubbleSize(settings: settings, frame: frame.size, cameraAspect: cameraAspect)
        let margin = min(frame.width, frame.height) * CGFloat(marginFraction)
        let minX = frame.minX + margin, maxX = frame.maxX - margin - size.width
        let minY = frame.minY + margin, maxY = frame.maxY - margin - size.height
        var origin: CGPoint
        switch settings.corner {
        case .topLeft: origin = CGPoint(x: minX, y: minY)
        case .topRight: origin = CGPoint(x: maxX, y: minY)
        case .bottomLeft: origin = CGPoint(x: minX, y: maxY)
        case .bottomRight: origin = CGPoint(x: maxX, y: maxY)
        }
        // Keep it fully inside the frame (with the margin when there is room).
        origin.x = maxX >= minX ? origin.x : frame.midX - size.width / 2
        origin.y = maxY >= minY ? origin.y : frame.midY - size.height / 2
        return CGRect(origin: origin, size: size)
    }

    /// Corner rounding for the shape (a circle is a square rounded by half its side).
    static func cornerRadius(for rect: CGRect, shape: WebcamBubbleSettings.Shape) -> CGFloat {
        switch shape {
        case .circle: min(rect.width, rect.height) / 2
        case .roundedRectangle: min(rect.width, rect.height) * 0.14
        }
    }

    /// Where a `content`-sized picture sits inside `bounds` when it is fitted without cropping
    /// ("aspect fit", as the screen preview shows it).
    static func aspectFitRect(content: CGSize, in bounds: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let w = content.width * scale, h = content.height * scale
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}

/// Lines the webcam video up with the screen video. The app itself only computes `offset` at
/// record time; `webcamTime(atVideoTime:)` is the reference rule for an external editor.
///
/// `offset` = seconds between the first screen frame and the first webcam frame, which is the
/// start of the webcam file (positive: the webcam started later). Screen time `t` shows webcam
/// time `t - offset`. When the webcam file also holds the microphone sound, the same rule moves
/// picture and sound together: they are already in sync inside that file.
struct WebcamSync: Sendable, Equatable {
    var offset: Double
    /// Length of the webcam file in seconds.
    var webcamDuration: Double

    /// If the webcam starts up to this long after the screen, its first picture can be shown
    /// from the start instead of popping in a moment later.
    static let leadTolerance = 0.5

    /// The webcam file time to show at screen time `time`, or nil when the webcam has no
    /// picture then (it started much later, or it already ended).
    func webcamTime(atVideoTime time: Double) -> Double? {
        guard offset.isFinite, webcamDuration.isFinite, webcamDuration > 0, time.isFinite else { return nil }
        let t = time - offset
        if t < -Self.leadTolerance || t > webcamDuration { return nil }
        return min(max(t, 0), webcamDuration)
    }

    /// The offset from the host-clock times (seconds) of the first frames of both videos.
    static func offset(screenStartHostTime: Double, webcamStartHostTime: Double) -> Double {
        webcamStartHostTime - screenStartHostTime
    }
}

/// The `audio` section of a version-3 `.webcam.json`: is there microphone sound inside the
/// `.webcam.mov`, and in what format. Every value is range-checked on load; damaged values are
/// dropped (nil), never guessed.
struct WebcamAudioInfo: Sendable, Equatable {
    /// True when the `.webcam.mov` has a sound track from the chosen microphone.
    var hasAudio: Bool
    /// Sample rate of that sound track in Hz, when known.
    var sampleRate: Double?
    /// 1 = mono, 2 = stereo, when known.
    var channels: Int?
    /// Seconds from the start of the webcam file to its first sound sample, only when not zero.
    /// Already part of the file's timeline (do not shift the sound again).
    var offset: Double?

    /// No microphone sound in the webcam file.
    static let noSound = WebcamAudioInfo(hasAudio: false)

    init(hasAudio: Bool, sampleRate: Double? = nil, channels: Int? = nil, offset: Double? = nil) {
        self.hasAudio = hasAudio
        guard hasAudio else { return }
        self.sampleRate = sampleRate.flatMap { $0.isFinite && MicTrackInfo.sampleRateRange.contains($0) ? $0 : nil }
        self.channels = channels.flatMap { MicTrackInfo.channelRange.contains($0) ? $0 : nil }
        self.offset = offset.flatMap { $0.isFinite && $0 != 0 && abs($0) <= MicTrackInfo.maxStoredOffset ? $0 : nil }
    }

    /// What a finished webcam file contains.
    init(track: WebcamAudioTrack?) {
        guard let track else { self = .noSound; return }
        // Below a microsecond counts as "no offset".
        let offset = abs(track.startInFile) < 0.000_001 ? nil : track.startInFile
        self.init(hasAudio: true, sampleRate: track.sampleRate, channels: track.channels, offset: offset)
    }
}

extension WebcamAudioInfo: Codable {
    private enum CodingKeys: String, CodingKey { case hasAudio, sampleRate, channels, offset }

    /// Lenient: wrong types or out-of-range values are dropped. A section without a usable
    /// `hasAudio` is refused (the caller then treats the whole section as missing).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let has = try c.decode(Bool.self, forKey: .hasAudio)
        self.init(hasAudio: has,
                  sampleRate: (try? c.decodeIfPresent(Double.self, forKey: .sampleRate)) ?? nil,
                  channels: (try? c.decodeIfPresent(Int.self, forKey: .channels)) ?? nil,
                  offset: (try? c.decodeIfPresent(Double.self, forKey: .offset)) ?? nil)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let clean = WebcamAudioInfo(hasAudio: hasAudio, sampleRate: sampleRate, channels: channels, offset: offset)
        try c.encode(clean.hasAudio, forKey: .hasAudio)
        try c.encodeIfPresent(clean.sampleRate, forKey: .sampleRate)
        try c.encodeIfPresent(clean.channels, forKey: .channels)
        try c.encodeIfPresent(clean.offset, forKey: .offset)
    }
}

/// The small sidecar written next to a recording when the webcam was recorded too:
/// "Recording X.mov" → "Recording X.webcam.json" (and the video "Recording X.webcam.mov").
///
/// Version 1 (older recordings): `version`, `timeBase`, `offset` (and sometimes `cameraName`,
/// which is ignored). Version 2 adds the optional `bubble` (see `WebcamBubbleSettings`) and a
/// plain-text `bubbleNote`. Version 3 adds the optional `audio` section (see `WebcamAudioInfo`:
/// is the microphone sound inside the .webcam.mov) and a plain-text `audioNote`. Readers must
/// treat `bubble` and `audio` as optional; a file without `audio` (versions 1 and 2) has no
/// sound in its .webcam.mov.
struct WebcamTrackInfo: Sendable, Equatable {
    static let currentVersion = 3
    static let timeBaseText = "offset = seconds from the first screen frame to the start of the webcam file (its first picture)"
    static let bubbleNoteText = """
        Metadata only: nothing is drawn into either video. size = bubble height as a fraction of \
        the screen video's shorter side; margin = gap to the frame edge as a fraction of the shorter \
        side; corner = where the bubble sits; shape = circle or roundedRectangle (corner radius 14% \
        of the bubble's shorter side, width = height x webcam aspect); mirror = flip the webcam \
        left-right when showing it (the .webcam.mov itself is not flipped).
        """
    static let audioNoteText = """
        audio.hasAudio = true: the .webcam.mov has a sound track (AAC) from the chosen microphone, \
        recorded on the same clock as the webcam picture; picture and sound are already in sync \
        inside that file. audio.offset (only when not zero) = seconds from the start of the webcam \
        file to its first sound sample; it is already part of the file's own timeline, so do not \
        shift the sound again. To sync with the screen video, move the whole .webcam.mov (picture \
        and sound together) by offset: screen time t shows webcam file time t - offset. The screen \
        .mov has no sound. hasAudio = false: the .webcam.mov has no sound track.
        """

    /// 1 or 2 for older files, 3 for files written by this version.
    var version: Int
    /// See `WebcamSync.offset`.
    var offset: Double
    /// How the bubble should look. nil in older (version 1) files.
    var bubble: WebcamBubbleSettings?
    /// Microphone sound inside the .webcam.mov. nil in older (version 1 and 2) files.
    var audio: WebcamAudioInfo?

    // The camera's name is not saved (it can contain a person's name, e.g. "Ben's iPhone").
    // Older files that still have a "cameraName" entry load fine: it is ignored. Likewise the
    // microphone's name is never saved.

    init(offset: Double, bubble: WebcamBubbleSettings? = nil, audio: WebcamAudioInfo? = nil,
         version: Int = WebcamTrackInfo.currentVersion) {
        self.version = version
        self.offset = offset
        self.bubble = bubble?.sanitized
        self.audio = audio
    }

    static func videoURL(forVideo videoURL: URL) -> URL {
        sibling(of: videoURL, suffix: ".webcam.mov")
    }

    static func url(forVideo videoURL: URL) -> URL {
        sibling(of: videoURL, suffix: ".webcam.json")
    }

    private static func sibling(of videoURL: URL, suffix: String) -> URL {
        // Normalised first, so a path ending in "." or ".." cannot put the file somewhere else.
        let videoURL = videoURL.standardizedFileURL
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + suffix)
    }

    /// The JSON written to disk (sorted keys, readable).
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(OnDisk(version: Self.currentVersion, timeBase: Self.timeBaseText,
                                         offset: offset.isFinite ? offset : 0, bubble: bubble?.sanitized,
                                         bubbleNote: bubble == nil ? nil : Self.bubbleNoteText,
                                         audio: audio, audioNote: audio == nil ? nil : Self.audioNoteText))
    }

    /// Never writes through a symbolic link; owner-only.
    func write(to url: URL) throws {
        try RecordingFiles.writeSafely(encoded(), to: url)
    }

    /// Reference reader (the app itself only writes these files). Refuses files over
    /// `JSONFileLimit.smallFileBytes` (5 MB) and symbolic links. A file without a usable
    /// `offset` is refused; a damaged `bubble` or `audio` is dropped (nil) and the offset still loads.
    static func load(from url: URL) throws -> WebcamTrackInfo {
        try decode(JSONFileLimit.read(url, limit: JSONFileLimit.smallFileBytes))
    }

    static func decode(_ data: Data) throws -> WebcamTrackInfo {
        let loose = try JSONDecoder().decode(Loose.self, from: data)
        return WebcamTrackInfo(offset: loose.offset.isFinite ? loose.offset : 0, bubble: loose.bubble,
                               audio: loose.audio, version: loose.version)
    }

    private struct OnDisk: Encodable {
        var version: Int
        var timeBase: String
        var offset: Double
        var bubble: WebcamBubbleSettings?
        var bubbleNote: String?
        var audio: WebcamAudioInfo?
        var audioNote: String?
    }

    /// Only the offset is required; anything unknown (such as an old "cameraName") is ignored.
    private struct Loose: Decodable {
        var version: Int
        var offset: Double
        var bubble: WebcamBubbleSettings?
        var audio: WebcamAudioInfo?

        private enum CodingKeys: String, CodingKey { case version, offset, bubble, audio }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offset = try c.decode(Double.self, forKey: .offset)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            bubble = (try? c.decodeIfPresent(WebcamBubbleSettings.self, forKey: .bubble)) ?? nil
            audio = (try? c.decodeIfPresent(WebcamAudioInfo.self, forKey: .audio)) ?? nil
        }
    }
}
