import Foundation

/// The folder with everything for one video, in the order in which you post it:
///
///     Ready to post/
///       Connect Claude to your files/
///         How to connect Claude to your files.mp4   called after its title
///         1 YouTube/    YouTube thumbnail.jpg, YouTube text.docx
///         2 Substack/   Substack thumbnail.jpg, Substack post.docx
///         3 X/          X thumbnail.jpg, X posts.docx, and for an article X article header.jpg, X article.docx
///
/// It follows what you change in the app. A document that you changed yourself stays as it is, and
/// the new one comes next to it with a number. What is no longer needed goes to the Bin.
enum PostFolder {
    /// Everything that can be in the folder.
    enum Role: String, CaseIterable, Sendable {
        case youTubePicture, youTubeText, substackPicture, substackText, xPicture, xPosts, xArticlePicture, xArticle

        static let pictures: [Role] = [.youTubePicture, .substackPicture, .xPicture, .xArticlePicture]
        /// The picture for the first place where you post.
        static func main(of post: Post) -> Role { pictures.first { $0.isWanted(in: post) } ?? .youTubePicture }

        var channel: Post.Channel {
            switch self {
            case .youTubePicture, .youTubeText: .youTube
            case .substackPicture, .substackText: .substack
            case .xPicture, .xPosts, .xArticlePicture, .xArticle: .x
            }
        }

        func isWanted(in post: Post) -> Bool {
            post.channels.contains(channel) && (self != .xArticle && self != .xArticlePicture || post.articles.contains(.x))
        }

        func name(in post: Post) -> String {
            switch self {
            case .youTubePicture, .substackPicture, .xPicture: "\(channel.name) thumbnail"
            case .youTubeText: "YouTube text"
            case .substackText: post.articles.contains(.substack) ? "Substack article" : "Substack post"
            case .xPosts: "X posts"
            case .xArticlePicture: "X article header"
            case .xArticle: "X article"
            }
        }

        var ending: String { Self.pictures.contains(self) ? ".jpg" : ".docx" }
    }

    /// The name under which a post remembers its video.
    static let video = "video"

    /// Called "1 YouTube" and so on, so Finder shows them in order.
    static func name(of channel: Post.Channel) -> String { "\((Post.Channel.allCases.firstIndex(of: channel) ?? 0) + 1) \(channel.name)" }

    /// Where the folder of this post is. nil when there is none (any more).
    static func place(of post: Post, in project: Project) -> URL? {
        let all = project.folder(.posts), folder = all.appendingPathComponent(post.folder, isDirectory: true)
        return isPlain(post.folder) && !RecordingFiles.isSymbolicLink(all) && Project.isFolder(folder) ? folder : nil
    }

    /// Something from the folder, when it is really there.
    static func file(_ role: Role, of post: Post, in project: Project) -> URL? { file(role.rawValue, in: name(of: role.channel) + "/", of: post, project) }
    static func film(of post: Post, in project: Project) -> URL? { file(video, in: "", of: post, project) }

    /// The thumbnail in such a folder, for the first place that has one.
    static func picture(in folder: URL) -> URL? {
        Post.Channel.allCases.map { folder.appendingPathComponent("\(name(of: $0))/\($0.name) thumbnail.jpg") }.first(where: Project.isFile)
    }

    private static func file(_ key: String, in home: String, of post: Post, _ project: Project) -> URL? {
        guard let folder = place(of: post, in: project), let name = post.written[key]?.name else { return nil }
        let file = folder.appendingPathComponent(home + name)
        return Project.isFile(file) ? file : nil
    }

