import AppKit
import AVFoundation

/// Checks and requests the macOS "Microphone" permission. Asked when the user picks a microphone
/// (or starts a recording with one picked), and once before the app plays or reads any sound;
/// listing the microphones needs no permission.
enum MicrophonePermission {
    enum State: Equatable {
        case allowed
        /// Never asked yet: asking shows the macOS prompt.
        case notAsked
        /// Said no, or blocked (e.g. by Screen Time or a company profile).
        case denied
    }

    static var state: State {
        state(for: AVCaptureDevice.authorizationStatus(for: .audio))
    }

    /// Restricted (Screen Time, a company profile) and any future unknown answer count as
    /// denied, so the microphone is never touched without a clear "allowed".
    static func state(for status: AVAuthorizationStatus) -> State {
        switch status {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Shows the macOS prompt the first time; afterwards returns the earlier answer at once.
    static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// With headphones that can also record, macOS asks for the microphone by itself as soon as the app plays or
    /// reads a sound. Everything with sound then waits for your answer, and after two minutes without one the app
    /// stopped. So the app asks before that. True until you have answered.
    static var comesFirst: Bool {
        // Without this text in Info.plist macOS would stop the app when it asks.
        state == .notAsked && Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
    }

    static func askFirst() async { if comesFirst { _ = await request() } }

    /// Opens System Settings at Privacy & Security > Microphone.
    @MainActor
    static func openSystemSettings() {
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    static let deniedMessage = """
        \(Brand.name) is not allowed to use the microphone, so no sound will be recorded. \
        Screen recording (and the webcam) still work. To record sound: System Settings > Privacy & Security > \
        Microphone, switch on \(Brand.name), then quit and reopen the app.
        """
}
