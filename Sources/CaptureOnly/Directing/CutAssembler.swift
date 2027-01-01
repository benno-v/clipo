@preconcurrency import AVFoundation
import CoreImage
import Foundation

/// Tells the compositor what to draw during one shot, or during the glide into it.
final class ShotInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    /// Where the pictures come from.
    struct Tracks {
        var screen: CMPersistentTrackID
        var face: CMPersistentTrackID?
        var clip: CMPersistentTrackID?
        var clipTurn = CGImagePropertyOrientation.up
    }

    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let timeline: CutTimeline
    let index: Int
    let tracks: Tracks
    let renderer: FrameRenderer

    /// `shots` are the ones that can be seen: this one, and the one before it while it glides.
    init(timeline: CutTimeline, index: Int, shots: [RenderShot], range: CMTimeRange, tracks: Tracks, renderer: FrameRenderer) {
        self.timeline = timeline
        self.index = index
        timeRange = range
        self.tracks = tracks
        self.renderer = renderer
        var needed: [NSValue] = []
        if shots.contains(where: \.showsScreen) { needed.append(NSNumber(value: tracks.screen)) }
        if shots.contains(where: \.showsFace), let face = tracks.face { needed.append(NSNumber(value: face)) }
        if let clip = tracks.clip { needed.append(NSNumber(value: clip)) }
        requiredSourceTrackIDs = needed
    }
}

/// AVFoundation asks this for every frame, both while you watch and while the video is made.
final class CutCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    struct NoFrame: LocalizedError {
        var errorDescription: String? { "A frame of the video couldn't be made." }
    }

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? ShotInstruction,
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: NoFrame())
            return
        }
        autoreleasepool {
            let tracks = instruction.tracks
            let pictures = FrameRenderer.Pictures(screen: request.sourceFrame(byTrackID: tracks.screen),
                                                  face: tracks.face.flatMap { request.sourceFrame(byTrackID: $0) },
                                                  clip: tracks.clip.flatMap { request.sourceFrame(byTrackID: $0) }, clipTurn: tracks.clipTurn)
            instruction.renderer.draw(instruction.timeline, instruction.index, at: request.compositionTime.seconds, pictures, into: output)
        }
        request.finish(withComposedVideoFrame: output)
    }
}

/// A cut that can be played or exported. It only points at your files; they are never changed.
struct AssembledCut: @unchecked Sendable {
    var asset: AVMutableComposition
    var video: AVMutableVideoComposition
    var sound: AVMutableAudioMix?
    var timeline: CutTimeline

    @MainActor
    func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = video
        item.audioMix = sound
        item.audioTimePitchAlgorithm = .spectral
        return item
    }
}

/// What a video uses besides the recording: your clips, music and the look of the words.
struct Extras: Sendable {
    struct Song: Sendable, Equatable {
        var file: URL
        /// Where the app's own music starts again. nil for yours, which then fades from its end to its start.
        var loop: Double?
        var loudness: Double
    }

    var look = Look()
    var captions = true
    /// The files of your clips, by the clip's id.
    var clips: [String: URL] = [:]
    var song: Song?
    var sounds: [Soundtrack.Effect: URL] = [:]
}

enum CutAssembler {
    enum Problem: LocalizedError {
        case noPicture, empty
        var errorDescription: String? {
            switch self {
            case .noPicture: "The screen video in this recording couldn't be opened."
            case .empty: "There is nothing left in this cut."
            }
        }
    }

