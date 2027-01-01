import Foundation

/// Music that comes with the app. It was made for the app by scripts/make-music.py, so there is
/// nothing to license and nothing for YouTube to claim.
struct Bed: Sendable, Equatable, Identifiable {
    static let prefix = "app:"

    /// "app:drift"
    let id: String
    let name: String
    let about: String
    /// Where the next round begins. What is left of the file rings out under it.
    let loop: Double

    static let all = [
        Bed(id: "app:drift", name: "Drift", about: "Slow and warm, no beat", loop: 48),
        Bed(id: "app:orbit", name: "Orbit", about: "Light, with a soft pulse", loop: 48),
        Bed(id: "app:ascent", name: "Ascent", about: "A steady beat that moves things along", loop: 48),
    ]

    static func named(_ id: String) -> Bed? { all.first { $0.id == id } }

    /// The file inside the app. nil when the app wasn't packaged with make-app.sh.
    var url: URL? { Bundle.main.url(forResource: String(id.dropFirst(Self.prefix.count)), withExtension: "m4a", subdirectory: "Music") }
}
