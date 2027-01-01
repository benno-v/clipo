import Foundation

/// Everything the mouse did during one recording. Saved as JSON next to the video
/// ("Recording ….mov" → "Recording ….cursor.json").
///
/// Coordinates: points on the captured display, origin at its top-left corner, y going down.
/// To place a point on a video frame: `pixelX = x / display.width * video.width`
/// (same for y with heights). Points outside 0…width / 0…height mean the cursor was on
/// another display.
///
/// Time: seconds from the first frame of the video (t = 0 is the first video frame).
struct CursorLog: Codable, Sendable {
    struct Sample: Codable, Sendable, Equatable {
        var t: Double
        var x: Double
        var y: Double
    }

    enum Button: String, Codable, Sendable {
        case left, right, other
    }

    enum Phase: String, Codable, Sendable {
        case down, up
    }

    struct Click: Codable, Sendable, Equatable {
        var t: Double
        var x: Double
        var y: Double
        var button: Button
        var phase: Phase
        /// Raw button number (0 = left, 1 = right, 2+ = other buttons).
        var buttonNumber: Int
    }

    struct Display: Codable, Sendable {
        var id: UInt32
        /// Size in points.
        var width: Double
        var height: Double
        /// Pixels per point (2 on Retina).
        var scale: Double
    }

    struct Video: Codable, Sendable {
        var width: Int
        var height: Int
    }

    var version = 1
    var coordinateSpace = "display points, origin top-left, y down"
    var timeBase = "seconds since first video frame"
    var recordedAt: Date
    /// How the events were captured: "eventTap" or "appKitMonitor".
    var source: String
    var display: Display
    var video: Video
    /// Cursor positions, sorted by time.
    var samples: [Sample]
    /// Mouse button presses and releases, sorted by time.
    var clicks: [Click]

    // MARK: - Files

    /// "…/Recording X.mov" → "…/Recording X.cursor.json"
    static func url(forVideo videoURL: URL) -> URL {
        // Normalised first, so a path ending in "." or ".." cannot put the file somewhere else.
        let videoURL = videoURL.standardizedFileURL
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + ".cursor.json")
    }

    /// Never writes through a symbolic link; owner-only.
    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try RecordingFiles.writeSafely(encoder.encode(self), to: url)
    }

    /// Refuses files over `JSONFileLimit.cursorLogBytes` (50 MB) and symbolic links.
    static func load(from url: URL) throws -> CursorLog {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CursorLog.self, from: JSONFileLimit.read(url, limit: JSONFileLimit.cursorLogBytes))
    }
}
