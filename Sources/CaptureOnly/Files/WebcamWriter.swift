import AVFoundation
import CoreMedia

/// What the microphone is expected to deliver, so the webcam file can get its sound track before
/// the first sound arrives (an AVAssetWriter cannot add a track once it has started). If the
/// microphone delivers another rate or channel count, AVAssetWriter converts it.
struct WebcamAudioPlan: Sendable, Equatable {
    var sampleRate: Double
    var channels: Int

    /// The plan for whatever a device reports, made safe (see `MicWriter.outputSettings`).
    init(sampleRate: Double, channels: Int) {
        let settings = MicWriter.outputSettings(sourceRate: sampleRate, sourceChannels: channels)
        self.sampleRate = settings.rate
        self.channels = settings.channels
    }
}

/// The microphone sound inside a finished webcam file.
struct WebcamAudioTrack: Sendable, Equatable {
    var sampleRate: Double
    var channels: Int
    /// Seconds from the start of the webcam file (its first picture) to the first sound sample.
    /// Already part of the file's own timeline: players and editors place the sound there by
    /// themselves; it is written down for information only.
    var startInFile: Double
    /// True if the sound stopped before the picture did (for example, the microphone was unplugged).
    var endedEarly: Bool
}

/// A saved webcam video and the host-clock time of its first frame.
struct FinishedWebcamRecording: Sendable {
    let url: URL
    let startHostTime: Double
    /// The microphone sound in the same file, or nil when the file has no sound track.
    let audio: WebcamAudioTrack?
    /// True if the picture stopped before the end (camera unplugged or failed) while the sound
    /// carried on in the same file.
    let pictureEndedEarly: Bool
}

/// Something the microphone can hand its sound to: a separate `.mic.m4a` (`MicWriter`) or the
/// webcam file (`WebcamWriter`).
protocol MicSoundSink: AnyObject, Sendable {
    /// Adds one block of sound. `hostTime` is its capture time on the host clock. Returns false
    /// when this sink cannot take sound any more, so the microphone should switch to its
    /// fallback (a separate `.mic.m4a`) instead of losing the sound.
    @discardableResult
    func appendSound(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) -> Bool
}

/// Writes the webcam to "<name>.webcam.mov": an H.264 video track and, when a microphone is
/// recorded with the webcam, an AAC sound track from that microphone, both in ONE writing
/// session on the same timeline. The file's time 0 is its first picture; `startHostTime` says
/// when that was on the host clock the screen recording also uses, so the two files can be lined
/// up later (`WebcamSync`). The screen recording is never written here, and this file is never
/// drawn into the screen video.
///
/// How the sound lines up with the picture: the first sound block is placed at
/// (its host-clock time − the first picture's host-clock time); later blocks follow it by the
/// microphone's own sample timing, so the sound stays continuous and never goes backwards.
/// Sound from before the first picture is not part of the file.
///
/// Robustness:
/// - Microphone gone mid-recording (no sound for `stallLimit` seconds while pictures still
///   come): the sound track is closed; the picture carries on; the sound so far is kept.
/// - Camera gone mid-recording (no picture for `stallLimit` seconds while sound still comes):
///   the picture track is closed; the sound carries on in this file until the recording stops.
/// - Camera never sends a picture: the sound is held (a private copy, at most
///   `pictureWaitLimit` seconds); after that `appendSound` returns false and the microphone
///   moves to a separate `.mic.m4a`, starting with the held sound (`takeHeldSound`), so nothing
///   is lost (see `MicSoundRouter`). The microphone also moves to a separate file if this file
///   fails, or if sound comes back after its track was closed.
///
/// While recording the file is "<name>.webcam.partial.mov"; it gets its final name, owner-only (and
/// never through a symbolic link), once it is finished. When the drive fills up or goes away in the
/// middle, what was written before that is kept (see `Rescue`).
///
/// Thread safety: pictures arrive on the webcam frame queue and sound on the microphone sample
/// queue; everything in here runs under `lock`. `finish` / `cancel` stop all further appends.
final class WebcamWriter: MicSoundSink, @unchecked Sendable {
    /// Seconds without pictures (or without sound) after which that track is treated as ended.
    static let stallLimit = 2.0
    /// Seconds of sound to hold while waiting for the first picture, before giving up on it.
    static let pictureWaitLimit = 1.0
    /// Upper bound on held sound blocks, whatever their size.
    static let maxHeldBlocks = 400

