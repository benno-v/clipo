@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

/// Turns the voice in a recording into timed words, on this Mac. The sound is never sent
/// anywhere: both speech engines below only ever run on the Mac, and the app has no internet access.
enum Transcriber {
    enum Problem: LocalizedError, Equatable {
        /// macOS hasn't asked you yet if the app may do this.
        case notAsked
        case notAllowed, noDictation, noLanguage, noAnswer, noSound, nothingSaid, unreadable(String), stopped(String)

        var errorDescription: String? {
            switch self {
            case .notAsked:
                """
                macOS asks you first if \(Brand.name) may turn what you say into text. Press Allow. It also says that your speech is sent to Apple. \
                macOS says that about every app, and \(Brand.name) only uses the part that stays on this Mac. Does it ask for the microphone next? Press Allow there too.
                """
            case .notAllowed:
                "\(Brand.name) isn't allowed to turn speech into text. Switch it on in System Settings > Privacy & Security > Speech Recognition."
            case .noDictation:
                """
                Dictation is off on this Mac, and macOS needs it to turn speech into text. In System Settings > Keyboard, scroll down to Dictation \
                and switch it on. If macOS asks whether you are sure, press Enable.
                """
            case .noLanguage:
                """
                This Mac can't turn English speech into text by itself yet. In System Settings > Keyboard, switch on Dictation \
                and add English (United States) as a language. Then give macOS a few minutes to download it.\(Transcriber.onIntel)
                """
            case .noAnswer:
                "macOS doesn't answer yet. Right after you switch on Dictation it can need a few minutes. Does it take longer? Then restart your Mac."
            case .noSound:
                "This recording has no voice in it, so there is nothing to direct. Pick a microphone before you record."
            case .nothingSaid:
                "I couldn't hear any words in this recording. Check that the right microphone was picked."
            case .unreadable(let why):
                "The sound in this recording couldn't be read: \(why)"
            case .stopped(let why):
                "macOS stopped while it turned your voice into text. Try it again. If that doesn't help, restart your Mac first. macOS calls it: \(why)"
            }
        }

        /// Where you put it right, in System Settings.
        var place: URL? {
            switch self {
            case .notAllowed: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
            case .noDictation, .noLanguage: URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
            default: nil
            }
        }
    }

    /// Whether this Mac can turn speech into text now, or what is in the way.
    enum Readiness: Equatable { case ready, notYet(Problem) }

    static let sampleRate = 16_000.0

    /// Apple only promises speech to text without the internet for Macs with an Apple chip.
    #if arch(x86_64)
    private static let onIntel = " This Mac has an Intel chip, so that may not be enough. Then you can record here, and direct on a Mac with an Apple chip. Copy the whole project folder there, into Movies > \(Brand.name)."
    static let pace = " On a Mac with an Intel chip that takes about as long as the recording."
    #else
    private static let onIntel = ""
    static let pace = ""
    #endif

    /// Finds out what this Mac can do right now. It never makes macOS ask you something, and never starts a download.
    static func readiness() async -> Readiness {
        if #available(macOS 26.0, *), await installedLanguage() != nil { return .ready }
        guard let recognizer = olderRecognizer() else { return .notYet(.noLanguage) }
        if let permission { return .notYet(permission) }
        // macOS only says that Dictation is off once it has to listen. So it gets a second of silence.
        do {
            _ = try await recognise([Int16](repeating: 0, count: Int(sampleRate))[...], with: recognizer, patience: 15)
        } catch let problem as Problem where problem == .noAnswer || problem.place != nil {
            return .notYet(problem)
        } catch {}
        return .ready
    }

    /// Lets macOS ask you if the app may do this. After the first time nothing shows any more.
    static func ask() async {
        // Without this text in Info.plist macOS would stop the app here.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else { return }
        await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
        await MicrophonePermission.askFirst()
    }

