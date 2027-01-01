import AVFoundation
import CoreVideo
import XCTest
@testable import CaptureOnly

/// Part 4: permission boundaries, without touching the real privacy settings (TCC), the camera
/// or the screen. The permission answers are passed in as plain values, and the recording
/// writers are fed made-up frames, to check what happens when a permission is missing or is
/// taken away in the middle of a recording.
final class RedTeamPermissionTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("permissions")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: folder)
    }

    // MARK: Camera

    func testCameraStatusMapping() throws {
        XCTAssertEqual(CameraPermission.state(for: .authorized), .allowed)
        XCTAssertEqual(CameraPermission.state(for: .notDetermined), .notAsked)
        XCTAssertEqual(CameraPermission.state(for: .denied), .denied)
        XCTAssertEqual(CameraPermission.state(for: .restricted), .denied, "Screen Time / company profile")
        let future = try XCTUnwrap(AVAuthorizationStatus(rawValue: 99))
        XCTAssertEqual(CameraPermission.state(for: future), .denied, "an unknown answer never counts as allowed")
    }

    func testPlainLanguageMessages() {
        let screenSteps = ScreenPermission.steps.joined(separator: " ")
        for message in [CameraPermission.deniedMessage, screenSteps, ScreenPermission.switchIsOnAlready, RecorderModel.stoppedEarlyMessage,
                        WebcamError.noCamera.localizedDescription] {
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("TCC") || message.contains("kTCC") || message.contains("Error Domain"), message)
        }
        XCTAssertTrue(CameraPermission.deniedMessage.contains("System Settings"))
        XCTAssertTrue(CameraPermission.deniedMessage.contains("Screen recording still works"))
        XCTAssertTrue(screenSteps.contains("System Settings") && screenSteps.contains("quit"), "it only works after opening the app again")
        XCTAssertTrue(RecorderModel.stoppedEarlyMessage.contains("was saved"))
    }

    // MARK: Screen Recording

    func testCaptureErrorOutcomes() {
        typealias Phase = RecorderModel.Phase
        let phases: [Phase] = [.checkingPermission, .needsPermission, .starting, .stopped, .previewing, .recording, .saving]
        for phase in phases {
            // Declined, or the permission is missing / was revoked: always the permission panel, no raw error.
            for (declined, allowed) in [(true, true), (true, false), (false, false)] {
                let outcome = RecorderModel.outcome(afterCaptureError: declined, screenAllowed: allowed, phase: phase)
                XCTAssertEqual(outcome.phase, .needsPermission)
                XCTAssertFalse(outcome.showError)
            }
            // Allowed but something else went wrong: the error is shown; a failed start ends "stopped".
            let other = RecorderModel.outcome(afterCaptureError: false, screenAllowed: true, phase: phase)
            XCTAssertTrue(other.showError)
            XCTAssertEqual(other.phase, phase == .starting ? .stopped : phase)
        }
    }

    // MARK: Recording stopped mid-way (permission revoked): finished or removed, never half-left

    private func frame(_ pts: CMTime, width: Int = 64, height: Int = 48) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer)
        let pb = try XCTUnwrap(pixelBuffer)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: try XCTUnwrap(format),
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    func testScreenRecordingStoppedBeforeAnyFrameLeavesNothing() async throws {
        let url = folder.appendingPathComponent("Recording A.mov")
        let writer = try RecordingWriter(url: url, width: 64, height: 48)
        do {
            _ = try await writer.finish()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No video frames"), error.localizedDescription)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])
    }

    func testScreenRecordingStoppedMidwayIsFinishedOwnerOnly() async throws {
        let url = folder.appendingPathComponent("Recording B.mov")
        let writer = try RecordingWriter(url: url, width: 64, height: 48)
        for i in 0..<10 {
            writer.append(try frame(CMTime(value: CMTimeValue(1000 + i), timescale: 30)))
            try await Task.sleep(for: .milliseconds(5))
        }
        let finished = try await writer.finish()
        XCTAssertEqual(finished.url, url)
        XCTAssertTrue(fm.fileExists(atPath: url.path))
        XCTAssertFalse(fm.fileExists(atPath: RecordingFiles.partialURL(for: url).path))
        XCTAssertEqual(try RedTeam.permissions(url), 0o600)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertGreaterThan(duration, 0)
    }

    func testWebcamRecordingCancelledOrEmptyLeavesNothing() async throws {
        let url = folder.appendingPathComponent("Recording C.webcam.mov")
        let cancelled = WebcamWriter(url: url)
        for i in 0..<5 {
            cancelled.append(try frame(.zero), hostTime: CMTime(value: CMTimeValue(500 + i), timescale: 30))
        }
        cancelled.cancel()   // e.g. the screen recording failed
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])

        let empty = WebcamWriter(url: url)   // camera permission taken away before the first frame
        do {
            _ = try await empty.finish()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No webcam frames"), error.localizedDescription)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [])
    }

    func testWebcamRecordingStoppedMidwayIsFinishedOwnerOnly() async throws {
        let url = folder.appendingPathComponent("Recording D.webcam.mov")
        let writer = WebcamWriter(url: url)
        for i in 0..<10 {
            writer.append(try frame(.zero), hostTime: CMTime(value: CMTimeValue(700 + i), timescale: 30))
            try await Task.sleep(for: .milliseconds(5))
        }
        writer.append(try frame(.zero), hostTime: .invalid)   // a broken timestamp is ignored
        let finished = try await writer.finish()
        XCTAssertTrue(fm.fileExists(atPath: finished.url.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        XCTAssertEqual(try RedTeam.permissions(url), 0o600)
    }

    // MARK: Input Monitoring

    @MainActor
    func testCursorLoggerWithoutStartOrPermissionGivesNoLog() {
        // The app uses AppKit mouse monitors, which need no Input Monitoring permission and never
        // see keystrokes. Without a started session there is simply no log (no crash).
        let logger = InputLogger()
        XCTAssertFalse(logger.isRunning)
        XCTAssertNil(logger.finish(videoStartHostTime: 0))
        logger.cancel()
        XCTAssertNil(logger.finish(videoStartHostTime: .nan))
    }
}
