import CryptoKit
import Foundation

/// Everything you need to post one finished video: the pictures, the texts and, if you want them,
/// the articles. It is saved with the cuts of that video. The app posts nothing by itself. It gets
/// all of it ready in one folder (see `PostFolder`), and you take it from there.
struct Post: Codable, Sendable, Equatable {
    /// Where you post, in the order that saves you work: each place needs a link from the one before it.
    enum Channel: String, Codable, Sendable, CaseIterable, Identifiable {
        case youTube, substack, x

        var id: String { rawValue }
        var name: String {
            switch self {
            case .youTube: "YouTube"
            case .substack: "Substack"
            case .x: "X"
            }
        }
        /// You can have an article written for it too.
        var takesArticles: Bool { self != .youTube }
    }

    /// One text, for one field in one of those places.
    enum Slot: String, Codable, Sendable, CaseIterable, Identifiable, CodingKeyRepresentable {
        case youTubeTitle, youTubeDescription, youTubeTags
        case substackTitle, substackSubtitle, substackPost, substackArticle
        case xPost, promo1, promo2, promo3, xArticleTitle, xArticle

        static let promos: [Slot] = [.promo1, .promo2, .promo3]

        var id: String { rawValue }
        var channel: Channel {
            switch self {
            case .youTubeTitle, .youTubeDescription, .youTubeTags: .youTube
            case .substackTitle, .substackSubtitle, .substackPost, .substackArticle: .substack
            case .xPost, .promo1, .promo2, .promo3, .xArticleTitle, .xArticle: .x
            }
        }
        var isInXArticle: Bool { self == .xArticleTitle || self == .xArticle }
        /// Claude writes it in Markdown, so it can have headings, lists and links.
        var hasMarkup: Bool { [.substackPost, .substackArticle, .xArticle].contains(self) }
        var isOneLine: Bool { [.youTubeTitle, .youTubeTags, .substackTitle, .substackSubtitle, .xArticleTitle].contains(self) }

        /// How long it can be, counted the way that place does it. nil when there is no limit that matters.
        var most: Int? {
            switch self {
            case .youTubeTitle: 100
            case .youTubeDescription: 5000
            case .youTubeTags: 500
            case .xPost, .promo1, .promo2, .promo3: XCount.most
            default: nil
            }
        }

        func length(of text: String) -> Int {
            switch self {
            // YouTube counts bytes here, so an accent or an emoji takes more room than a letter.
            case .youTubeDescription: text.utf8.count
            // The commas count, and so do the quotes that YouTube puts around a tag with a space in it.
            case .youTubeTags:
                Post.tags(in: text).enumerated().reduce(0) { $0 + $1.element.count + ($1.element.contains(" ") ? 2 : 0) + ($1.offset > 0 ? 1 : 0) }
            case .xPost, .promo1, .promo2, .promo3: XCount.length(of: text)
            default: text.count
            }
        }

        /// What this place wouldn't take, in plain words. nil when it is fine.
        func trouble(with text: String) -> String? {
            if channel == .youTube, text.contains(where: { "<>".contains($0) }) { return "YouTube doesn't take < and > here." }
            guard let most, length(of: text) > most else { return nil }
            let over = length(of: text) - most
            return channel == .x ? "\(over) over what X takes without Premium." : "\(over) too long for YouTube."
        }

        /// Safe to keep and to show.
        func checked(_ text: String) -> String { isOneLine ? CutCheck.plain(text, limit: 800) : CutCheck.text(text, limit: 60_000) }
    }

    /// A link that only exists once you have posted something. Until then there is a gap for it.
    enum Link: String, Codable, Sendable, CaseIterable, Identifiable, CodingKeyRepresentable {
        case youTube, substack, xArticle

        var id: String { rawValue }
        var name: String {
            switch self {
            case .youTube: "YouTube"
            case .substack: "Substack"
            case .xArticle: "X article"
            }
        }
        /// How it is written in a text until you have it.
        var gap: String { "[\(name) link]" }
    }

    /// The picture that people see before they press play.
    struct Picture: Codable, Sendable, Equatable {
        /// How it is put together, see `Thumbnail`.
        enum Design: String, Codable, Sendable, CaseIterable, Identifiable {
            /// Big words on your colour, with you next to them.
            case bold
            /// Your screen in a window, with you in front of it.
            case window
            /// One picture from the camera, with the words on it.
            case photo

            var id: String { rawValue }
            var name: String {
                switch self {
                case .bold: "Big words"
                case .window: "Your screen"
                case .photo: "One photo"
                }
            }
        }

        var design = Design.bold
        var words = ""
        /// Other ideas for the words.
        var ideas: [String] = []
        /// Which moment of the recording you see, in seconds. nil until the app has picked one.
        var face: Double?
        var screen: Double?
        /// The colour, or nil for the one that your video has.
        var accent: Look.Accent?
    }

