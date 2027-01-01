import AVFoundation
import CoreMedia

/// A saved microphone file and the host-clock time of its first sound sample.
struct FinishedMicRecording: Sendable {
    let url: URL
    let startHostTime: Double
    let sampleRate: Double
    let channels: Int
}

/// Writes microphone sound to "<name>.mic.m4a" (AAC in an MPEG-4 audio file, sound only: no
/// video track). The file's time 0 is its first sound sample; `startHostTime` says when that was
/// on the same clock the screen recording uses, so an editor can line the two up (`MicTrackInfo`).
///
/// Used when a microphone is recorded WITHOUT the webcam (with the webcam on, the sound goes into
/// the webcam file instead, see `WebcamWriter`), and as the fallback when the webcam file cannot
/// take the sound. The sound is never written into the screen video.
///
/// While recording the file is "<name>.mic.partial.m4a"; it gets its final name, owner-only, once it
/// is finished. What was written before a problem is kept (see `Rescue`).
///
/// Thread safety: `append` is only called on the microphone sample queue. `finish` / `cancel`
/// only after the capture has stopped handing samples to this writer.
final class MicWriter: MicSoundSink, @unchecked Sendable {
    /// The final file name, used once the recording is complete.
    let url: URL
    /// Where the file is written while recording ("<name>.mic.partial.m4a").
    let partialURL: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var firstTime: CMTime?
    private var failure: String?
    /// Host-clock time (seconds) of the first sound sample.
    private(set) var startHostTime: Double?
    private(set) var sampleRate: Double = 0
    private(set) var channels = 0

    init(url: URL) {
        self.url = url
        partialURL = RecordingFiles.partialURL(for: url)
    }

    /// `MicSoundSink`: a separate file always takes the sound.
    @discardableResult
    func appendSound(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) -> Bool {
        append(sampleBuffer, hostTime: hostTime)
        return true
    }

    /// Adds one block of sound. `hostTime` is its capture time on the host clock.
    func append(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) {
        guard failure == nil, sampleBuffer.isValid, sampleBuffer.presentationTimeStamp.isNumeric,
              hostTime.isNumeric, CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
        if writer == nil {
            do {
                try setUp(from: sampleBuffer)
            } catch {
                failure = error.localizedDescription
                return
            }
        }
        guard let writer, let input, writer.status == .writing else { return }
        let pts = sampleBuffer.presentationTimeStamp
        if firstTime == nil {
            firstTime = pts
            startHostTime = hostTime.seconds
            // File time 0 = this first sample.
            writer.startSession(atSourceTime: pts)
        }
        guard let firstTime, pts >= firstTime, input.isReadyForMoreMediaData else { return }
        if !input.append(sampleBuffer), writer.status == .failed {
            failure = writer.error?.localizedDescription ?? "The microphone sound could not be written."
        }
    }

    /// Sets the file up for the sound format the device delivers (rate and mono/stereo).
    private func setUp(from sampleBuffer: CMSampleBuffer) throws {
        guard let format = sampleBuffer.formatDescription,
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM else {
            throw CaptureError.writerFailed("The microphone sent sound in a format that cannot be saved.")
        }
        let settings = Self.outputSettings(sourceRate: description.mSampleRate,
                                           sourceChannels: Int(description.mChannelsPerFrame))
        try? FileManager.default.removeItem(at: partialURL)   // removes a stray file or link, never follows it
        let writer = try AVAssetWriter(outputURL: partialURL, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings.dictionary)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw CaptureError.writerFailed("The microphone sound track could not be set up.")
        }
        writer.add(input)
        Rescue.writeInPieces(writer)
        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "Could not start the microphone file.")
        }
        self.writer = writer
        self.input = input
        sampleRate = settings.rate
        channels = settings.channels
    }

    /// AAC settings: the device's own sample rate when AAC supports it (else 48 kHz), mono or
    /// stereo like the device (devices with more channels are saved as stereo).
    static func outputSettings(sourceRate: Double, sourceChannels: Int) -> (rate: Double, channels: Int, dictionary: [String: Any]) {
        let rate = sourceRate.isFinite && (8_000...96_000).contains(sourceRate) ? sourceRate : 48_000
        let channels = sourceChannels >= 2 ? 2 : 1
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        return (rate, channels, [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVChannelLayoutKey: layoutData,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ])
    }

    /// Closes the file and gives it its final name. Throws if nothing usable was written, or if a
    /// link sits where the file should go.
    func finish() async throws -> FinishedMicRecording {
        guard let writer, let input, firstTime != nil, let startHostTime else {
            cancel()
            throw CaptureError.writerFailed(failure ?? "No microphone sound arrived, so no microphone file was saved.")
        }
        // A writer that has failed can't be closed anymore, and macOS stops an app that tries.
        if writer.status == .writing {
            input.markAsFinished()
            await writer.finishWriting()
        }
        if writer.status != .completed, await !Rescue.opens(partialURL) {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "The microphone file could not be finished.")
        }
        do {
            // Never replaces a link: it could point anywhere.
            try RecordingFiles.finalizePartial(partialURL, to: url)
        } catch {
            throw CaptureError.writerFailed("The microphone file could not be given its name: \(error.localizedDescription)")
        }
        return FinishedMicRecording(url: url, startHostTime: startHostTime, sampleRate: sampleRate, channels: channels)
    }

    /// Stops and deletes whatever was written.
    func cancel() {
        if let writer, writer.status == .writing {
            writer.cancelWriting()
        }
        try? FileManager.default.removeItem(at: partialURL)
    }
}