    /// The final file name, used once the recording is complete.
    let url: URL
    /// Where the file is written while recording ("<name>.webcam.partial.mov").
    let partialURL: URL
    /// nil = video only (microphone Off).
    let audioPlan: WebcamAudioPlan?

    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var soundInput: AVAssetWriterInput?
    private var closed = false
    private var failure: String?

    // Picture state.
    private var firstTime: CMTime?
    private var lastPictureTime: CMTime?
    private var lastPictureHost: CMTime?
    private var pictureEnded = false
    private var pictureEndedEarly = false
    /// Host-clock time (seconds) of the first frame.
    private var startHost: Double?

    // Sound state.
    private var firstSoundPTS: CMTime?
    private var firstSoundFileTime: CMTime?
    private var soundEnd: CMTime = .zero
    private var lastSoundHost: CMTime?
    private var firstOfferedSoundHost: CMTime?
    /// Sound that came before the first picture (private copies), see `takeHeldSound`.
    private var heldSound: [(buffer: CMSampleBuffer, hostTime: CMTime)] = []
    private var handedOver = false
    private var soundBlocksWritten = 0
    private var soundRate: Double = 0
    private var soundChannels = 0
    private var soundEnded = false
    private var soundEndedEarly = false

    init(url: URL, audioPlan: WebcamAudioPlan? = nil) {
        self.url = url
        self.audioPlan = audioPlan
        partialURL = RecordingFiles.partialURL(for: url)
    }

    /// Host-clock time (seconds) of the first frame, once there is one.
    var startHostTime: Double? {
        lock.withLock { startHost }
    }

    // MARK: - Pictures (webcam frame queue)