    /// Words timed from the start of the sound file. `progress` goes from 0 to 1.
    static func words(in file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpokenWord] {
        let samples = try await readSamples(file)
        let levels = SpeechFinder.levels(samples: samples, sampleRate: sampleRate), ranges = SpeechFinder.ranges(levels: levels)
        guard !ranges.isEmpty else { throw Problem.nothingSaid }

        // macOS 26 has a much better engine, and it needs no permission. If it isn't ready on this
        // Mac, use the older one, which does.
        if #available(macOS 26.0, *), let words = await newerEngine(samples, progress: progress) {
            if !words.isEmpty { return words }
            // The older one may still hear something, but that is no reason to ask you for anything.
            if permission != nil { throw Problem.nothingSaid }
        }
        try Task.checkCancellation()
        let words = try await olderEngine(samples, ranges: ranges, voice: SpeechFinder.voice(lasting: SpeechFinder.lasting(levels)), progress: progress)
        guard !words.isEmpty else { throw Problem.nothingSaid }
        return words
    }

    /// What is in the way of the older engine, or nil when it may be used.
    private static var permission: Problem? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: nil
        case .notDetermined: .notAsked
        default: .notAllowed
        }
    }

    /// Your own English first, then the others.
    private static var languages: [Locale] {
        let own = Locale.current.identifier.hasPrefix("en") ? [Locale.current.identifier] : []
        return (own + ["en-ZA", "en-GB", "en-AU", "en-US"]).map(Locale.init(identifier:))
    }

    // MARK: - Reading the sound

    /// The sound as 16-bit mono samples, placed by their own time stamps.
    static func readSamples(_ file: URL) async throws -> [Int16] {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Problem.noSound }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Problem.unreadable("unknown sound format") }
        reader.add(output)
        guard reader.startReading() else { throw Problem.unreadable(reader.error?.localizedDescription ?? "unknown reason") }
        var samples: [Int16] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMBlockBufferGetDataLength(block) / 2
            guard count > 0 else { continue }
            let stamp = buffer.presentationTimeStamp.seconds
            // A broken file can say that its sound starts in a million years.
            let at = stamp.isFinite ? Int(min(max(0, stamp), 1_000_000) * sampleRate) : samples.count
            // The sound may start a moment after the picture: fill that with silence.
            if at > samples.count + 400, at < samples.count + Int(3600 * sampleRate) {
                samples.append(contentsOf: repeatElement(0, count: at - samples.count))
            }
            var chunk = [Int16](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 2, destination: raw.baseAddress!)
            }
            if status == kCMBlockBufferNoErr { samples.append(contentsOf: chunk) }
        }
        if reader.status == .failed { throw Problem.unreadable(reader.error?.localizedDescription ?? "unknown reason") }
        return samples
    }

    /// Samples in a buffer a speech engine can read. nil for a format this doesn't know.
    private static func sound(_ samples: ArraySlice<Int16>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard format.sampleRate == sampleRate, format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let out = buffer.int16ChannelData?[0] {
            for (i, sample) in samples.enumerated() { out[i] = sample }
        } else if let out = buffer.floatChannelData?[0] {
            for (i, sample) in samples.enumerated() { out[i] = Float(sample) / 32768 }
        } else {
            return nil
        }
        return buffer
    }

    // MARK: - The newer engine (macOS 26 and later)

    /// The English that it can hear on this Mac now. It only uses a speech model that macOS already has:
    /// the app never starts a download.
    @available(macOS 26.0, *)
    private static func installedLanguage() async -> Locale? {
        let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        for language in languages {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language), installed.contains(locale.identifier(.bcp47)) { return locale }
        }
        return nil
    }

    /// nil when it can't be used here.
    @available(macOS 26.0, *)
    private static func newerEngine(_ samples: [Int16], progress: @escaping @Sendable (Double) -> Void) async -> [SpokenWord]? {
        guard let found = await installedLanguage() else { return nil }
        // Tells macOS that this app uses the language. The model is here already, so nothing is downloaded.
        _ = try? await AssetInventory.reserve(locale: found)
        let transcriber = SpeechTranscriber(locale: found, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }

        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let block = Int(10 * sampleRate)
        for start in stride(from: 0, to: samples.count, by: block) {
            guard let buffer = Self.sound(samples[start..<min(start + block, samples.count)], format: format) else { return nil }
            feed.yield(AnalyzerInput(buffer: buffer))
        }
        feed.finish()

        let length = max(Double(samples.count) / sampleRate, 0.01)
        do {
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            async let words = collect(from: transcriber, length: length, progress: progress)
            if let end = try await analyzer.analyzeSequence(input) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await words
        } catch {
            return nil
        }
    }

    @available(macOS 26.0, *)
    private static func collect(from transcriber: SpeechTranscriber, length: Double,
                                progress: @Sendable (Double) -> Void) async throws -> [SpokenWord] {
        var words: [SpokenWord] = []
        for try await result in transcriber.results {
            for run in result.text.runs {
                let text = String(result.text[run.range].characters)
                let last = words.last?.end ?? 0
                let start = run.audioTimeRange?.start.seconds ?? last, end = run.audioTimeRange?.end.seconds ?? last
                words += WordMaker.words(in: text, start: start, end: end)
            }
            progress(min(1, max(0, result.range.end.seconds / length)))
        }
        return WordMaker.tidy(words)
    }

    // MARK: - The older engine

    /// One that never needs the internet, or nil when this Mac has none.
    private static func olderRecognizer() -> SFSpeechRecognizer? {
        let recognizer = languages.lazy.compactMap { SFSpeechRecognizer(locale: $0) }.first { $0.supportsOnDeviceRecognition }
        recognizer?.defaultTaskHint = .dictation
        recognizer?.queue = OperationQueue()
        return recognizer
    }

    private static func olderEngine(_ samples: [Int16], ranges: [ClosedRange<Double>], voice: Float,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> [SpokenWord] {
        guard let recognizer = olderRecognizer() else { throw Problem.noLanguage }
        if let permission { throw permission }
        var all: [SpokenWord] = [], trouble: Problem?
        for (i, range) in ranges.enumerated() {
            try Task.checkCancellation()
            let from = max(0, min(samples.count, Int(range.lowerBound * sampleRate)))
            let to = max(from, min(samples.count, Int(range.upperBound * sampleRate)))
            if to - from > Int(0.1 * sampleRate) {
                do {
                    let words = try await SpeechFinder.allWords(in: samples[from..<to], sampleRate: sampleRate, voice: voice) { try await listen(to: $0, with: recognizer) }
                    all += words.map { SpokenWord(text: $0.text, start: $0.start + range.lowerBound, end: $0.end + range.lowerBound) }
                } catch let problem as Problem {
                    // A piece that goes wrong doesn't stop the rest. Something that you can put right does, and so does no answer at all.
                    guard case .stopped = problem else { throw problem }
                    trouble = problem
                }
            }
            progress(Double(i + 1) / Double(ranges.count))
        }
        if all.isEmpty, let trouble { throw trouble }
        return WordMaker.tidy(all)
    }

    /// Hands the answer over exactly once, keeps the task alive until then, and stops it when nobody waits any more.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<[SpokenWord], any Error>?
        private var task: SFSpeechRecognitionTask?
        private var isOver = false

        /// False when it was stopped before it began.
        func wait(_ continuation: CheckedContinuation<[SpokenWord], any Error>) -> Bool {
            lock.withLock {
                if !isOver { waiting = continuation }
                return !isOver
            }
        }

        func keep(_ task: SFSpeechRecognitionTask) {
            let isNeeded = lock.withLock {
                if !isOver { self.task = task }
                return !isOver
            }
            if !isNeeded { task.cancel() }
        }

        func give(_ answer: Result<[SpokenWord], any Error>) { end().waiting?.resume(with: answer) }

        func stop(_ why: any Error) {
            let (waiting, task) = end()
            // macOS stops first, while everything it uses is still there.
            task?.cancel()
            waiting?.resume(throwing: why)
        }

        private func end() -> (waiting: CheckedContinuation<[SpokenWord], any Error>?, task: SFSpeechRecognitionTask?) {
            lock.withLock {
                defer { (waiting, task, isOver) = (nil, nil, true) }
                return (waiting, task)
            }
        }
    }

    /// Names this engine would rather hear as something else. The newer engine takes no such list,
    /// so there Claude puts them right.
    private static let names = ["Claude", "Claude Code", "Anthropic", "Cowork", "MCP"]

    private static func listen(to samples: ArraySlice<Int16>, with recognizer: SFSpeechRecognizer) async throws -> [SpokenWord] {
        // An older Mac can need much longer than the sound itself.
        let patience = 30 + 8 * Double(samples.count) / sampleRate
        do {
            return try await recognise(samples, with: recognizer, patience: patience)
        } catch let problem as Problem {
            // The part of macOS that does this sometimes stops, and is back right after. So it gets a second chance.
            guard case .stopped = problem else { throw problem }
            return try await recognise(samples, with: recognizer, patience: patience)
        }
    }

    private static func recognise(_ samples: ArraySlice<Int16>, with recognizer: SFSpeechRecognizer, patience: Double) async throws -> [SpokenWord] {
        // The sound only stays on this Mac for sure while macOS says that it can do it here.
        guard recognizer.supportsOnDeviceRecognition else { throw Problem.noLanguage }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = sound(samples, format: format) else { return [] }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.contextualStrings = names
        request.append(buffer)
        request.endAudio()

        let answer = Answer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard answer.wait(continuation) else { return continuation.resume(throwing: CancellationError()) }
                DispatchQueue.global().asyncAfter(deadline: .now() + patience) { answer.stop(Problem.noAnswer) }
                answer.keep(recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        answer.give(.success(result.bestTranscription.segments.map {
                            SpokenWord(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                        }))
                    } else if let error {
                        answer.give(problem(with: error).map { .failure($0) } ?? .success([]))
                    }
                })
            }
        } onCancel: {
            answer.stop(CancellationError())
        }
    }

    /// What macOS means by an error. nil for a cough or a click: nothing was said there.
    static func problem(with error: any Error) -> Problem? {
        let error = error as NSError
        return switch (error.domain, error.code) {
        case ("kAFAssistantErrorDomain", 1110): nil
        case ("kAFAssistantErrorDomain", 1700): .notAllowed
        case ("kLSRErrorDomain", 201): .noDictation
        case ("kLSRErrorDomain", 102): .noLanguage
        default: .stopped("\(error.domain) \(error.code)")
        }
    }
}
