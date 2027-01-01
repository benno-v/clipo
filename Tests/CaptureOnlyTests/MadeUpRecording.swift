import AVFoundation
import XCTest
@testable import CaptureOnly

/// A made-up recording for the Directing room's tests, written by the app's own writers: a white
/// screen, a grey face, and a tone. Always in a private temporary folder.
enum MadeUpRecording {
    /// What is on the screen and in front of the camera. Nothing changes them once they are made.
    struct Pictures: @unchecked Sendable {
        let screen: CVPixelBuffer
        let face: CVPixelBuffer
    }

    /// `screenSeconds` is when the screen stops changing, which is where the screen video ends.
    /// `pictures` are shown instead of the white screen and the grey face.
    static func make(in folder: URL, name: String = "Recording T.mov", seconds: Double = 4, screenSeconds: Double = 4, webcamOffset: Double = 0,
                     pictures: Pictures? = nil) async throws -> DirectableRecording {
        let screen = folder.appendingPathComponent(name)
        let screenWriter = try RecordingWriter(url: screen, width: pictures.map { CVPixelBufferGetWidth($0.screen) } ?? 640,
                                               height: pictures.map { CVPixelBufferGetHeight($0.screen) } ?? 400)
        let webcamWriter = WebcamWriter(url: WebcamTrackInfo.videoURL(forVideo: screen), audioPlan: WebcamAudioPlan(sampleRate: 48_000, channels: 1))
        let router = MicSoundRouter(webcam: webcamWriter, fallbackURL: MicTrackInfo.audioURL(forVideo: screen))
        for i in 0..<Int(seconds * 30) {
            let t = CMTime(value: CMTimeValue(6000 + i), timescale: 30)
            if Double(i) < screenSeconds * 30 {
                screenWriter.append(try pictures.map { try RedTeam.sampleBuffer(pts: t, picture: $0.screen) }
                    ?? RedTeam.sampleBuffer(pts: t, width: 640, height: 400) { _ in 240 })
            }
            webcamWriter.append(try pictures.map { try RedTeam.sampleBuffer(pts: t, picture: $0.face) }
                ?? RedTeam.sampleBuffer(pts: t, width: 320, height: 180) { _ in 100 }, hostTime: t)
            router.route(try RedTeam.audioBuffer(pts: t, frames: 1600), hostTime: t)
            // Bigger pictures take longer to write.
            try await Task.sleep(for: .milliseconds(pictures == nil ? 3 : 12))
        }
        _ = await router.finish()
        _ = try await screenWriter.finish()
        _ = try await webcamWriter.finish()
        try WebcamTrackInfo(offset: webcamOffset, bubble: WebcamBubbleSettings(), audio: WebcamAudioInfo(hasAudio: true))
            .write(to: WebcamTrackInfo.url(forVideo: screen))
        let found = DirectableRecording.all(in: folder)
        XCTAssertEqual(found.count, 1, "the webcam file is not a recording of its own")
        return try XCTUnwrap(found.first)
    }
}
