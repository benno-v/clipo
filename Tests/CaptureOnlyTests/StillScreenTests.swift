import AVFoundation
import XCTest
@testable import CaptureOnly

/// macOS only sends a picture when something on screen changes. A still screen has to be recorded
/// as well, from Start to Stop.
final class StillScreenTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws { folder = try RedTeam.makeTempFolder("still-screen") }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 90_000) }

    private func picture(_ level: UInt8, at seconds: Double) throws -> CMSampleBuffer {
        try RedTeam.sampleBuffer(pts: time(seconds), width: 320, height: 200) { _ in level }
    }

    func testAStillScreenIsRecordedFromStartToStop() async throws {
        let writer = try RecordingWriter(url: folder.appendingPathComponent("Recording S.mov"), width: 320, height: 200)
        // The screen last changed 40 seconds before the recording starts, and doesn't change during it.
        let before = try picture(200, at: 160)
        writer.append(before, at: time(200))
        writer.append(before, at: time(203))
        let finished = try await writer.finish()
        XCTAssertEqual(finished.startHostTime, 200, accuracy: 0.001)
        let length = try await AVURLAsset(url: finished.url).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.05)
        let shown = try await RedTeam.brightness(of: finished.url, at: (100, 100))
        XCTAssertEqual(shown.count, 2)
        XCTAssertTrue(shown.allSatisfy { abs($0 - 200) < 15 }, "\(shown)")
    }

    /// A picture taken just before Start can arrive just after it. It shows a real change, so it counts.
    func testAPictureThatArrivesLateIsKeptAndNothingBreaks() async throws {
        let writer = try RecordingWriter(url: folder.appendingPathComponent("Recording L.mov"), width: 320, height: 200)
        writer.append(try picture(230, at: 160), at: time(200))
        writer.append(try picture(30, at: 199.99))
        writer.append(try picture(120, at: 201))
        let finished = try await writer.finish()
        XCTAssertEqual(finished.startHostTime, 200, accuracy: 0.001)
        let shown = try await RedTeam.brightness(of: finished.url, at: (100, 100))
        XCTAssertEqual(shown.count, 3)
        for (level, wanted) in zip(shown, [230, 30, 120]) { XCTAssertEqual(level, wanted, accuracy: 15) }
    }
}
