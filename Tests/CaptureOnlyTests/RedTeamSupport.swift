import AVFoundation
import CoreVideo
import XCTest
@testable import CaptureOnly

/// Shared helpers for the red-team tests. Everything works on made-up data in a private
/// temporary folder; Ben's real recordings (~/Movies/CaptureOnly) are never touched.
enum RedTeam {
    /// A new, empty, private temporary folder. Delete it in tearDown.
    static func makeTempFolder(_ label: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("captureonly-redteam-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A made-up Bin, so nothing ends up in the real one.
    static func bin(in place: URL) -> Bin {
        Bin { try FileManager.default.moveItem(at: $0, to: place.appendingPathComponent($0.lastPathComponent)) }
    }

    /// The real recordings folder; tests assert they never write there.
    static var realRecordingsFolder: URL { RecordingFiles.earlierFolder }

    static func permissions(_ url: URL) throws -> Int16 {
        let value = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        return try XCTUnwrap(value).int16Value & 0o777
    }

    /// Seconds taken by `body`.
    static func time(_ body: () throws -> Void) rethrows -> Double {
        let start = Date()
        try body()
        return Date().timeIntervalSince(start)
    }

    // MARK: Synthetic media

    /// One made-up camera/screen frame (BGRA) stamped at `pts`. `level(x)` gives the grey level
    /// of each column (default: black), so tests can tell left from right.
    static func sampleBuffer(pts: CMTime, width: Int = 64, height: Int = 48,
                             level: (Int) -> UInt8 = { _ in 0 }) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer)
        let pb = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(pb, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pb)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<height {
            for x in 0..<width {
                let v = level(x)
                let p = base + y * row + x * 4
                p[0] = v; p[1] = v; p[2] = v; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return try sampleBuffer(pts: pts, picture: pb)
    }

    /// One frame with this picture, stamped at `pts`.
    static func sampleBuffer(pts: CMTime, picture: CVPixelBuffer) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: picture, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: picture, formatDescription: try XCTUnwrap(format),
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    /// Grey level (0…255, green channel) at `point` in every frame of a video.
    static func brightness(of url: URL, at point: (x: Int, y: Int)) async throws -> [Int] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var values: [Int] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let pb = sample.imageBuffer else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
            values.append(Int(base[point.y * CVPixelBufferGetBytesPerRow(pb) + point.x * 4 + 1]))
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
        }
        return values
    }
}

/// Small, fast, repeatable random numbers (SplitMix64) so fuzz runs are the same every time.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