    /// A file that the app put in the folder: what it is called there, and the fingerprint of what was in it.
    struct Written: Codable, Sendable, Equatable {
        var name: String
        var fingerprint: String
    }

    /// What the video is about, in a few words. The folder is called after it.
    var topic = ""
    /// What that folder is really called. Empty until it is there.
    var folder = ""
    var channels = Channel.allCases
    /// The places for which you want an article too.
    var articles: [Channel] = []
    /// The cut that the texts are about.
    var cut = 0
    var texts: [Slot: String] = [:]
    /// Other ideas for the title.
    var titles: [String] = []
    var picture = Picture()
    var links: [Link: String] = [:]
    /// The parts of the video that is in the folder, for under its description on YouTube.
    var chapters = ""
    /// What Claude says about it, and one thing that it asks of you.
    var said = ""
    var ask = ""
    /// What is in the folder by now. What you changed there yourself is never written over.
    var written: [String: Written] = [:]
    /// What the thumbnails in the folder show, see `Thumbnail.fingerprint`.
    var drawn = ""

    // MARK: - What belongs to it

    /// The texts that you need, in order. On Substack you have either a short post or an article.
    var slots: [Slot] {
        Slot.allCases.filter { slot in
            guard channels.contains(slot.channel) else { return false }
            return switch slot {
            case .substackPost: !articles.contains(.substack)
            case .substackArticle: articles.contains(.substack)
            case .xArticleTitle, .xArticle: articles.contains(.x)
            default: true
            }
        }
    }
    func slots(_ channel: Channel) -> [Slot] { slots.filter { $0.channel == channel } }

    var hasTexts: Bool { slots.contains { texts[$0] != nil } }

    /// What you call this text.
    static func name(of slot: Slot) -> String {
        switch slot {
        case .youTubeTitle, .substackTitle: "Title"
        case .youTubeDescription: "Description"
        case .youTubeTags: "Tags"
        case .substackSubtitle: "Subtitle"
        case .substackPost: "Post"
        case .substackArticle: "Article"
        case .xPost: "With the video"
        case .promo1: "Later the same day"
        case .promo2: "Two days later"
        case .promo3: "Four days later"
        case .xArticleTitle: "Title of the article"
        case .xArticle: "Article"
        }
    }

    /// The links that this post can use, in the order in which you get them.
    var usefulLinks: [Link] {
        Link.allCases.filter { link in
            switch link {
            case .youTube: channels.contains(.youTube)
            case .substack: channels.contains(.substack)
            case .xArticle: articles.contains(.x)
            }
        }
    }

    /// The links that a text still waits for.
    func missingLinks(in slots: [Slot]) -> [Link] {
        usefulLinks.filter { link in links[link] == nil && slots.contains { texts[$0]?.range(of: link.gap, options: .caseInsensitive) != nil } }
    }

    /// What only you can fill in, such as "[your result]". In a prompt such brackets are for your readers.
    func gaps(in slot: Slot) -> [String] {
        let text = texts[slot] ?? "", known = Link.allCases.map { $0.gap.lowercased() }
        let runs = slot.hasMarkup ? Markup.blocks(text).filter { $0.kind != .code }.flatMap(\.items).flatMap { $0 } : Markup.plainRuns(text)
        return runs.filter { $0.isGap && !$0.isCode && !known.contains($0.text.lowercased()) }.map(\.text)
    }

    // MARK: - Texts and links

    /// A text with your links in it. This is what you see and change.
    func shown(_ slot: Slot) -> String {
        links.reduce(texts[slot] ?? "") { $0.replacingOccurrences(of: $1.key.gap, with: $1.value, options: .caseInsensitive) }
    }

    /// What you copy. Under a description on YouTube come the parts of the video, and the lines that you always want there.
    func whole(_ slot: Slot, under footer: String = "") -> String {
        slot == .youTubeDescription ? [shown(slot), chapters, footer].filter { !$0.isEmpty }.joined(separator: "\n\n") : shown(slot)
    }

    /// Keeps a text that you changed. Your links become gaps again, so they never go to Claude, and another link can still take their place.
    mutating func set(_ slot: Slot, to text: String) {
        let text = links.sorted { $0.value.count > $1.value.count }.reduce(slot.checked(text)) { $0.replacingOccurrences(of: $1.value, with: $1.key.gap) }
        texts[slot] = text.isEmpty ? nil : text
    }

    /// The texts that nobody has written yet.
    var missing: [Slot] { slots.filter { texts[$0] == nil } }

