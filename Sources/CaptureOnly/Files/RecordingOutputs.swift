import Foundation

/// The separate files one recording produces, all in the same folder with the same base name.
/// The screen video is never merged with anything: an external editor lines the files up later
/// using the timing in the `.webcam.json`, `.mic.json` and `.cursor.json` files (see
/// docs/RECORDING-FILES.md).
///
///     Recording X.mov           screen video (H.264, one video track, no cursor, never any sound)
///     Recording X.cursor.json   cursor positions and clicks, timed from the first screen frame
///     Recording X.webcam.mov    webcam video (H.264, not mirrored), only with Webcam on; with a
///                               microphone chosen it also holds the microphone sound (AAC), in sync
///     Recording X.webcam.json   webcam timing offset + bubble + audio metadata, only with Webcam on
///     Recording X.mic.m4a       microphone sound (AAC, sound only), only with a microphone chosen
///                               and the webcam OFF (or if the webcam file could not take the sound)
///     Recording X.mic.json      microphone timing offset, next to a .mic.m4a
struct RecordingOutputs: Equatable, Sendable {
    /// The screen video.
    let screen: URL
    /// nil if the cursor log could not be saved.
    var cursorLog: URL?
    /// nil if the webcam was off or could not be saved.
    var webcamVideo: URL?
    var webcamInfo: URL?
    /// True when the webcam video also holds the microphone sound.
    var webcamHasSound = false
    /// nil if the microphone was Off or could not be saved.
    var micAudio: URL?
    var micInfo: URL?

    /// Every file that was written, screen video first.
    var allFiles: [URL] {
        [screen, cursorLog, webcamVideo, webcamInfo, micAudio, micInfo].compactMap { $0 }
    }

    /// The names the sidecar files get next to a screen video.
    static func expectedFiles(forVideo video: URL) -> [URL] {
        [video.standardizedFileURL, CursorLog.url(forVideo: video),
         WebcamTrackInfo.videoURL(forVideo: video), WebcamTrackInfo.url(forVideo: video),
         MicTrackInfo.audioURL(forVideo: video), MicTrackInfo.url(forVideo: video)]
    }
}
