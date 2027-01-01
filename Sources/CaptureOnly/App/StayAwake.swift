import Foundation

/// Keeps the Mac from dozing off for as long as this exists. Closing the lid still works.
final class StayAwake {
    private let activity: any NSObjectProtocol

    /// With `screen`, the screen stays on too. A screen that is off can't be recorded.
    init(_ why: String, screen: Bool = false) {
        activity = ProcessInfo.processInfo.beginActivity(options: screen ? [.userInitiated, .idleDisplaySleepDisabled] : .userInitiated, reason: why)
    }

    deinit { ProcessInfo.processInfo.endActivity(activity) }
}