    /// Puts what only you know in every place that waits for it.
    mutating func fill(_ gap: String, with words: String) {
        let words = CutCheck.plain(words, limit: 300)
        guard !words.isEmpty else { return }
        for slot in slots where gaps(in: slot).contains(gap) { texts[slot] = texts[slot]?.replacingOccurrences(of: gap, with: words) }
    }

    /// Takes one of the other ideas for the title, and keeps the one that was there as an idea.
    mutating func pick(title: String) {
        let old = shown(.youTubeTitle)
        titles = titles.compactMap { $0 != title ? $0 : (old.isEmpty ? nil : old) }
        set(.youTubeTitle, to: title)
    }

    static func tags(in text: String) -> [String] {
        text.split(whereSeparator: { ",\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// A link that you pasted, without what is only there to follow who clicks on it. nil when it isn't a link.
    static func link(_ text: String) -> String? {
        guard let url = Links.typed(text.trimmingCharacters(in: .whitespacesAndNewlines)), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), host.contains("."), !host.hasSuffix(".") else { return nil }
        let isX = ["x.com", "twitter.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        let kept = (parts.queryItems ?? []).filter { item in
            !isX && !item.name.hasPrefix("utm_") && !["si", "feature", "pp", "r", "s", "triedRedirect", "showWelcomeOnShare"].contains(item.name)
        }
        if kept.count != parts.queryItems?.count ?? 0 { parts.queryItems = kept.isEmpty ? nil : kept }
        return parts.string
    }

    /// Puts what Claude wrote in the place of what was there. Returns false when there was nothing in it that this post needs.
    @discardableResult
    mutating func take(_ reply: PostReply, only wanted: [Slot]? = nil) -> Bool {
        let new = reply.texts.filter { slots.contains($0.key) && wanted?.contains($0.key) ?? true }.mapValues { $0 }
        for (slot, text) in new { set(slot, to: text) }
        let isAll = wanted == nil
        if isAll, topic.isEmpty { topic = Project.clean(reply.topic) }
        let titles = Self.ideas(reply.titles, longest: 120), words = Self.ideas(reply.pictureWords, longest: 60)
        if isAll, !titles.isEmpty { self.titles = titles }
        if isAll, let first = words.first { (picture.words, picture.ideas) = (first, words) }
        return !new.isEmpty || isAll && !(titles.isEmpty && words.isEmpty)
    }

    private static func ideas(_ texts: [String], longest: Int) -> [String] {
        texts.map { CutCheck.plain($0, limit: longest) }.reduce(into: []) { all, text in
            if !text.isEmpty, !all.contains(text), all.count < 6 { all.append(text) }
        }
    }

    // MARK: - From a file

    /// Safe to use: odd values are left out or become the usual ones.
    var checked: Post {
        var post = self
        post.topic = Project.clean(topic)
        post.folder = PostFolder.isPlain(folder) ? folder : ""
        post.channels = Channel.allCases.filter(channels.contains)
        if post.channels.isEmpty { post.channels = Channel.allCases }
        post.articles = post.channels.filter { $0.takesArticles && articles.contains($0) }
        post.texts = Dictionary(uniqueKeysWithValues: texts.map { ($0.key, $0.key.checked($0.value)) }).filter { !$0.value.isEmpty }
        post.titles = Self.ideas(titles, longest: 120)
        post.picture.words = CutCheck.plain(picture.words, limit: 60)
        post.picture.ideas = Self.ideas(picture.ideas, longest: 60)
        for moment in [\Picture.face, \.screen] { if let t = picture[keyPath: moment], !t.isFinite || abs(t) > 86_400 { post.picture[keyPath: moment] = nil } }
        post.links = links.compactMapValues(Self.link)
        post.chapters = CutCheck.text(chapters, limit: 5000)
        post.said = CutCheck.plain(said, limit: 600)
        post.ask = CutCheck.plain(ask, limit: 300)
        post.written = written.filter { PostFolder.isPlain($0.value.name) }
        return post
    }
}

extension Post.Picture {
    private enum CodingKeys: String, CodingKey { case design, words, ideas, face, screen, accent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(design: c.value(.design, or: .bold), words: c.value(.words, or: ""), ideas: c.value(.ideas, or: []), face: c.value(.face, or: nil),
                  screen: c.value(.screen, or: nil), accent: c.value(.accent, or: nil))
    }
}

extension Post {
    private enum CodingKeys: String, CodingKey { case topic, folder, channels, articles, cut, texts, titles, picture, links, chapters, said, ask, written, drawn }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        /// A name that this version doesn't know is left out, and the rest stays.
        func known<Key: RawRepresentable<String> & Hashable>(_ key: CodingKeys) -> [Key: String] {
            c.value(key, or: [String: String]()).reduce(into: [:]) { all, pair in if let key = Key(rawValue: pair.key) { all[key] = pair.value } }
        }
        self.init(topic: c.value(.topic, or: ""), folder: c.value(.folder, or: ""), channels: c.value(.channels, or: Channel.allCases),
                  articles: c.value(.articles, or: []), cut: c.value(.cut, or: 0), texts: known(.texts), titles: c.value(.titles, or: []),
                  picture: c.value(.picture, or: Picture()), links: known(.links), chapters: c.value(.chapters, or: ""), said: c.value(.said, or: ""),
                  ask: c.value(.ask, or: ""), written: c.value(.written, or: [:]), drawn: c.value(.drawn, or: ""))
    }
}

/// How X counts the length of a post: a link always takes 23, an emoji 2, and most letters 1. These
/// are the rules of its own twitter-text library.
enum XCount {
    static let most = 280
    private static let aLink = 23
    private static let light: [ClosedRange<UInt32>] = [0...4351, 8192...8205, 8208...8223, 8242...8247]
    /// X also makes a link of an address without https. These are the endings that come up the most.
    private static let endings = "com|org|net|io|ai|dev|app|co|me|tv|be|ly|gg|so|sh|to|fm|xyz|info|blog|news|video|studio|design|tools|cloud|online|site|world|school|academy|edu|gov|uk|eu|de|nl|fr|es|it|ie|ch|at|se|no|dk|pl|ca|us|au|nz|za|in|jp|br"
    private static let link = #"(?i)https?://[^\s<>"]*[^\s<>"'.,;:!?()\[\]]|(?<![\p{L}\p{N}@._-])[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\.(?:"#
        + endings + #")(?![\p{L}\p{N}-])(?:/[^\s<>"]*[^\s<>"'.,;:!?()\[\]])?"#

