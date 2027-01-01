@preconcurrency import AVFoundation
import CoreGraphics
import Foundation

/// A small picture of the screen and of your face, and the length. Nothing here changes after it
/// is made, so it is safe to hand from one part of the app to another.
struct RecordingLook: @unchecked Sendable {
    var screen: CGImage?
    var face: CGImage?
    var length: Double?

    static func load(_ item: DirectableRecording) async -> RecordingLook {
        var look = RecordingLook()
        look.screen = await picture(from: item.screen)
        if let webcam = item.webcam { look.face = await picture(from: webcam) }
        // The screen video ends at the last change on screen, so the voice can be longer.
        for url in [item.screen, item.voice].compactMap({ $0 }) {
            guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite else { continue }
            look.length = max(look.length ?? 0, seconds)
        }
        return look
    }

    /// The same for a finished video.
    static func load(video: URL) async -> RecordingLook {
        var look = RecordingLook()
        look.screen = await picture(from: video)
        look.length = try? await AVURLAsset(url: video).load(.duration).seconds
        return look
    }

    static func picture(from url: URL, at t: Double = 2) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        return try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
}
