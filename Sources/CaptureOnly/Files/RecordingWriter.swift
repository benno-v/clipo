import AVFoundation
import CoreMedia

/// A saved video file and the host-clock time of its first frame.
struct FinishedRecording: Sendable {
    let url: URL
    let startHostTime: Double
    /// Why the end is missing, or nil when the video is whole.
    var cutShort: String?
}

/// Writes captured screen frames to a .mov file as H.264 video using AVAssetWriter: exactly one
/// video track and nothing else (the screen recording is always silent and separate).
/// While recording the file is "<name>.partial.mov"; it gets its final name, with owner-only
/// permissions, once it is finished. When the drive fills up or goes away in the middle, what was
/// written before that is kept (see `Rescue`).
///
/// Thread safety: `append` is only called on the capture queue. `finish` is only called
/// after the capture engine has stopped handing frames to this writer.
final class RecordingWriter: @unchecked Sendable {
    /// The final file name, used once the recording is complete.
    let url: URL
    /// Where the file is written while recording ("<name>.partial.mov").
    let partialURL: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var sessionStarted = false
    /// The time of the newest picture in the file.
    private var newest: CMTime?
    /// Host-clock time (seconds) of the first frame. Video time 0 = this moment.
    private(set) var startHostTime: Double?

    init(url: URL, width: Int, height: Int) throws {
        self.url = url
        partialURL = RecordingFiles.partialURL(for: url)
        try? FileManager.default.removeItem(at: partialURL)
        writer = try AVAssetWriter(outputURL: partialURL, fileType: .mov)

        // Rough bitrate: plenty for sharp screen text without huge files.
        let bitsPerSecond = max(8_000_000, Int(Double(width * height) * 60 * 0.08))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitsPerSecond,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalKey: 120,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true

        guard writer.canAdd(input) else {
            throw CaptureError.writerFailed("The video track could not be set up.")
        }
        writer.add(input)
        Rescue.writeInPieces(writer)
        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "Could not start writing.")
        }
    }

    /// Why nothing more can be written, or nil when all is well. Called on the capture queue.
    var problem: String? { writer.status == .failed ? Self.reason(writer) : nil }

    private static func reason(_ writer: AVAssetWriter) -> String { writer.error.map(Rescue.words(for:)) ?? "The file could not be written." }

    /// Adds one frame. Called on the capture queue.
    func append(_ sampleBuffer: CMSampleBuffer) {
        let time = sampleBuffer.presentationTimeStamp
        guard writer.status == .writing, time.isNumeric else { return }
        // A frame that was still on its way when the recording started is a little older than the
        // first picture. A video can't go back in time, so it goes in right after it.
        if let newest, time <= newest {
            append(sampleBuffer, at: newest + CMTime(value: 1, timescale: 600))
            return
        }
        if !sessionStarted {
            writer.startSession(atSourceTime: time)
            startHostTime = time.seconds
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData, input.append(sampleBuffer) {
            newest = time
        }
    }

    /// Adds a picture at another moment than the one it was taken at. macOS only sends a picture
    /// when something on screen changes, so the last one shows what the screen still looks like
    /// now. Called on the capture queue.
    func append(_ picture: CMSampleBuffer, at hostTime: CMTime) {
        guard let image = picture.imageBuffer, let format = picture.formatDescription else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 60), presentationTimeStamp: hostTime,
                                        decodeTimeStamp: .invalid)
        var frame: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &frame)
        if let frame { append(frame) }
    }

    /// Closes the file. Returns its location and when its first frame was captured.
    func finish() async throws -> FinishedRecording {
        guard sessionStarted else {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: partialURL)
            throw CaptureError.writerFailed("No video frames arrived, so nothing was saved.")
        }
        // A writer that has failed can't be closed anymore, and macOS stops an app that tries.
        if writer.status == .writing {
            input.markAsFinished()
            await writer.finishWriting()
        }
        let cutShort = writer.status == .completed ? nil : Self.reason(writer)
        if cutShort != nil, !FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) { throw CaptureError.folderGone }
        // What can't be opened now isn't deleted. The app tries again the next time it starts.
        if let cutShort, await !Rescue.opens(partialURL) { throw CaptureError.writerFailed(cutShort) }
        do {
            // Owner-only, and never through a symbolic link at the final name.
            try RecordingFiles.finalizePartial(partialURL, to: url)
        } catch {
            throw CaptureError.writerFailed("The finished video could not be given its name: \(error.localizedDescription)")
        }
        return FinishedRecording(url: url, startHostTime: startHostTime ?? 0, cutShort: cutShort)
    }
}