    static func length(of text: String) -> Int {
        // A link that is still to come counts like one.
        let text = Post.Link.allCases.reduce(text) { $0.replacingOccurrences(of: $1.gap, with: Links.x.absoluteString, options: .caseInsensitive) }
            .precomposedStringWithCanonicalMapping
        var rest = text[...], length = 0
        while let found = rest.range(of: link, options: .regularExpression) {
            length += letters(rest[..<found.lowerBound]) + aLink
            rest = rest[found.upperBound...]
        }
        return length + letters(rest)
    }

    private static func letters(_ text: Substring) -> Int {
        text.reduce(0) { length, character in
            let parts = character.unicodeScalars
            if parts.contains(where: { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }) { return length + 2 }
            return length + parts.reduce(0) { length, part in length + (light.contains { $0.contains(part.value) } ? 1 : 2) }
        }
    }
}

/// What Claude wrote to go with a video. Anything missing or odd is left out.
struct PostReply: Decodable, Sendable, Equatable {
    var topic = ""
    var titles: [String] = []
    var pictureWords: [String] = []
    var texts: [Post.Slot: String] = [:]

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(topic: String = "", titles: [String] = [], pictureWords: [String] = [], texts: [Post.Slot: String] = [:]) {
        (self.topic, self.titles, self.pictureWords, self.texts) = (topic, titles, pictureWords, texts)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func list(_ name: String) -> [String]? { try? c.decode([String].self, forKey: Key(stringValue: name)) }
        func text(_ name: String) -> String? { (try? c.decode(String.self, forKey: Key(stringValue: name))) ?? list(name)?.joined(separator: ", ") }
        (topic, titles, pictureWords) = (text("topic") ?? "", list("titles") ?? [], list("pictureWords") ?? [])
        for slot in Post.Slot.allCases { texts[slot] = text(slot.rawValue).flatMap { slot.checked($0).isEmpty ? nil : slot.checked($0) } }
    }
}

/// A short code that changes as soon as anything in something does.
enum Fingerprint {
    static func of(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

extension DirectingFile {
    /// Of everything that you see and hear in a video. While it stays the same, the finished video is still the newest.
    func fingerprint(of video: Video) -> String {
        struct Seen: Encodable {
            var format: VideoFormat, cut: [Shot], pictures: [Broll], lines: [TakeLine], clips: [String], look: Look, captions: Bool, music: Music?
        }
        let shots = video.cut?.shots ?? [], used = Set(shots.map(\.line)), pictures = video.cut?.usableBroll.filter(\.use) ?? []
        let seen = Seen(format: video.format, cut: shots, pictures: pictures, lines: lines.filter { used.contains($0.id) },
                        clips: clips.filter { clip in used.contains(clip.id) || pictures.contains { $0.clip == clip.id } }.map(\.file),
                        look: look, captions: video.captions, music: video.music)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Fingerprint.of((try? encoder.encode(seen)) ?? Data())
    }
}
