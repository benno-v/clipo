import CoreMedia
import Foundation

/// Decides where the microphone's sound goes during ONE recording:
/// - webcam off: into its own "<name>.mic.m4a" (`MicWriter`);
/// - webcam on: into the webcam file's sound track (`WebcamWriter`). If the webcam file stops
///   taking sound (no picture ever came, the file failed, or sound came back after its track
///   was closed), the rest goes to a separate "<name>.mic.m4a" instead: never dropped silently.
///
/// The sound never goes into the screen video: there is no route to it.
///
/// Not locked by itself: `MicrophoneCapture` only uses it on its sample queue (tests use one thread).
final class MicSoundRouter: @unchecked Sendable {
    private(set) var sink: MicSoundSink
    /// The separate file used only if the webcam file cannot take the sound (webcam mode).
    let fallbackURL: URL?
    /// True when the sound was meant for the webcam file.
    let routedIntoWebcam: Bool
    /// True once the sound has moved to the separate fallback file.
    private(set) var movedToSeparateFile = false

    /// Webcam off: the sound goes to its own file.
    init(separateFile url: URL) {
        sink = MicWriter(url: url)
        fallbackURL = nil
        routedIntoWebcam = false
    }

    /// Webcam on: the sound goes into the webcam file; `fallbackURL` only if that fails.
    init(webcam: WebcamWriter, fallbackURL: URL) {
        sink = webcam
        self.fallbackURL = fallbackURL
        routedIntoWebcam = true
    }

    /// Hands one block of sound on. Returns true if this block made the sound move to the
    /// separate fallback file (so the window can say so).
    @discardableResult
    func route(_ sampleBuffer: CMSampleBuffer, hostTime: CMTime) -> Bool {
        if sink.appendSound(sampleBuffer, hostTime: hostTime) { return false }
        guard !movedToSeparateFile, let fallbackURL else { return false }
        let separate = MicWriter(url: fallbackURL)
        // Sound the webcam file held while waiting for a picture goes first, so none is lost.
        let held = (sink as? WebcamWriter)?.takeHeldSound() ?? []
        sink = separate
        movedToSeparateFile = true
        for block in held { separate.append(block.buffer, hostTime: block.hostTime) }
        separate.append(sampleBuffer, hostTime: hostTime)
        return true
    }

    /// Finishes the separate sound file, if there is one. Sound inside the webcam file is
    /// finished together with the webcam video (`WebcamWriter.finish`).
    func finish() async -> MicRecordingResult {
        guard let separate = sink as? MicWriter else {
            return MicRecordingResult(separateFile: nil, routedIntoWebcam: routedIntoWebcam)
        }
        do {
            return MicRecordingResult(separateFile: try await separate.finish(), routedIntoWebcam: routedIntoWebcam)
        } catch {
            return MicRecordingResult(separateFile: nil, routedIntoWebcam: routedIntoWebcam,
                                      separateFileProblem: error.localizedDescription)
        }
    }

    /// Deletes the separate sound file, if any. The webcam file is cancelled by the webcam capture.
    func cancel() {
        (sink as? MicWriter)?.cancel()
    }
}
