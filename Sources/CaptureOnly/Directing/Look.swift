import Foundation

/// How the words in your videos look. It belongs to a recording, and the next one starts with it.
struct Look: Codable, Sendable, Equatable {
    enum Captions: String, Codable, Sendable, CaseIterable, Identifiable {
        /// On a dark plate, with the word being said in colour.
        case plate
        /// Straight on the picture.
        case clean
        /// The word being said gets a block of colour behind it.
        case block

        var id: String { rawValue }
        var name: String {
            switch self {
            case .plate: "Plate"
            case .clean: "Clean"
            case .block: "Block"
            }
        }
    }

    enum Titles: String, Codable, Sendable, CaseIterable, Identifiable {
        /// Thin lines and spaced capitals, like an instrument.
        case orbit
        /// Big heavy words that land one by one.
        case punch
        /// Small and calm.
        case quiet

        var id: String { rawValue }
        var name: String {
            switch self {
            case .orbit: "Orbit"
            case .punch: "Punch"
            case .quiet: "Quiet"
            }
        }
    }

    enum Accent: String, Codable, Sendable, CaseIterable, Identifiable {
        case ice, white, amber, lime, coral

        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        /// Red, green and blue, 0 to 1.
        var rgb: (Double, Double, Double) {
            switch self {
            case .ice: (0.49, 0.78, 1)
            case .white: (0.94, 0.94, 0.98)
            case .amber: (1, 0.77, 0.33)
            case .lime: (0.76, 0.95, 0.4)
            case .coral: (1, 0.5, 0.42)
            }
        }
    }

    /// The captions' font: one of the Mac's own by its short name, or a font's PostScript name.
    var font = "system"
    /// 1 is the usual size.
    var size = 1.0
    var capitals = false
    var captions = Captions.plate
    var titles = Titles.orbit
    /// Titles use the captions' font as well.
    var titlesMatch = false
    var accent = Accent.ice
    /// Your name and what you do. A full-size video shows them once.
    var name = ""
    var role = ""
    /// Soft sounds with titles, pictures and clicks.
    var sounds = false

    static let sizes: ClosedRange<Double> = 0.7...1.5

    /// Safe to use: odd values become the usual ones.
    var checked: Look {
        var look = self
        look.font = font.range(of: "^[A-Za-z0-9._ -]{1,100}$", options: .regularExpression) == nil ? "system" : font
        look.size = size.isFinite ? min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound) : 1
        look.name = CutCheck.plain(name, limit: 40)
        look.role = CutCheck.plain(role, limit: 60)
        return look
    }
}

extension Look {
    private enum CodingKeys: String, CodingKey { case font, size, capitals, captions, titles, titlesMatch, accent, name, role, sounds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(font: c.value(.font, or: "system"), size: c.value(.size, or: 1), capitals: c.value(.capitals, or: false),
                  captions: c.value(.captions, or: .plate), titles: c.value(.titles, or: .orbit), titlesMatch: c.value(.titlesMatch, or: false),
                  accent: c.value(.accent, or: .ice), name: c.value(.name, or: ""), role: c.value(.role, or: ""), sounds: c.value(.sounds, or: false))
    }
}
