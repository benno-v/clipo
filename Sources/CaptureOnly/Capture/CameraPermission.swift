import AppKit
import AVFoundation

/// Checks and requests the macOS "Camera" permission.
enum CameraPermission {
    enum State: Equatable {
        case allowed
        /// Never asked yet: asking shows the macOS prompt.
        case notAsked
        /// Said no, or blocked (e.g. by Screen Time or a company profile).
        case denied
    }

    static var state: State {
        state(for: AVCaptureDevice.authorizationStatus(for: .video))
    }

    /// Restricted (Screen Time, a company profile) and any future unknown answer count as
    /// denied, so the camera is never touched without a clear "allowed".
    static func state(for status: AVAuthorizationStatus) -> State {
        switch status {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Shows the macOS prompt the first time; afterwards returns the earlier answer at once.
    static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Opens System Settings at Privacy & Security > Camera.
    @MainActor
    static func openSystemSettings() {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    static let deniedMessage = """
        \(Brand.name) is not allowed to use the camera, so the webcam is off. \
        Screen recording still works. To turn the webcam on: System Settings > Privacy & Security > Camera, \
        switch on \(Brand.name), then quit and reopen the app.
        """
}
