@preconcurrency import AVFoundation

/// Saves what there is when a recording ends badly: a crash, a power cut, a full drive or a drive
/// that was unplugged. The files are written in pieces, so all but the last seconds still open.
enum Rescue {
    /// Call before the writer starts. The first piece is short, so even a recording of a few seconds
    /// opens. Ten seconds for the others is what Apple advises for external drives.
    static func writeInPieces(_ writer: AVAssetWriter) {
        writer.initialMovieFragmentInterval = CMTime(value: 1, timescale: 1)
        writer.movieFragmentInterval = CMTime(value: 10, timescale: 1)
    }

    /// What macOS says about it, as a sentence.
    static func words(for error: any Error) -> String {
        if (error as? AVError)?.code == .diskFull { return "The drive is full." }
        let words = error.localizedDescription
        return words.hasSuffix(".") ? words : words + "."
    }

    /// True when there is at least a second of picture or sound in it.
    static func opens(_ url: URL) async -> Bool {
        guard !RecordingFiles.isSymbolicLink(url), FileManager.default.fileExists(atPath: url.path) else { return false }
        let asset = AVURLAsset(url: url)
        let pictures = try? await asset.loadTracks(withMediaType: .video), sound = try? await asset.loadTracks(withMediaType: .audio)
        guard pictures?.isEmpty == false || sound?.isEmpty == false, let seconds = try? await asset.load(.duration).seconds else { return false }
        return seconds.isFinite && seconds >= 1
    }

    /// Finishes recordings that were cut off the last time, in all projects of this folder. Returns
    /// the projects that got one back. What can't be opened keeps its unfinished name, for
    /// `Project.tidy`.
    static func recordings(in work: URL) async -> [Project] {
        var saved: [Project] = []
        for project in Project.all(in: work) {
            for (partial, whole, isScreen) in project.unfinished {
                guard await opens(partial), (try? RecordingFiles.finalizePartial(partial, to: whole)) != nil else { continue }
                if isScreen { saved.append(project) }
            }
        }
        return saved
    }
}
