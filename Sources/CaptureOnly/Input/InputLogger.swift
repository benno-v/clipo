import AppKit
import CoreGraphics
import CoreMedia

/// Records cursor positions and mouse button presses while a recording runs.
///
/// Uses AppKit's event monitors: a global one for the mouse in other apps and a local one for
/// our own windows. Mouse moves, drags and button presses need no extra macOS permission
/// (only keyboard events would), so the app never asks for Input Monitoring. Keystrokes are
/// never watched or recorded.
///
/// Every event is stamped with the host clock (the same clock ScreenCaptureKit uses for
/// video frame times), so `finish(videoStartHostTime:)` can line events up with the video.
@MainActor
final class InputLogger {
    enum Method: String {
        /// Older recordings may say "eventTap" in their cursor log; new ones always use this.
        case appKitMonitor
    }

    private struct RawSample {
        var host: Double
        var point: CGPoint
    }

    private struct RawClick {
        var host: Double
        var point: CGPoint
        var buttonNumber: Int
        var isDown: Bool
    }

    private(set) var method: Method?
    private var geometry: CaptureGeometry?
    private var startedAt = Date()
    private var samples: [RawSample] = []
    private var clicks: [RawClick] = []

    /// The AppKit monitor tokens. `nonisolated(unsafe)` only so `deinit` can remove them; they
    /// are otherwise only touched on the main actor.
    nonisolated(unsafe) private var monitors: [Any] = []
    /// Our windows whose "send me mouse moves" setting was switched on while logging, with the
    /// value to put back afterwards.
    private var windowsToRestore: [(window: NSWindow, accepted: Bool)] = []

    var isRunning: Bool { method != nil }

    /// Monitors hold this logger only weakly, and any left are removed here, so they can never
    /// outlive it.
    deinit {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Starts logging.
    func start(geometry: CaptureGeometry) {
        stopListening()
        self.geometry = geometry
        startedAt = Date()
        samples = []
        clicks = []
        samples.reserveCapacity(60 * 60 * 2)

        // Where the cursor is right now, so there is a position from the very start.
        if let now = CGEvent(source: nil)?.location {
            record(point: now)
        }

        startAppKitMonitors()
        method = .appKitMonitor
    }

    /// Stops logging and builds the log, with times measured from the first video frame.
    func finish(videoStartHostTime: Double) -> CursorLog? {
        let usedMethod = method
        stopListening()
        guard let geometry, let usedMethod else { return nil }

        let frame = geometry.displayFrame
        func local(_ p: CGPoint) -> (Double, Double) {
            (Double(p.x - frame.minX), Double(p.y - frame.minY))
        }

        let logSamples = samples.map { raw -> CursorLog.Sample in
            let (x, y) = local(raw.point)
            return CursorLog.Sample(t: raw.host - videoStartHostTime, x: x, y: y)
        }
        let logClicks = clicks.map { raw -> CursorLog.Click in
            let (x, y) = local(raw.point)
            let button: CursorLog.Button = switch raw.buttonNumber {
            case 0: .left
            case 1: .right
            default: .other
            }
            return CursorLog.Click(
                t: raw.host - videoStartHostTime, x: x, y: y,
                button: button, phase: raw.isDown ? .down : .up, buttonNumber: raw.buttonNumber
            )
        }

        return CursorLog(
            recordedAt: startedAt,
            source: usedMethod.rawValue,
            display: .init(
                id: geometry.displayID,
                width: Double(frame.width),
                height: Double(frame.height),
                scale: geometry.pointPixelScale
            ),
            video: .init(width: geometry.videoWidth, height: geometry.videoHeight),
            samples: logSamples,
            clicks: logClicks
        )
    }

    /// Stops listening without building a log (e.g. when a recording failed).
    func cancel() {
        stopListening()
    }

    // MARK: - Recording events

    private static var hostNow: Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    /// True if `point` (global CG coordinates) lies on the display being recorded. Mouse moves
    /// and clicks anywhere else (for example on a second monitor that is not recorded) are not
    /// logged: the cursor log only holds what happens on the recorded screen.
    nonisolated static func isOnRecordedDisplay(_ point: CGPoint, frame: CGRect) -> Bool {
        point.x.isFinite && point.y.isFinite && frame.contains(point)
    }

    private func isOnRecordedDisplay(_ point: CGPoint) -> Bool {
        guard let geometry else { return false }
        return Self.isOnRecordedDisplay(point, frame: geometry.displayFrame)
    }

    private func record(point: CGPoint) {
        guard isOnRecordedDisplay(point) else { return }
        samples.append(RawSample(host: Self.hostNow, point: point))
    }

    private func record(click point: CGPoint, buttonNumber: Int, isDown: Bool) {
        guard isOnRecordedDisplay(point) else { return }
        let host = Self.hostNow
        samples.append(RawSample(host: host, point: point))
        clicks.append(RawClick(host: host, point: point, buttonNumber: buttonNumber, isDown: isDown))
    }

    /// `location` is in global CG coordinates (top-left origin).
    private func handle(type: CGEventType, location: CGPoint, buttonNumber: Int) {
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            record(point: location)
        case .leftMouseDown:
            record(click: location, buttonNumber: 0, isDown: true)
        case .leftMouseUp:
            record(click: location, buttonNumber: 0, isDown: false)
        case .rightMouseDown:
            record(click: location, buttonNumber: 1, isDown: true)
        case .rightMouseUp:
            record(click: location, buttonNumber: 1, isDown: false)
        case .otherMouseDown:
            record(click: location, buttonNumber: buttonNumber, isDown: true)
        case .otherMouseUp:
            record(click: location, buttonNumber: buttonNumber, isDown: false)
        default:
            break
        }
    }

    // MARK: - AppKit monitors

    private func startAppKitMonitors() {
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp,
        ]
        // Events in other apps.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(nsEvent: event) }
        }) {
            monitors.append(global)
        }
        // Events in our own windows (global monitors do not see those). Those windows are left out
        // of the picture, so a click there, such as on Stop, would point at nothing. Only where the
        // pointer went is logged.
        if let localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let place = event.cgEvent?.location { self?.record(point: place) }
            }
            return event
        }) {
            monitors.append(localMonitor)
        }
        // Our windows only get plain mouse moves (not drags or clicks) when they ask for them.
        windowsToRestore = NSApp.windows.map { ($0, $0.acceptsMouseMovedEvents) }
        for window in NSApp.windows {
            window.acceptsMouseMovedEvents = true
        }
    }

    private func handle(nsEvent event: NSEvent) {
        guard let cgEvent = event.cgEvent else { return }
        handle(type: cgEvent.type, location: cgEvent.location, buttonNumber: event.buttonNumber)
    }

    // MARK: - Cleanup

    /// You pressed Stop. Nothing that the mouse does after this is logged. `finish` makes the log.
    func letGo() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors = []
        for (window, accepted) in windowsToRestore {
            window.acceptsMouseMovedEvents = accepted
        }
        windowsToRestore = []
    }

    private func stopListening() {
        letGo()
        method = nil
    }
}