    /// True for a name that can only mean something in the folder itself.
    static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 250 && CutCheck.plain(name, limit: 250) == name && !name.contains { "/:\\".contains($0) }
    }

    // MARK: - Bringing it up to date

    /// Puts everything in the folder that isn't there yet or has changed. A picture that wasn't drawn again stays as it
    /// is. What was done is kept in `post`, also when something goes wrong halfway. `usual` is what the folder is called
    /// until the video has a topic.
    static func update(_ post: inout Post, usual: String, video: (file: URL, fingerprint: String)?, pictures: [Role: Data], under footer: String, in project: Project,
                       bin: Bin) throws {
        let topic = [post.topic, Project.clean(usual)].first { !$0.isEmpty } ?? "Video"
        try project.check()
        try RecordingFiles.prepareRecordingsFolder(at: project.folder(.posts))
        var folder: URL
        if let old = place(of: post, in: project) {
            folder = isCalled(post.folder, topic) ? old : try Project.rename(old, to: topic)
        } else {
            folder = try Project.free(topic, in: project.folder(.posts))
            post.written = [:]
        }
        folder = try RecordingFiles.prepareRecordingsFolder(at: folder)
        post.folder = folder.lastPathComponent

        for role in Role.allCases {
            let home = folder.appendingPathComponent(name(of: role.channel), isDirectory: true)
            if role.isWanted(in: post) {
                guard let data = pictures[role] ?? document(role, post, under: footer) else { continue }
                try RecordingFiles.prepareRecordingsFolder(at: home)
                try put(data, as: role, in: home, &post, project, bin)
            } else if let old = post.written[role.rawValue] {
                let file = home.appendingPathComponent(old.name)
                if isUntouched(file, old) { try project.discard(file, into: bin) }
                post.written[role.rawValue] = nil
                // Only takes the folder away when there is nothing in it.
                rmdir(home.path)
            }
        }
        if let video { try put(video.file, video.fingerprint, in: folder, called: topic, &post, project, bin) }
    }

    private static func put(_ data: Data, as role: Role, in home: URL, _ post: inout Post, _ project: Project, _ bin: Bin) throws {
        let name = role.name(in: post), new = Fingerprint.of(data)
        var place: URL?
        if let old = post.written[role.rawValue] {
            let file = home.appendingPathComponent(old.name)
            if Project.isFile(file), old.fingerprint == new, isCalled(old.name, name, ending: role.ending) { return }
            if isUntouched(file, old) {
                if isCalled(old.name, name, ending: role.ending) { place = file } else { try project.discard(file, into: bin) }
            }
        }
        let file = try place ?? Project.free(name, in: home, ending: role.ending)
        try RecordingFiles.writeSafely(data, to: file)
        post.written[role.rawValue] = Post.Written(name: file.lastPathComponent, fingerprint: new)
    }

    /// A copy of the finished video takes no extra room on the drive of a Mac.
    private static func put(_ video: URL, _ fingerprint: String, in folder: URL, called topic: String, _ post: inout Post, _ project: Project, _ bin: Bin) throws {
        let title = Project.clean(post.shown(.youTubeTitle)), name = title.isEmpty ? topic : title, ending = "." + video.pathExtension
        let old = post.written[Self.video], file = old.map { folder.appendingPathComponent($0.name) }.flatMap { Project.isFile($0) ? $0 : nil }
        if let old, let file, old.fingerprint == fingerprint {
            guard !isCalled(old.name, name, ending: ending) else { return }
            post.written[Self.video]?.name = try Project.rename(file, to: name, ending: ending).lastPathComponent
            return
        }
        let half = project.folder(.posts).appendingPathComponent(Project.hidden(ending: ending))
        defer { try? FileManager.default.removeItem(at: half) }
        try FileManager.default.copyItem(at: video, to: half)
        if let file { try project.discard(file, into: bin) }
        let new = try Project.free(name, in: folder, ending: ending)
        try RecordingFiles.finalizePartial(half, to: new)
        post.written[Self.video] = Post.Written(name: new.lastPathComponent, fingerprint: fingerprint)
    }

    /// It has this name, or this name and a number because there was one already.
    private static func isCalled(_ name: String, _ wanted: String, ending: String = "") -> Bool {
        guard name.hasPrefix(wanted), name.hasSuffix(ending) else { return false }
        let rest = name.dropFirst(wanted.count).dropLast(ending.count)
        return rest.isEmpty || rest.first == " " && Int(rest.dropFirst()) != nil
    }

    /// It is still what the app put there.
    private static func isUntouched(_ file: URL, _ old: Post.Written) -> Bool {
        Project.isFile(file) && (try? JSONFileLimit.read(file, limit: JSONFileLimit.directingBytes)).map(Fingerprint.of) == old.fingerprint
    }

    // MARK: - The documents

    /// What is in a document, or nil for a picture or when there is no text for it yet.
    static func document(_ role: Role, _ post: Post, under footer: String) -> Data? {
        var file = WordFile(), isEmpty = true
        func add(_ slot: Post.Slot, under heading: String? = nil) {
            let text = post.whole(slot, under: footer)
            guard !text.isEmpty else { return }
            isEmpty = false
            if let heading { file.add(.middle, heading) }
            if slot.hasMarkup { file.add(Markup.blocks(text)) } else { file.add(lines: text) }
        }
        func add(_ slot: Post.Slot, as style: WordFile.Style) {
            guard !post.shown(slot).isEmpty else { return }
            isEmpty = false
            file.add(style, post.shown(slot))
        }
        switch role {
        case .youTubePicture, .substackPicture, .xPicture, .xArticlePicture: return nil
        case .youTubeText:
            for slot in post.slots(.youTube) { add(slot, under: Post.name(of: slot)) }
            let others = post.titles.filter { $0 != post.shown(.youTubeTitle) }
            if !isEmpty, !others.isEmpty {
                file.add(.middle, "Other ideas for the title")
                file.add(lines: others.joined(separator: "\n"))
            }
        case .xPosts:
            for slot in post.slots(.x) where !slot.isInXArticle { add(slot, under: Post.name(of: slot)) }
        case .substackText:
            add(.substackTitle, as: .title)
            add(.substackSubtitle, as: .subtitle)
            add(post.articles.contains(.substack) ? .substackArticle : .substackPost)
        case .xArticle:
            add(.xArticleTitle, as: .title)
            add(.xArticle)
        }
        return isEmpty ? nil : file.data
    }
}
