import Foundation

/// One sound input the user can pick (built-in microphone, USB or wireless receiver such as a
/// Rode Wireless GO II, an audio interface…). `id` is the device's stable unique ID from macOS;
/// `name` is only for showing.
struct AudioInputDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Where the list of sound inputs comes from. The real one asks macOS (`SystemAudioInputDevices`);
/// tests pass a made-up list, so they never need a microphone or its permission.
protocol AudioInputDeviceListing {
    func audioInputDevices() -> [AudioInputDevice]
}

/// Remembers the chosen microphone between launches, by its unique ID (not its name, which can
/// change or be shared by two devices). The last known name is kept only to say plainly which
/// microphone is missing. Stored in the app's own preferences (UserDefaults), never in a recording.
struct MicrophonePreference {
    static let deviceIDKey = "recorder.micDeviceID"
    static let deviceNameKey = "recorder.micDeviceName"
    /// Longer values are not real device IDs or names (a damaged or planted preference) and are ignored.
    static let maxStoredLength = 512

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved choice. `id` nil = Off (also the very first launch).
    func load() -> (id: String?, name: String?) {
        // Only real text counts (`string(forKey:)` would also turn a stored number into text).
        guard let id = defaults.object(forKey: Self.deviceIDKey) as? String, Self.isUsable(id) else { return (nil, nil) }
        let name = (defaults.object(forKey: Self.deviceNameKey) as? String).flatMap { Self.isUsable($0) ? $0 : nil }
        return (id, name)
    }

    /// Saves the choice; `id` nil = Off.
    func save(id: String?, name: String?) {
        guard let id, Self.isUsable(id) else {
            defaults.removeObject(forKey: Self.deviceIDKey)
            defaults.removeObject(forKey: Self.deviceNameKey)
            return
        }
        defaults.set(id, forKey: Self.deviceIDKey)
        if let name, Self.isUsable(name) {
            defaults.set(name, forKey: Self.deviceNameKey)
        } else {
            defaults.removeObject(forKey: Self.deviceNameKey)
        }
    }

    private static func isUsable(_ text: String) -> Bool {
        !text.isEmpty && text.count <= maxStoredLength
    }
}

/// The microphone choice, as pure logic (no macOS calls, so it is fully testable).
///
/// Rules:
/// - `selectedID` is what is shown in the menu AND what is recorded: always one of `devices`,
///   or nil (Off). It never silently becomes a different device.
/// - The saved choice (`savedID`) is kept even while its device is unplugged. If it is missing,
///   the microphone shows Off with a plain note; when it comes back (and nothing is being
///   recorded) it is picked again, with a note saying so.
/// - While recording (`locked`), the choice never changes.
struct MicrophoneChooser: Equatable {
    private(set) var devices: [AudioInputDevice] = []
    /// The microphone that is shown and recorded; nil = Off.
    private(set) var selectedID: String?
    /// The remembered choice (may be unplugged right now); nil = Off.
    private(set) var savedID: String?
    /// Last known name of the remembered choice, for messages only.
    private(set) var savedName: String?
    /// Plain-language note about the choice (missing, unplugged, back again), or nil.
    private(set) var notice: String?

    init(savedID: String?, savedName: String?) {
        self.savedID = savedID
        self.savedName = savedName
    }

    var selectedDevice: AudioInputDevice? {
        selectedID.flatMap { id in devices.first { $0.id == id } }
    }

    /// True when a remembered microphone is missing and the menu shows Off because of that.
    var isWaitingForSavedDevice: Bool {
        savedID != nil && selectedID == nil
    }

    /// Takes a fresh device list (at launch, on Refresh, or when a device is plugged in or out).
    mutating func update(devices newDevices: [AudioInputDevice], locked: Bool) {
        var seen = Set<String>()
        devices = newDevices.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }

        if let saved = savedID, let device = devices.first(where: { $0.id == saved }) {
            savedName = device.name
        }
        if locked { return }

        if let selected = selectedID, !devices.contains(where: { $0.id == selected }) {
            // The microphone in use was unplugged: show Off, never another device.
            selectedID = nil
            notice = Self.missingMessage(name: savedName)
            return
        }
        if selectedID == nil, let saved = savedID {
            if devices.contains(where: { $0.id == saved }) {
                let wasMissing = notice != nil
                selectedID = saved
                notice = wasMissing ? Self.backAgainMessage(name: savedName) : nil
            } else {
                notice = Self.missingMessage(name: savedName)
            }
        }
    }

    /// The user picks a microphone (nil = Off). Returns false (and changes nothing) for a device
    /// that is not in the list, or while recording.
    @discardableResult
    mutating func choose(_ id: String?, locked: Bool = false) -> Bool {
        guard !locked else { return false }
        guard let id else {
            selectedID = nil
            savedID = nil
            savedName = nil
            notice = nil
            return true
        }
        guard let device = devices.first(where: { $0.id == id }) else { return false }
        selectedID = device.id
        savedID = device.id
        savedName = device.name
        notice = nil
        return true
    }

    /// A device name made safe to show in one line: no control characters, not too long.
    static func displayName(_ name: String?) -> String? {
        guard let name else { return nil }
        let cleaned = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(Character.init)).trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        return cleaned.count > 80 ? String(cleaned.prefix(80)) + "…" : cleaned
    }

    static func missingMessage(name: String?) -> String {
        let which = displayName(name).map { "Your chosen microphone “\($0)”" } ?? "Your chosen microphone"
        return "\(which) is not connected, so the microphone is set to Off and no sound will be recorded. "
            + "Plug it in (it is then picked again by itself), or choose another microphone."
    }

    static func backAgainMessage(name: String?) -> String {
        let which = displayName(name).map { "“\($0)”" } ?? "Your chosen microphone"
        return "\(which) is connected again and selected."
    }
}