    private static let scale: CMTimeScale = 90_000
    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: scale) }

    /// A camera that starts or stops this close to a shot's edge shows its nearest picture there.
    private static let nearEnough = 0.5
    /// Each clip and sound gets a track of its own, numbered from here.
    private static let firstClip: CMPersistentTrackID = 100, firstClipSound: CMPersistentTrackID = 200,
                       firstSong: CMPersistentTrackID = 300, firstEffect: CMPersistentTrackID = 310

    static func assemble(_ timeline: CutTimeline, recording: DirectableRecording, mouse: MouseTrack, extras: Extras = Extras()) async throws -> AssembledCut {
        guard !timeline.shots.isEmpty else { throw Problem.empty }
        var timeline = timeline
        // A track stops working once its file is let go, so keep them all until the cut is made.
        var files: [AVURLAsset] = []
        defer { withExtendedLifetime(files) {} }
        func open(_ url: URL?) -> AVURLAsset? {
            let file = url.map { AVURLAsset(url: $0) }
            if let file { files.append(file) }
            return file
        }

        let composition = AVMutableComposition()
        guard let screenSource = try await open(recording.screen)?.loadTracks(withMediaType: .video).first,
              let screenTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1) else { throw Problem.noPicture }
        // The screen video only has a picture for each change. In older recordings it starts at the
        // first one and ends at the last one, so the nearest picture stays while you talk.
        try await fill(screenTrack, from: screenSource, with: stretches(timeline.shots, offset: 0), hold: .infinity)

        let faceSource = try? await open(recording.webcam)?.loadTracks(withMediaType: .video).first
        let faceRange = try? await faceSource?.load(.timeRange)
        for i in timeline.shots.indices {
            let line = timeline.shots[i].line, offset = recording.webcamOffset
            let covered = faceRange.map {
                line.start >= $0.start.seconds + offset - nearEnough && line.end <= $0.end.seconds + offset + nearEnough
            } ?? false
            if !covered, !line.isClip {
                // The camera was off, had stopped or hadn't started: show the screen instead.
                timeline.shots[i].hasFace = false
                timeline.shots[i].layout = .alone
            }
        }
        timeline.makeWay(screen: (try? await screenSource.load(.naturalSize)) ?? .zero, across: mouse.across)
        var faceID: CMPersistentTrackID?
        if let faceSource, let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 2) {
            try await fill(track, from: faceSource, with: stretches(timeline.shots, offset: recording.webcamOffset), hold: nearEnough)
            faceID = track.trackID
        }

        var volumes: [AVMutableAudioMixInputParameters] = []
        let voiceFile = open(recording.voice)
        if let source = try? await voiceFile?.loadTracks(withMediaType: .audio).first,
           let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: 3) {
            try await fill(track, from: source, with: stretches(timeline.shots, offset: recording.voiceOffset), hold: 0)
            volumes.append(softEdges(track, timeline.shots.filter { !$0.line.isClip }))
        }

        // Your clips: over your voice from their own start, or by themselves with their own sound.
        var clips: [String: ShotInstruction.Tracks] = [:]
        var clipsWithSound = Set<String>()
        for (number, id) in Set(timeline.shots.map(\.clip)).subtracting([""]).sorted().enumerated() {
            guard let file = open(extras.clips[id]), let source = try? await file.loadTracks(withMediaType: .video).first,
                  let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: firstClip + Int32(number)) else { continue }
            let shots = timeline.shots.filter { $0.clip == id }, alone = shots.filter(\.line.isClip)
            try await fill(track, from: source, with: shots.map { shot in
                shot.line.isClip ? Stretch(shot, offset: 0) : Stretch(start: shot.start, end: shot.end, from: 0, speed: 1)
            }, hold: .infinity)
            let turn = FrameRenderer.turn((try? await source.load(.preferredTransform)) ?? .identity)
            clips[id] = ShotInstruction.Tracks(screen: screenTrack.trackID, clip: track.trackID, clipTurn: turn)
            guard !alone.isEmpty, let sound = try? await file.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: firstClipSound + Int32(number)) else { continue }
            try await fill(track, from: sound, with: alone.map { Stretch($0, offset: 0) }, hold: 0)
            volumes.append(softEdges(track, alone))
            clipsWithSound.insert(id)
        }

        // Only measured when there is something to set against your voice.
        let voice = extras.song == nil && extras.sounds.isEmpty ? nil : await loudness(of: recording.voice)
        if let song = extras.song, let source = try? await open(song.file)?.loadTracks(withMediaType: .audio).first {
            let length = (try? await source.load(.timeRange).duration.seconds) ?? 0, level = await loudness(of: song.file) ?? -18
            let under = Soundtrack.under(loudness: song.loudness, voice: voice ?? -24, music: level)
            let levels = Soundtrack.levels(talk: Soundtrack.talk(in: timeline.shots, clipsWithSound: clipsWithSound), duration: timeline.duration,
                                           under: under, alone: Soundtrack.alone(under: under))
            let overlap = song.loop.map { max(0, length - $0) } ?? min(1.5, length / 4)
            volumes += try play(source, Soundtrack.pieces(song: length, overlap: overlap, until: timeline.duration), levels: levels,
                                fade: song.loop == nil ? overlap : 0, in: composition)
        }
        let effects = Soundtrack.effects(in: timeline)
        for (number, effect) in Soundtrack.Effect.allCases.enumerated() {
            let times = effects.filter { $0.effect == effect }.map(\.t)
            guard !times.isEmpty, let url = extras.sounds[effect], let source = try? await open(url)?.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: firstEffect + Int32(number)) else { continue }
            let length = min((try? await source.load(.timeRange).duration.seconds) ?? 0, Soundtrack.Effect.seconds)
            for t in times where length > 0.02 {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: time(min(length, timeline.duration - t))), of: source, at: time(t))
            }
            let volume = AVMutableAudioMixInputParameters(track: track), level = await loudness(of: url) ?? -12
            let gain = Float(min(1, pow(10, ((voice ?? -24) - effect.below - level) / 20)))
            volume.setVolumeRamp(fromStartVolume: gain, toEndVolume: gain, timeRange: CMTimeRange(start: .zero, end: time(timeline.duration)))
            volumes.append(volume)
        }
        var mix: AVMutableAudioMix?
        if !volumes.isEmpty {
            mix = AVMutableAudioMix()
            mix?.inputParameters = volumes
        }

        let renderer = FrameRenderer(mouse: mouse, mirror: recording.mirror, look: extras.look, captions: extras.captions)
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = CutCompositor.self
        video.renderSize = timeline.format.size
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(CutTimeline.fps))
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        // The instructions must cover every moment, with no gap at the end.
        var instructions: [ShotInstruction] = []
        for (i, shot) in timeline.shots.enumerated() {
            var tracks = ShotInstruction.Tracks(screen: screenTrack.trackID)
            if shot.clip.isEmpty { tracks.face = faceID } else if let clip = clips[shot.clip] { tracks = clip }
            func add(_ from: Double, _ to: CMTime, showing: [RenderShot]) {
                instructions.append(ShotInstruction(timeline: timeline, index: i, shots: showing, range: CMTimeRange(start: time(from), end: to),
                                                    tracks: tracks, renderer: renderer))
            }
            let end = i + 1 == timeline.shots.count ? max(time(shot.end), composition.duration) : time(shot.end)
            var start = shot.start
            // While the picture glides, what was there before is still needed.
            if let old = timeline.before(i), old.showsScreen != shot.showsScreen || old.showsFace != shot.showsFace {
                let settled = min(shot.start + (Stage.glide * CutTimeline.fps).rounded(.up) / CutTimeline.fps, shot.end)
                if time(settled) < end {
                    add(start, time(settled), showing: [old, shot])
                    start = settled
                } else {
                    add(start, end, showing: [old, shot])
                    continue
                }
            }
            add(start, end, showing: [shot])
        }
        video.instructions = instructions
        return AssembledCut(asset: composition, video: video, sound: mix, timeline: timeline)
    }

    private static func loudness(of file: URL?) async -> Double? {
        guard let file else { return nil }
        return await Loudness.shared.level(of: file)
    }

    // MARK: Volume

    /// A tiny fade on every join, so no cut clicks. A line that carries on after a short clip has none.
    private static func softEdges(_ track: AVAssetTrack, _ shots: [RenderShot]) -> AVMutableAudioMixInputParameters {
        let volume = AVMutableAudioMixInputParameters(track: track)
        for (i, shot) in shots.enumerated() where shot.end - shot.start > 0.06 {
            if !shot.continues {
                volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: time(shot.start), duration: time(0.012)))
            }
            if i + 1 == shots.count || !shots[i + 1].continues {
                volume.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: time(shot.end - 0.012), duration: time(0.012)))
            }
        }
        return volume
    }

    /// Music on two tracks that take turns, so one round can ring out under the start of the next.
    private static func play(_ source: AVAssetTrack, _ pieces: [Soundtrack.Piece], levels: [Soundtrack.Level], fade: Double,
                             in composition: AVMutableComposition) throws -> [AVMutableAudioMixInputParameters] {
        var volumes: [AVMutableAudioMixInputParameters] = []
        for turn in 0..<min(2, pieces.count) {
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: firstSong + Int32(turn)) else { continue }
            let volume = AVMutableAudioMixInputParameters(track: track)
            for (i, piece) in pieces.enumerated() where i % 2 == turn {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: time(piece.length)), of: source, at: time(piece.start))
                let steps = Soundtrack.levels(for: piece, of: levels, fade: fade, isFirst: i == 0, isLast: i + 1 == pieces.count)
                for (a, b) in zip(steps, steps.dropFirst()) where time(b.t) > time(a.t) {
                    volume.setVolumeRamp(fromStartVolume: Float(a.gain), toEndVolume: Float(b.gain), timeRange: CMTimeRange(start: time(a.t), end: time(b.t)))
                }
            }
            volumes.append(volume)
        }
        return volumes
    }

    // MARK: Placing

    /// A stretch of a source, and where it goes in the cut.
    private struct Stretch {
        var start: Double
        var end: Double
        /// Seconds in the source.
        var from: Double
        var speed: Double
        var to: Double { from + (end - start) * speed }

        init(start: Double, end: Double, from: Double, speed: Double) {
            (self.start, self.end, self.from, self.speed) = (start, end, from, speed)
        }

        init(_ shot: RenderShot, offset: Double) {
            self.init(start: shot.start, end: shot.end, from: shot.line.start - offset, speed: shot.speed)
        }
    }

    /// `offset` is how long after the screen video the source started. Clips don't come from the recording.
    private static func stretches(_ shots: [RenderShot], offset: Double) -> [Stretch] {
        shots.filter { !$0.line.isClip }.map { Stretch($0, offset: offset) }
    }

    /// Copies each stretch of a source track to its place in the cut. Where the source has nothing,
    /// its nearest picture is held for up to `hold` seconds; anything longer stays empty.
    private static func fill(_ track: AVMutableCompositionTrack, from source: AVAssetTrack, with stretches: [Stretch], hold: Double) async throws {
        let available = try await source.load(.timeRange)
        let first = available.start.seconds, last = available.end.seconds
        let still = min(1.0 / 60, last - first)
        guard still > 0 else { return }
        var filled = CMTime.zero

        /// Puts the source, from a moment on, between two moments of the cut. With `picture`, one
        /// picture is held there instead.
        func put(_ from: Double, at start: Double, until end: Double, speed: Double, picture: Bool = false) throws {
            let at = max(time(start), filled)
            let length = time(end) - at
            guard length > .zero else { return }
            // At normal speed nothing is stretched, so your voice stays exactly as you recorded it.
            let taken = picture ? time(still) : (speed == 1 ? length : CMTimeMultiplyByFloat64(length, multiplier: speed))
            try track.insertTimeRange(CMTimeRange(start: time(from), duration: taken), of: source, at: at)
            if taken != length { track.scaleTimeRange(CMTimeRange(start: at, duration: taken), toDuration: length) }
            filled = at + length
        }

        for stretch in stretches {
            let from = stretch.from, to = stretch.to
            /// A moment of the source, as a moment of the cut.
            func place(_ t: Double) -> Double { stretch.start + (t - from) / stretch.speed }
            let begins = min(max(from, first), to), ends = max(min(to, last), from)
            if begins > from, begins - from <= hold {
                try put(first, at: stretch.start, until: place(begins), speed: 1, picture: true)
            }
            if ends - begins > 0.02 {
                try put(begins, at: place(begins), until: ends < to ? place(ends) : stretch.end, speed: stretch.speed)
            }
            if ends < to, to - ends <= hold {
                try put(last - still, at: place(max(ends, begins)), until: stretch.end, speed: 1, picture: true)
            }
        }
    }
}

