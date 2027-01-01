import Foundation

/// The only web addresses in the app. It can't go to them itself, because it has no internet access:
/// macOS opens them in the Claude app or in your browser, and only after you press a button.
enum Links {
    /// Where you get the Claude app.
    static let claudeApp = URL(string: "https://claude.com/download")!

    /// Where you can follow Benjamin Vermeulen, who makes the app. Nobody has to. The installer has the same links.
    static let youTube = URL(string: "https://www.youtube.com/@SIwithBen")!
    static let x = URL(string: "https://x.com/BenVermeulen")!
    static let substack = URL(string: "https://substack.com/@benjaminvermeulen")!
    /// Where everybody can help to make the app better.
    static let gitHub = URL(string: "https://github.com/benno-v/clipo")!

    /// A new chat in Claude with one line filled in. Nothing is sent until you press Return there.
    static func newChat(_ line: String, inApp: Bool) -> URL {
        var link = URLComponents(string: inApp ? "claude://claude.ai/new" : "https://claude.ai/new")!
        link.queryItems = [URLQueryItem(name: "q", value: line)]
        return link.url!
    }
}
