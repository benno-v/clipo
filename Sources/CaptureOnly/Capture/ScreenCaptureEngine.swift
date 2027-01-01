import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Plain-language errors for capture and recording.
enum CaptureError: LocalizedError {
    case noDisplay
    case notCapturing
    case alreadyRecording
    case notRecording
    case writerFailed(String)
    case folderGone

    var errorDescription: String? {
        switch self {
        case .noDisplay: "Could not find a screen to record."
        case .notCapturing: "The screen preview is not running."
        case .alreadyRecording: "A recording is already in progress."
        case .notRecording: "There is no recording in progress."
        case .writerFailed(let reason): "Saving the video failed: \(reason)"
        case .folderGone: "The recording stopped, because its folder is gone. Was the drive disconnected? Connect it again, and what was recorded before that comes back by itself."
        }
    }
}

/// Captures one display (chosen in the Screen menu, main display by default) with ScreenCaptureKit (cursor hidden), shows frames in a
/// preview layer, and hands frames to a `RecordingWriter` while recording.
///
/// Thread safety:
/// - `stream` and the start/stop methods are only used on the main actor.
/// - `writer`, `picture` and frame handling live on `frameQueue`.
final class ScreenCaptureEngine: NSObject, @unchecked Sendable {
    /// Layer that shows the live picture. Put it in a view to see the preview.
    let previewLayer = AVSampleBufferDisplayLayer()

    /// Called (on the main actor) if macOS stops the stream unexpectedly (for example when the
    /// Screen Recording permission is turned off mid-recording). A recording that was running can
    /// still be stopped and saved.
    @MainActor var onUnexpectedStop: ((Error) -> Void)?

    private let frameQueue = DispatchQueue(label: "CaptureOnly.capture.frames")
    private let renderer: AVSampleBufferVideoRenderer

    @MainActor private var stream: SCStream?
    @MainActor private var outputSize: (width: Int, height: Int) = (0, 0)
    /// Where the captured display is and how big the video is. Set while capturing.
    @MainActor private(set) var geometry: CaptureGeometry?

    /// Only touched on `frameQueue`.
    private var writer: RecordingWriter?
    /// What the screen looks like now. macOS only sends a picture when something on it changes, so
    /// this one stays true until the next. Only touched on `frameQueue`.
    private var picture: CMSampleBuffer?

    @MainActor
    override init() {
        renderer = previewLayer.sampleBufferRenderer
        previewLayer.videoGravity = .resizeAspect
        super.init()
    }

    @MainActor var isCapturing: Bool { stream != nil }

    // MARK: - Capture

    /// Starts capturing a display (no recording yet, just preview): the one with `displayID`,
    /// or the main display if that one is not connected (or nil).
    @MainActor
    func startCapture(displayID: CGDirectDisplayID? = nil) async throws {
        guard stream == nil else { return }
        frameQueue.sync { picture = nil }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        let wanted = displayID.flatMap { id in content.displays.first(where: { $0.displayID == id }) }
        guard let display = wanted ?? content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }

        // Leave our own window out of the capture, so the preview does not show itself forever.
        let myPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        // Full-resolution (Retina) size, capped so H.264 can handle it.
        let scale = CGFloat(filter.pointPixelScale)
        var width = filter.contentRect.width * scale
        var height = filter.contentRect.height * scale
        let longest = max(width, height)
        let maxSide: CGFloat = 3840
        if longest > maxSide {
            width *= maxSide / longest
            height *= maxSide / longest
        }
        let pixelWidth = Int(width) / 2 * 2   // H.264 wants even sizes
        let pixelHeight = Int(height) / 2 * 2

        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        config.showsCursor = false
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 6

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frameQueue)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            newStream.startCapture { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        stream = newStream
        outputSize = (pixelWidth, pixelHeight)
        geometry = CaptureGeometry(
            displayID: display.displayID,
            displayFrame: CGDisplayBounds(display.displayID),
            pointPixelScale: Double(scale),
            videoWidth: pixelWidth,
            videoHeight: pixelHeight
        )
    }

    /// Stops capturing. Finishes any recording first.
    @MainActor
    func stopCapture() async {
        _ = try? await stopRecording()
        guard let current = stream else { return }
        stream = nil
        geometry = nil
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            current.stopCapture { _ in continuation.resume() }
        }
        frameQueue.sync { picture = nil }
        renderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    // MARK: - Recording

    @MainActor
    func startRecording(to url: URL) throws {
        guard isCapturing else { throw CaptureError.notCapturing }
        let newWriter = try RecordingWriter(url: url, width: outputSize.width, height: outputSize.height)
        try frameQueue.sync {
            if writer != nil { throw CaptureError.alreadyRecording }
            writer = newWriter
            // Start with the screen as it is now. Otherwise the video would only start at the next
            // change on screen, and what you say before that would have no picture.
            if let picture { newWriter.append(picture, at: Self.now) }
        }
    }

    /// How the running recording is doing: when its first picture was taken (host clock, in
    /// seconds), and why nothing more can be written, or nil when all is well.
    @MainActor
    var recordingState: (start: Double?, problem: String?) { frameQueue.sync { (writer?.startHostTime, writer?.problem) } }

    /// Writes down what the screen looks like now. macOS sends no pictures while nothing changes on
    /// it, and after a crash the video would end at the last one.
    func keepAlive() {
        frameQueue.async { [self] in
            if let picture { writer?.append(picture, at: Self.now) }
        }
    }

    /// Stops recording and returns the saved file.
    @MainActor
    func stopRecording() async throws -> FinishedRecording {
        // Detach the writer on the frame queue, so no frame is appended after this point.
        let finished: RecordingWriter? = frameQueue.sync {
            let current = writer
            writer = nil
            // The screen may not have changed for a while: its last picture lasts until now.
            if let picture { current?.append(picture, at: Self.now) }
            return current
        }
        guard let finished else { throw CaptureError.notRecording }
        return try await finished.finish()
    }

    /// The clock ScreenCaptureKit stamps its frames with.
    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }
}

// MARK: - ScreenCaptureKit callbacks (run on frameQueue)

extension ScreenCaptureEngine: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, Self.isCompleteFrame(sampleBuffer) else { return }

        picture = sampleBuffer
        writer?.append(sampleBuffer)

        // Show it in the preview right away, without waiting on timestamps.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        if renderer.status == .failed {
            renderer.flush()
        }
        renderer.enqueue(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.stream = nil
            self.onUnexpectedStop?(error)
        }
    }

    /// ScreenCaptureKit also sends "nothing changed" frames without a picture; skip those.
    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard
            let array = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let rawStatus = array.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete
    }
}
