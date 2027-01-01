import Foundation

/// The small timing file written next to a recording when a microphone was recorded:
/// "Recording X.mov" → "Recording X.mic.json" (and the sound "Recording X.mic.m4a").
///
/// Version 1: `version`, `timeBase`, `offset`, `sampleRate`, `channels`, `syncNote`.
/// `offset` = seconds from the first screen frame to the first microphone sample (positive: the
/// microphone started later). Screen time `t` plays microphone time `t - offset`.
///
/// The microphone's name is NOT saved (it can contain a person's name, e.g. "Ben's AirPods"),
/// like the webcam file. Readers ignore unknown keys, so a "deviceName" entry would load fine.
struct MicTrackInfo: Sendable, Equatable {
    static let currentVersion = 1
    static let timeBaseText = "offset = seconds from the first screen frame to the first microphone sample"
    static let syncNoteText = """
        Screen time t plays microphone time t - offset. Positive offset: delay the .mic.m4a by offset \
        seconds; negative: cut -offset seconds from its start. The sound is a separate file and is \
        never mixed into the screen or webcam video.
        """
    /// A stored offset beyond this is not a real start-up delay (damaged or hand-edited) and reads as 0.
    static let maxStoredOffset = 3600.0
    static let sampleRateRange: ClosedRange<Double> = 1_000...384_000
    static let channelRange: ClosedRange<Int> = 1...32

    /// 1 for files written by this version.
    var version: Int
    /// See the type comment. Always finite.
    var offset: Double
    /// Sample rate of the `.mic.m4a` in Hz, when known.
    var sampleRate: Double?
    /// 1 = mono, 2 = stereo, when known.
    var channels: Int?

    init(offset: Double, sampleRate: Double? = nil, channels: Int? = nil, version: Int = MicTrackInfo.currentVersion) {
        self.version = max(1, version)
        self.offset = Self.cleanOffset(offset)
        self.sampleRate = sampleRate.flatMap { $0.isFinite && Self.sampleRateRange.contains($0) ? $0 : nil }
        self.channels = channels.flatMap { Self.channelRange.contains($0) ? $0 : nil }
    }

    static func cleanOffset(_ offset: Double) -> Double {
        offset.isFinite && abs(offset) <= maxStoredOffset ? offset : 0
    }

    static func audioURL(forVideo videoURL: URL) -> URL {
        RecordingFiles.companionURL(forVideo: videoURL, suffix: ".mic.m4a")
    }

    static func url(forVideo videoURL: URL) -> URL {
        RecordingFiles.companionURL(forVideo: videoURL, suffix: ".mic.json")
    }

    /// The JSON written to disk (sorted keys, readable).
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(OnDisk(version: Self.currentVersion, timeBase: Self.timeBaseText,
                                         offset: Self.cleanOffset(offset), sampleRate: sampleRate,
                                         channels: channels, syncNote: Self.syncNoteText))
    }

    /// Never writes through a symbolic link; owner-only.
    func write(to url: URL) throws {
        try RecordingFiles.writeSafely(encoded(), to: url)
    }

    /// Reference reader (the app itself only writes these files). Refuses files over
    /// `JSONFileLimit.smallFileBytes` (5 MB) and symbolic links. A file without a numeric
    /// `offset` is refused; damaged optional values are dropped.
    static func load(from url: URL) throws -> MicTrackInfo {
        try decode(JSONFileLimit.read(url, limit: JSONFileLimit.smallFileBytes))
    }

    static func decode(_ data: Data) throws -> MicTrackInfo {
        let loose = try JSONDecoder().decode(Loose.self, from: data)
        return MicTrackInfo(offset: loose.offset, sampleRate: loose.sampleRate, channels: loose.channels,
                            version: loose.version)
    }

    private struct OnDisk: Encodable {
        var version: Int
        var timeBase: String
        var offset: Double
        var sampleRate: Double?
        var channels: Int?
        var syncNote: String
    }

    /// Only the offset is required; anything unknown is ignored.
    private struct Loose: Decodable {
        var version: Int
        var offset: Double
        var sampleRate: Double?
        var channels: Int?

        private enum CodingKeys: String, CodingKey { case version, offset, sampleRate, channels }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offset = try c.decode(Double.self, forKey: .offset)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            sampleRate = (try? c.decodeIfPresent(Double.self, forKey: .sampleRate)) ?? nil
            channels = (try? c.decodeIfPresent(Int.self, forKey: .channels)) ?? nil
        }
    }
}
