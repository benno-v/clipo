import AppKit
import CoreGraphics

/// One screen (display) the user can pick to record.
struct DisplayInfo: Identifiable, Hashable, Sendable {
    /// macOS's number for the display while it is connected. Can change after a restart or
    /// re-plugging, so the choice is remembered by `key` instead.
    let id: CGDirectDisplayID
    /// Stays the same for the same physical screen: maker, model and serial number.
    let key: String
    /// For example "Built-in Retina Display" or "DELL U2720Q".
    let name: String
    /// Size in points, for telling two identical monitors apart.
    let width: Int
    let height: Int
    /// True for the main display (the one with the menu bar).
    let isMain: Bool

    /// What the Screen menu shows, for example "DELL U2720Q (2560 × 1440)".
    var label: String {
        let size = "\(width) × \(height)"
        return isMain ? "\(name) (\(size), main)" : "\(name) (\(size))"
    }

    /// The stable key for a display: maker, model and serial number. Two identical monitors
    /// without serial numbers get the same key; the chooser then picks the first of them.
    static func stableKey(vendor: UInt32, model: UInt32, serial: UInt32) -> String {
        "\(vendor)-\(model)-\(serial)"
    }
}

/// Lists the connected displays. Reading this list records nothing and needs no permission.
enum DisplayList {
    @MainActor
    static func connectedDisplays() -> [DisplayInfo] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(min(count, 32)))
        var filled: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &filled) == .success else { return [] }
        let mainID = CGMainDisplayID()

        // Friendly names come from NSScreen, matched by display number.
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[CGDirectDisplayID(number.uint32Value)] = screen.localizedName
            }
        }

        return ids.prefix(Int(filled)).compactMap { id -> DisplayInfo? in
            // A display that mirrors another one shows the same picture: list only the original.
            if CGDisplayIsInMirrorSet(id) != 0, CGDisplayMirrorsDisplay(id) != 0 { return nil }
            let bounds = CGDisplayBounds(id)
            let name = names[id].flatMap { DisplayChooser.cleanName($0) } ?? (CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display")
            return DisplayInfo(
                id: id,
                key: DisplayInfo.stableKey(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                                           serial: CGDisplaySerialNumber(id)),
                name: name,
                width: Int(bounds.width.rounded()),
                height: Int(bounds.height.rounded()),
                isMain: id == mainID
            )
        }
    }
}

/// Decides which display to record. Pure logic, so it can be tested without real screens.
enum DisplayChooser {
    /// The display to record: the remembered one if it is connected (by its stable key, then by
    /// its number), otherwise the main display, otherwise the first one. nil only when the list
    /// is empty.
    static func choose(savedKey: String?, savedID: CGDirectDisplayID?, from displays: [DisplayInfo]) -> DisplayInfo? {
        if let savedKey, let match = displays.first(where: { $0.key == savedKey }) {
            // Two identical monitors share a key: prefer the one with the remembered number.
            if let savedID, let exact = displays.first(where: { $0.key == savedKey && $0.id == savedID }) {
                return exact
            }
            return match
        }
        if savedKey == nil, let savedID, let match = displays.first(where: { $0.id == savedID }) {
            return match
        }
        return displays.first(where: \.isMain) ?? displays.first
    }

    /// True if a screen was remembered but is not connected now (the main screen is used instead).
    static func rememberedIsMissing(savedKey: String?, from displays: [DisplayInfo]) -> Bool {
        guard let savedKey else { return false }
        return !displays.contains(where: { $0.key == savedKey })
    }

    /// A display name that is safe to show: one line, no control characters, at most 60 characters.
    static func cleanName(_ raw: String) -> String? {
        let scalars = raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        return cleaned.count > 60 ? String(cleaned.prefix(60)) + "…" : cleaned
    }
}