    /// Adds one frame. `hostTime` is the frame's capture time on the host clock.
    func append(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, failure == nil, !pictureEnded, let picture = sampleBuffer.imageBuffer,
              hostTime.isNumeric else { return }
        if writer == nil {
            do {
                try setUp(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
            } catch {
                failure = error.localizedDescription
                return
            }
        }
        guard let writer, let videoInput, let adaptor, writer.status == .writing else { return }
        if firstTime == nil {
            firstTime = hostTime
            startHost = hostTime.seconds
            writer.startSession(atSourceTime: .zero)
            heldSound.removeAll()   // from before the first picture: not part of the file
            if handedOver, let soundInput {
                // The sound already moved to a separate file: no sound track here.
                soundInput.markAsFinished()
                soundEnded = true
            }
        }
        guard let firstTime else { return }
        let time = CMTimeSubtract(hostTime, firstTime)
        guard time >= .zero, lastPictureTime.map({ time > $0 }) ?? true else { return }
        lastPictureHost = hostTime
        if videoInput.isReadyForMoreMediaData, adaptor.append(picture, withPresentationTime: time) {
            lastPictureTime = time
        }
        // Microphone gone (no sound for a while, or none ever): close the sound track so the
        // file never waits for it. The sound recorded so far stays.
        if let soundInput, !soundEnded {
            let lastSound = lastSoundHost ?? firstTime
            if CMTimeSubtract(hostTime, lastSound).seconds > Self.stallLimit {
                soundInput.markAsFinished()
                soundEnded = true
                soundEndedEarly = soundBlocksWritten > 0
            }
        }
    }

    private func setUp(width: Int, height: Int) throws {
        // H.264 wants even sizes.
        let w = max(2, width / 2 * 2), h = max(2, height / 2 * 2)
        try? FileManager.default.removeItem(at: partialURL)   // removes a stray file or link, never follows it
        let writer = try AVAssetWriter(outputURL: partialURL, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(3_000_000, Int(Double(w * h) * 30 * 0.12)),
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw CaptureError.writerFailed("The webcam video track could not be set up.")
        }
        writer.add(videoInput)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)

        // The microphone's sound track, in the same file and the same session.
        if let audioPlan {
            let sound = MicWriter.outputSettings(sourceRate: audioPlan.sampleRate, sourceChannels: audioPlan.channels)
            let soundInput = AVAssetWriterInput(mediaType: .audio, outputSettings: sound.dictionary)
            soundInput.expectsMediaDataInRealTime = true
            if writer.canAdd(soundInput) {
                writer.add(soundInput)
                self.soundInput = soundInput
                soundRate = sound.rate
                soundChannels = sound.channels
            }
            // If the sound track cannot be added, `appendSound` returns false and the microphone
            // moves to a separate file: the sound is not lost.
        }
        Rescue.writeInPieces(writer)
        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "Could not start the webcam file.")
        }
        self.writer = writer
        self.videoInput = videoInput
        self.adaptor = adaptor
    }

    // MARK: - Sound (microphone sample queue)

    @discardableResult
    func appendSound(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return true }   // stopping: nothing more is written anywhere
        guard audioPlan != nil, failure == nil, !handedOver else { return false }
        guard sampleBuffer.isValid, sampleBuffer.presentationTimeStamp.isNumeric, hostTime.isNumeric,
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return true }   // broken block: skipped
        // No picture yet: the file has not started. If that goes on too long, the camera is not
        // delivering, so hand the sound over to a separate file.
        guard let writer, let firstTime else {
            if firstOfferedSoundHost == nil { firstOfferedSoundHost = hostTime }
            let waited = firstOfferedSoundHost.map { CMTimeSubtract(hostTime, $0).seconds } ?? 0
            guard waited <= Self.pictureWaitLimit, heldSound.count < Self.maxHeldBlocks else { return false }
            // A private copy, so the microphone's own buffers are given back straight away.
            if let copy = Self.privateCopy(of: sampleBuffer) { heldSound.append((copy, hostTime)) }
            return true
        }
        guard writer.status == .writing, let soundInput else {
            return writer.status == .completed   // failed, or no sound track: hand over
        }
        // The sound track was closed (the microphone went quiet for too long) but sound came
        // back: hand the rest to a separate file rather than dropping it.
        guard !soundEnded else { return false }
        lastSoundHost = hostTime

        // Place the block on the file's timeline.
        let pts = sampleBuffer.presentationTimeStamp
        if firstSoundPTS == nil {
            let fileTime = CMTimeSubtract(hostTime, firstTime)
            guard fileTime >= .zero else { return true }   // from before the first picture
            firstSoundPTS = pts
            firstSoundFileTime = fileTime
        }
        guard let firstSoundPTS, let firstSoundFileTime else { return true }
        let fileTime = CMTimeAdd(firstSoundFileTime, CMTimeSubtract(pts, firstSoundPTS))
        guard fileTime >= soundEnd || soundBlocksWritten == 0, fileTime >= .zero,
              let retimed = Self.retimed(sampleBuffer, to: fileTime) else { return true }
        if soundInput.isReadyForMoreMediaData, soundInput.append(retimed) {
            soundBlocksWritten += 1
            soundEnd = CMTimeAdd(fileTime, Self.duration(of: sampleBuffer))
        }
        if writer.status == .failed {
            failure = writer.error?.localizedDescription ?? "The webcam file could not be written."
            return false
        }
        // Camera gone (no picture for a while): close the picture track so the sound can carry
        // on in this file until the recording stops.
        if !pictureEnded, let videoInput, let lastPictureHost,
           CMTimeSubtract(hostTime, lastPictureHost).seconds > Self.stallLimit {
            videoInput.markAsFinished()
            pictureEnded = true
            pictureEndedEarly = true
        }
        return true
    }

    /// The sound held while waiting for a first picture that never came, oldest first. After
    /// this, the file takes no more sound (the microphone has moved to a separate file).
    func takeHeldSound() -> [(buffer: CMSampleBuffer, hostTime: CMTime)] {
        lock.withLock {
            handedOver = true
            if let soundInput, firstTime != nil, !soundEnded {
                soundInput.markAsFinished()
                soundEnded = true
            }
            let held = heldSound
            heldSound.removeAll()
            return held
        }
    }

    /// A copy of a sound block with its own copy of the sound data.
    static func privateCopy(of buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let data = buffer.dataBuffer, let format = buffer.formatDescription else { return nil }
        var copied: CMBlockBuffer?
        guard CMBlockBufferCreateContiguous(allocator: nil, sourceBuffer: data, blockAllocator: nil,
                                            customBlockSource: nil, offsetToData: 0, dataLength: 0,
                                            flags: kCMBlockBufferAlwaysCopyDataFlag, blockBufferOut: &copied) == noErr,
              let copied else { return nil }
        var copy: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: copied, formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(buffer), presentationTimeStamp: buffer.presentationTimeStamp,
            packetDescriptions: nil, sampleBufferOut: &copy) == noErr else { return nil }
        return copy
    }

    /// The same sound block, stamped at `time` (one timing entry: one sample per frame).
    private static func retimed(_ buffer: CMSampleBuffer, to time: CMTime) -> CMSampleBuffer? {
        guard let format = buffer.formatDescription,
              let rate = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mSampleRate,
              rate.isFinite, rate >= 1_000, rate <= 384_000 else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer,
                                                           sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                           sampleBufferOut: &copy)
        return status == noErr ? copy : nil
    }

    private static func duration(of buffer: CMSampleBuffer) -> CMTime {
        let total = buffer.duration
        if total.isNumeric, total > .zero { return total }
        guard let format = buffer.formatDescription,
              let rate = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mSampleRate,
              rate.isFinite, rate > 0 else { return .zero }
        return CMTime(value: CMTimeValue(CMSampleBufferGetNumSamples(buffer)), timescale: CMTimeScale(rate))
    }

    // MARK: - Finishing

    /// Closes the file (both tracks). Throws if nothing in it can be used. A file with something in it
    /// is never deleted here.
    func finish() async throws -> FinishedWebcamRecording {
        let state: (AVAssetWriter, Double, WebcamAudioTrack?, Bool)? = lock.withLock {
            closed = true
            guard let writer, let videoInput, firstTime != nil, let startHost else { return nil }
            // A writer that has failed can't be closed anymore, and macOS stops an app that tries.
            if writer.status == .writing {
                if !pictureEnded { videoInput.markAsFinished() }
                if let soundInput, !soundEnded { soundInput.markAsFinished() }
            }
            var audio: WebcamAudioTrack?
            if soundBlocksWritten > 0, let firstSoundFileTime {
                audio = WebcamAudioTrack(sampleRate: soundRate, channels: soundChannels,
                                         startInFile: max(0, firstSoundFileTime.seconds), endedEarly: soundEndedEarly)
            }
            return (writer, startHost, audio, pictureEndedEarly && soundBlocksWritten > 0)
        }
        guard let state else {
            let reason = lock.withLock { failure ?? writer?.error?.localizedDescription }
            cancel()
            throw CaptureError.writerFailed(reason ?? "No webcam frames arrived, so no webcam video was saved.")
        }
        // Names of their own, because Xcode 26 would look for these in the block above too.
        let (file, began, sound, isPictureShort) = state
        if file.status == .writing { await file.finishWriting() }
        if file.status != .completed, await !Rescue.opens(partialURL) {
            throw CaptureError.writerFailed(file.error?.localizedDescription ?? "The webcam file could not be finished.")
        }
        do {
            try RecordingFiles.finalizePartial(partialURL, to: url)
        } catch {
            throw CaptureError.writerFailed("The webcam video could not be given its name: \(error.localizedDescription)")
        }
        return FinishedWebcamRecording(url: url, startHostTime: began, audio: sound, pictureEndedEarly: isPictureShort)
    }

    /// Stops and deletes whatever was written.
    func cancel() {
        let current: AVAssetWriter? = lock.withLock {
            closed = true
            return writer
        }
        if let current, current.status == .writing {
            current.cancelWriting()
        }
        try? FileManager.default.removeItem(at: partialURL)
    }
}
