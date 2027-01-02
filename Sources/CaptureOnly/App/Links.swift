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

    /// Where you post a video and what goes with it. You are signed in there yourself, and the app never sees any of it.
    enum Posting {
        static let youTube = URL(string: "https://studio.youtube.com")!
        static let substack = URL(string: "https://substack.com")!
        static let x = URL(string: "https://x.com")!
        static let xArticles = URL(string: "https://x.com/compose/articles")!

        /// A new post on X with this text filled in. Nothing is posted until you press Post there.
        static func xPost(_ text: String) -> URL {
            var link = URLComponents(string: "https://x.com/intent/tweet")!
            link.queryItems = [URLQueryItem(name: "text", value: text)]
            // A website reads a + in an address as a space.
            link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return link.url!
        }
    }

    /// These only look like addresses, and nobody ever goes there. They are the names of the parts in every Word document (see `WordFile`).
    /// They are written out in full, because scripts/check-hidden.sh looks for each address in the app here.
    enum Word {
        static let text = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        static let kinds = "http://schemas.openxmlformats.org/package/2006/content-types"
        static let relations = "http://schemas.openxmlformats.org/package/2006/relationships"
        static let version = "http://schemas.microsoft.com/office/word"
    }

    /// An address the way people type it, also without its beginning. nil when it doesn't lead to a web page.
    static func typed(_ text: String) -> URL? { Markup.web(text.contains("://") ? text : "https://" + text) }

    /// A new chat in Claude with one line filled in. Nothing is sent until you press Return there.
    static func newChat(_ line: String, inApp: Bool) -> URL {
        var link = URLComponents(string: inApp ? "claude://claude.ai/new" : "https://claude.ai/new")!
        link.queryItems = [URLQueryItem(name: "q", value: line)]
        return link.url!
    }
}