/// Makes the finished video, readable only by you.
enum CutExporter {
    struct Failed: LocalizedError {
        let why: String
        var errorDescription: String? { "The video couldn't be made: \(why)" }
    }

    private final class Session: @unchecked Sendable {
        let session: AVAssetExportSession
        init(_ session: AVAssetExportSession) { self.session = session }
    }

    /// With a Bin, a video that is already there goes into it first.
    static func export(_ cut: AssembledCut, to url: URL, old bin: Bin? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        let half = url.deletingLastPathComponent().appendingPathComponent(Project.hidden(ending: ".mp4"))
        guard let session = AVAssetExportSession(asset: cut.asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw Failed(why: "this Mac can't make this kind of video")
        }
        // Half a video can be made again, so it never stays behind.
        defer { try? FileManager.default.removeItem(at: half) }
        session.outputURL = half
        session.outputFileType = .mp4
        session.videoComposition = cut.video
        session.audioMix = cut.sound
        session.audioTimePitchAlgorithm = .spectral
        session.shouldOptimizeForNetworkUse = true
        let box = Session(session)
        let ticker = Task.detached {
            while !Task.isCancelled {
                progress(Double(box.session.progress))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { ticker.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously { continuation.resume() }
            }
        } onCancel: {
            box.session.cancelExport()
        }
        guard box.session.status == .completed else {
            if box.session.status == .cancelled { throw CancellationError() }
            throw Failed(why: box.session.error.map(Rescue.words(for:)) ?? "unknown reason")
        }
        try RecordingFiles.finalizePartial(half, to: url, old: bin)
    }
}
