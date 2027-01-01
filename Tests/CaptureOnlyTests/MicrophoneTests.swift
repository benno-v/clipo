import AVFoundation
import XCTest
@testable import CaptureOnly

// Milestone 12: microphone. Nothing here uses a real microphone, asks for the microphone
// permission or touches ~/Movies/CaptureOnly: the device list is made up, the preferences
// live in a throw-away UserDefaults suite, and the sound is generated.

extension RedTeam {
    /// A made-up block of microphone sound (32-bit float PCM, a quiet tone) stamped at `pts`.
    static func audioBuffer(pts: CMTime, frames: Int, sampleRate: Double = 48_000, channels: Int = 1) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                                      magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                                      formatDescriptionOut: &format), noErr)
        var samples = [Float](repeating: 0, count: frames * channels)
        for i in 0..<frames {
            let v = Float(sin(Double(i) * 2 * .pi * 440 / sampleRate) * 0.2)
            for c in 0..<channels { samples[i * channels + c] = v }
        }
        let byteCount = samples.count * 4
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: byteCount,
                                                          blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                          dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                          blockBufferOut: &block), noErr)
        let blockBuffer = try XCTUnwrap(block)
        _ = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: blockBuffer, formatDescription: try XCTUnwrap(format), sampleCount: frames,
            presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }
}

/// A made-up list of sound inputs.
private struct FakeDevices: AudioInputDeviceListing {
    var list: [AudioInputDevice]
    func audioInputDevices() -> [AudioInputDevice] { list }
}

private let builtIn = AudioInputDevice(id: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone")
private let rode = AudioInputDevice(id: "AppleUSBAudioEngine:RODE:Wireless GO II RX:1234:1", name: "Wireless GO II RX")
private let interface = AudioInputDevice(id: "AppleUSBAudioEngine:Focusrite:Scarlett:5678:2", name: "Scarlett 2i2 USB")

// MARK: - Device list, choice and remembering it

final class MicrophoneSelectionTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "captureonly-tests-mic-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func launch(_ devices: [AudioInputDevice]) -> MicrophoneChooser {
        let saved = MicrophonePreference(defaults: defaults).load()
        var chooser = MicrophoneChooser(savedID: saved.id, savedName: saved.name)
        chooser.update(devices: FakeDevices(list: devices).audioInputDevices(), locked: false)
        return chooser
    }

    func testFirstLaunchIsOffAndListsDevicesByName() {
        let chooser = launch([builtIn, rode])
        XCTAssertNil(chooser.selectedID, "no sound is recorded until a microphone is picked")
        XCTAssertNil(chooser.notice)
        XCTAssertEqual(chooser.devices.map(\.name), ["MacBook Pro Microphone", "Wireless GO II RX"])
    }

    func testDeviceListDropsDuplicatesAndEmptyIDsAndKeepsOrder() {
        var chooser = MicrophoneChooser(savedID: nil, savedName: nil)
        chooser.update(devices: [rode, builtIn, rode, AudioInputDevice(id: "", name: "Ghost"), interface], locked: false)
        XCTAssertEqual(chooser.devices, [rode, builtIn, interface])
    }

    func testChoiceIsSavedByIDAndComesBackAfterRelaunch() {
        var chooser = launch([builtIn, rode])
        XCTAssertTrue(chooser.choose(rode.id))
        MicrophonePreference(defaults: defaults).save(id: chooser.savedID, name: chooser.savedName)
        XCTAssertEqual(defaults.string(forKey: MicrophonePreference.deviceIDKey), rode.id, "stored by unique ID")

        let again = launch([rode, builtIn])
        XCTAssertEqual(again.selectedID, rode.id)
        XCTAssertEqual(again.selectedDevice, rode)
        XCTAssertNil(again.notice)
    }

    func testRenamedDeviceIsStillFoundByIDAndAnotherDeviceWithTheSameNameIsNot() {
        MicrophonePreference(defaults: defaults).save(id: rode.id, name: rode.name)
        // Renamed in Audio MIDI Setup: same ID, new name.
        let renamed = AudioInputDevice(id: rode.id, name: "Podcast mic")
        let chooser = launch([builtIn, renamed])
        XCTAssertEqual(chooser.selectedID, rode.id)
        XCTAssertEqual(chooser.savedName, "Podcast mic")

        // A different device that happens to have the old name is never picked.
        let impostor = AudioInputDevice(id: "other-id", name: rode.name)
        let other = launch([builtIn, impostor])
        XCTAssertNil(other.selectedID)
        XCTAssertTrue(other.isWaitingForSavedDevice)
    }

    func testMissingDeviceAtLaunchFallsBackToOffWithAPlainNote() throws {
        MicrophonePreference(defaults: defaults).save(id: rode.id, name: rode.name)
        let chooser = launch([builtIn])
        XCTAssertNil(chooser.selectedID, "Off, never the built-in microphone in its place")
        XCTAssertTrue(chooser.isWaitingForSavedDevice)
        let notice = try XCTUnwrap(chooser.notice)
        XCTAssertTrue(notice.contains("Wireless GO II RX"), notice)
        XCTAssertTrue(notice.contains("Off"), notice)
        XCTAssertTrue(notice.contains("no sound will be recorded"), notice)
        // The remembered choice is kept, not overwritten with Off.
        XCTAssertEqual(MicrophonePreference(defaults: defaults).load().id, rode.id)
    }

    func testNoDevicesAtAllIsOff() {
        MicrophonePreference(defaults: defaults).save(id: rode.id, name: rode.name)
        let chooser = launch([])
        XCTAssertNil(chooser.selectedID)
        XCTAssertNotNil(chooser.notice)
    }

    func testPluggingTheRememberedDeviceBackInSelectsItWithANote() throws {
        MicrophonePreference(defaults: defaults).save(id: rode.id, name: rode.name)
        var chooser = launch([builtIn])
        chooser.update(devices: [builtIn, rode], locked: false)
        XCTAssertEqual(chooser.selectedID, rode.id)
        XCTAssertTrue(try XCTUnwrap(chooser.notice).contains("connected again"))
        // The next refresh with nothing changed clears nothing important and keeps the choice.
        chooser.update(devices: [builtIn, rode], locked: false)
        XCTAssertEqual(chooser.selectedID, rode.id)
    }

    func testUnpluggingWhenNotRecordingShowsOffNeverAnotherDevice() throws {
        var chooser = launch([builtIn, rode])
        chooser.choose(rode.id)
        chooser.update(devices: [builtIn], locked: false)
        XCTAssertNil(chooser.selectedID)
        XCTAssertTrue(try XCTUnwrap(chooser.notice).contains("not connected"))
        XCTAssertEqual(chooser.savedID, rode.id)
    }

    func testWhileRecordingTheChoiceNeverChanges() {
        var chooser = launch([builtIn, rode])
        chooser.choose(rode.id)
        chooser.update(devices: [builtIn], locked: true)   // unplugged mid-recording
        XCTAssertEqual(chooser.selectedID, rode.id, "the recording handles it; the menu does not jump")
        XCTAssertFalse(chooser.choose(builtIn.id, locked: true))
        XCTAssertFalse(chooser.choose(nil, locked: true))
        XCTAssertEqual(chooser.selectedID, rode.id)
        // After the recording, the next refresh shows Off.
        chooser.update(devices: [builtIn], locked: false)
        XCTAssertNil(chooser.selectedID)
    }

    func testChoosingOffForgetsTheDeviceAndUnknownIDsAreRefused() {
        var chooser = launch([builtIn, rode])
        chooser.choose(rode.id)
        XCTAssertFalse(chooser.choose("not-a-device"), "only listed devices can be picked")
        XCTAssertEqual(chooser.selectedID, rode.id)
        XCTAssertTrue(chooser.choose(nil))
        XCTAssertNil(chooser.selectedID)
        XCTAssertNil(chooser.savedID)
        let pref = MicrophonePreference(defaults: defaults)
        pref.save(id: chooser.savedID, name: chooser.savedName)
        XCTAssertNil(pref.load().id)
        XCTAssertNil(defaults.object(forKey: MicrophonePreference.deviceIDKey))
        XCTAssertNil(defaults.object(forKey: MicrophonePreference.deviceNameKey))
        // Off survives a relaunch, and a device being plugged in does not switch it on.
        var again = launch([builtIn, rode])
        XCTAssertNil(again.selectedID)
        again.update(devices: [builtIn, rode, interface], locked: false)
        XCTAssertNil(again.selectedID)
    }

    func testDamagedPreferencesAreIgnored() {
        defaults.set(String(repeating: "x", count: MicrophonePreference.maxStoredLength + 1), forKey: MicrophonePreference.deviceIDKey)
        XCTAssertNil(MicrophonePreference(defaults: defaults).load().id)
        defaults.set(42, forKey: MicrophonePreference.deviceIDKey)
        XCTAssertNil(MicrophonePreference(defaults: defaults).load().id, "a number is not an ID")
        defaults.set("", forKey: MicrophonePreference.deviceIDKey)
        XCTAssertNil(MicrophonePreference(defaults: defaults).load().id)
        defaults.set(rode.id, forKey: MicrophonePreference.deviceIDKey)
        defaults.set(Data([1, 2, 3]), forKey: MicrophonePreference.deviceNameKey)
        let loaded = MicrophonePreference(defaults: defaults).load()
        XCTAssertEqual(loaded.id, rode.id)
        XCTAssertNil(loaded.name)
        XCTAssertTrue(MicrophoneChooser.missingMessage(name: loaded.name).hasPrefix("Your chosen microphone is not connected"))
    }

    func testDeviceNamesAreShownSafely() {
        XCTAssertEqual(MicrophoneChooser.displayName("Rode\nGO\u{0007} II"), "RodeGO II")
        XCTAssertNil(MicrophoneChooser.displayName("  \n "))
        XCTAssertNil(MicrophoneChooser.displayName(nil))
        let long = MicrophoneChooser.displayName(String(repeating: "m", count: 500))
        XCTAssertEqual(long?.count, 81)
        for message in [MicrophoneChooser.missingMessage(name: "A"), MicrophoneChooser.backAgainMessage(name: "A"),
                        MicrophoneCapture.disconnectedMessage(name: "A"), MicrophoneError.deviceMissing("A").localizedDescription] {
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("Error Domain") || message.contains("TCC"), message)
        }
        XCTAssertTrue(MicrophoneCapture.disconnectedMessage(name: "A").contains("No other microphone was used"))
    }

    func testPermissionStatusMappingAndMessage() throws {
        XCTAssertEqual(MicrophonePermission.state(for: .authorized), .allowed)
        XCTAssertEqual(MicrophonePermission.state(for: .notDetermined), .notAsked)
        XCTAssertEqual(MicrophonePermission.state(for: .denied), .denied)
        XCTAssertEqual(MicrophonePermission.state(for: .restricted), .denied, "Screen Time / company profile")
        let future = try XCTUnwrap(AVAuthorizationStatus(rawValue: 99))
        XCTAssertEqual(MicrophonePermission.state(for: future), .denied, "an unknown answer never counts as allowed")
        let message = MicrophonePermission.deniedMessage
        XCTAssertTrue(message.contains("System Settings > Privacy & Security > Microphone"))
        XCTAssertTrue(message.contains("Screen recording (and the webcam) still work"))
        XCTAssertFalse(message.contains("TCC") || message.contains("Error Domain"))
    }
}

// MARK: - The .mic.json timing file

final class MicTimingFileTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("mic-json")
        XCTAssertFalse(RecordingFiles.isInside(folder, folder: RedTeam.realRecordingsFolder))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: folder)
    }

    private func write(_ text: String, _ name: String = "x.mic.json") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testNames() {
        let video = URL(fileURLWithPath: "/tmp/Recording 2026-12-16 at 10.00.00.mov")
        XCTAssertEqual(MicTrackInfo.audioURL(forVideo: video).lastPathComponent, "Recording 2026-12-16 at 10.00.00.mic.m4a")
        XCTAssertEqual(MicTrackInfo.url(forVideo: video).lastPathComponent, "Recording 2026-12-16 at 10.00.00.mic.json")
        XCTAssertEqual(RecordingFiles.partialURL(for: MicTrackInfo.audioURL(forVideo: video)).lastPathComponent,
                       "Recording 2026-12-16 at 10.00.00.mic.partial.m4a")
    }

    func testRoundTripAndPlainJSON() throws {
        let url = folder.appendingPathComponent("r.mic.json")
        try MicTrackInfo(offset: -0.0425, sampleRate: 48_000, channels: 2).write(to: url)
        let back = try MicTrackInfo.load(from: url)
        XCTAssertEqual(back, MicTrackInfo(offset: -0.0425, sampleRate: 48_000, channels: 2))
        XCTAssertEqual(try RedTeam.permissions(url), 0o600, "owner-only")

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["version", "timeBase", "offset", "sampleRate", "channels", "syncNote"])
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertEqual(json["offset"] as? Double, -0.0425)
        XCTAssertEqual(json["sampleRate"] as? Double, 48_000)
        XCTAssertEqual(json["channels"] as? Int, 2)
        XCTAssertTrue((json["timeBase"] as? String)?.contains("first screen frame") == true)
        XCTAssertTrue((json["syncNote"] as? String)?.contains("never mixed") == true)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("deviceName") || text.contains("Wireless"), "the device's name is not saved")
    }

    func testWithoutFormatOnlyTheTimingIsWritten() throws {
        let data = try MicTrackInfo(offset: 0.1).encoded()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["sampleRate"])
        XCTAssertNil(json["channels"])
        XCTAssertEqual(try MicTrackInfo.decode(data), MicTrackInfo(offset: 0.1))
    }

    func testValuesAreValidated() throws {
        // Values JSON cannot hold, or that are not real, are fixed before writing.
        XCTAssertEqual(try MicTrackInfo.decode(MicTrackInfo(offset: .nan, sampleRate: .infinity, channels: 0).encoded()),
                       MicTrackInfo(offset: 0))
        XCTAssertEqual(MicTrackInfo(offset: 99_999).offset, 0, "an hour-plus start delay is not real")
        XCTAssertEqual(MicTrackInfo(offset: -3600).offset, -3600)

        let cases: [(String, MicTrackInfo)] = [
            (#"{"offset":0.2,"sampleRate":44100,"channels":1}"#, MicTrackInfo(offset: 0.2, sampleRate: 44_100, channels: 1)),
            (#"{"offset":1e300}"#, MicTrackInfo(offset: 0)),
            (#"{"offset":0.2,"sampleRate":-5,"channels":999}"#, MicTrackInfo(offset: 0.2)),
            (#"{"offset":0.2,"sampleRate":"fast","channels":"two"}"#, MicTrackInfo(offset: 0.2)),
            (#"{"offset":0.2,"sampleRate":1e999}"#, MicTrackInfo(offset: 0.2)),
            (#"{"offset":0.2,"version":-4}"#, MicTrackInfo(offset: 0.2, version: 1)),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(try MicTrackInfo.load(from: write(text)), expected, text)
        }
        // Without a numeric offset the file is refused (it cannot be synced).
        for text in ["", "{}", #"{"offset":"soon"}"#, #"{"offset":null}"#, "[0.1]", #"{"Offset":0.1}"#, "not json"] {
            XCTAssertThrowsError(try MicTrackInfo.load(from: write(text)), text)
        }
    }

    func testOlderAndNewerFilesAreTolerated() throws {
        // Hand-made or older: just an offset (version defaults to 1).
        let bare = try MicTrackInfo.load(from: write(#"{"offset":-0.5}"#))
        XCTAssertEqual(bare, MicTrackInfo(offset: -0.5))
        // A device name (if some other tool wrote one) and unknown keys are ignored.
        let extra = #"{"version":1,"offset":0.3,"deviceName":"Ben's AirPods","timeBase":"x","gain":[1,2],"channels":1}"#
        XCTAssertEqual(try MicTrackInfo.load(from: write(extra)), MicTrackInfo(offset: 0.3, channels: 1))
        // A future version still loads its offset.
        let future = try MicTrackInfo.load(from: write(#"{"version":7,"offset":0.01,"codec":{"name":"opus"}}"#))
        XCTAssertEqual(future.version, 7)
        XCTAssertEqual(future.offset, 0.01)
    }

    func testSizeLimitAndNotAFile() throws {
        let big = folder.appendingPathComponent("big.mic.json")
        try Data().write(to: big)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(JSONFileLimit.smallFileBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try MicTrackInfo.load(from: big)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
        // Just under the limit (padding spaces) still loads.
        var padded = Data(#"{"offset":0.25}"#.utf8)
        padded.append(Data(repeating: 0x20, count: JSONFileLimit.smallFileBytes - padded.count))
        let ok = folder.appendingPathComponent("ok.mic.json")
        try padded.write(to: ok)
        XCTAssertEqual(try MicTrackInfo.load(from: ok).offset, 0.25)
        XCTAssertThrowsError(try MicTrackInfo.load(from: folder)) { XCTAssertTrue($0 is JSONFileLimit.NotAFile) }
    }

    func testFuzzedFilesNeverCrashAndStayInRange() throws {
        let valid = Array(try MicTrackInfo(offset: 0.123, sampleRate: 48_000, channels: 2).encoded())
        var random = SeededRandom(seed: 12)
        for _ in 0..<1500 {
            var bytes = valid
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let i = Int.random(in: 0..<bytes.count, using: &random)
                switch Int.random(in: 0...2, using: &random) {
                case 0: bytes[i] = UInt8.random(in: 0...255, using: &random)
                case 1: bytes.remove(at: i)
                default: bytes.insert(UInt8.random(in: 0x20...0x7E, using: &random), at: i)
                }
                if bytes.isEmpty { bytes = [0x7B] }
            }
            if let info = try? MicTrackInfo.decode(Data(bytes)) {
                XCTAssertTrue(info.offset.isFinite && abs(info.offset) <= MicTrackInfo.maxStoredOffset)
                XCTAssertTrue(info.sampleRate.map { MicTrackInfo.sampleRateRange.contains($0) } ?? true)
                XCTAssertTrue(info.channels.map { MicTrackInfo.channelRange.contains($0) } ?? true)
                XCTAssertGreaterThanOrEqual(info.version, 1)
            }
        }
    }
}

// MARK: - The .mic.m4a writer and its files

final class MicFileTests: XCTestCase {
    private var root: URL!
    private var recordings: URL!
    private var outside: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = try RedTeam.makeTempFolder("mic-files")
        recordings = root.appendingPathComponent("recordings", isDirectory: true)
        outside = root.appendingPathComponent("outside", isDirectory: true)
        try RecordingFiles.prepareRecordingsFolder(at: recordings)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        XCTAssertFalse(RecordingFiles.isInside(recordings, folder: RedTeam.realRecordingsFolder))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    /// Feeds `blocks` blocks of 0.1 s of sound starting at host time `start`.
    private func feed(_ writer: MicWriter, blocks: Int, start: Double = 1000, sampleRate: Double = 48_000,
                      channels: Int = 1) async throws {
        let frames = Int(sampleRate / 10)
        for i in 0..<blocks {
            let pts = CMTime(value: CMTimeValue(start * sampleRate) + CMTimeValue(i * frames), timescale: CMTimeScale(sampleRate))
            writer.append(try RedTeam.audioBuffer(pts: pts, frames: frames, sampleRate: sampleRate, channels: channels), hostTime: pts)
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func testMonoRecordingIsFinishedOwnerOnlySoundOnly() async throws {
        let url = MicTrackInfo.audioURL(forVideo: recordings.appendingPathComponent("Recording A.mov"))
        let writer = MicWriter(url: url)
        try await feed(writer, blocks: 10, start: 1000)
        XCTAssertTrue(fm.fileExists(atPath: writer.partialURL.path), "written under the .mic.partial.m4a name while recording")
        XCTAssertFalse(fm.fileExists(atPath: url.path))
        let finished = try await writer.finish()
        XCTAssertEqual(finished.url, url)
        XCTAssertEqual(finished.startHostTime, 1000, accuracy: 0.001, "remembers when its first sound came")
        XCTAssertEqual(finished.sampleRate, 48_000)
        XCTAssertEqual(finished.channels, 1)
        XCTAssertFalse(fm.fileExists(atPath: writer.partialURL.path))
        XCTAssertEqual(try RedTeam.permissions(url), 0o600)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: recordings.path), ["Recording A.mic.m4a"])

        let asset = AVURLAsset(url: url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        let video = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(video.count, 0, "sound only, no picture")
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.0, accuracy: 0.1, "starts at 0 and lasts as long as the sound")
        let format = try await XCTUnwrap(audio.first).load(.formatDescriptions).first
        let asbd = try XCTUnwrap(format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee })
        XCTAssertEqual(asbd.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(asbd.mChannelsPerFrame, 1)
    }

    func testStereoDeviceGivesStereoFile() async throws {
        let url = recordings.appendingPathComponent("Recording B.mic.m4a")
        let writer = MicWriter(url: url)
        try await feed(writer, blocks: 5, sampleRate: 44_100, channels: 2)
        let finished = try await writer.finish()
        XCTAssertEqual(finished.channels, 2)
        XCTAssertEqual(finished.sampleRate, 44_100)
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let format = try await track.load(.formatDescriptions).first
        XCTAssertEqual(format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }, 2)
    }

    func testOutputSettingsAreSafeForOddDevices() {
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: 48_000, sourceChannels: 1).channels, 1)
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: 48_000, sourceChannels: 8).channels, 2, "many-channel interfaces saved as stereo")
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: 48_000, sourceChannels: 0).channels, 1)
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: 192_000, sourceChannels: 2).rate, 48_000)
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: .nan, sourceChannels: 2).rate, 48_000)
        XCTAssertEqual(MicWriter.outputSettings(sourceRate: 16_000, sourceChannels: 1).rate, 16_000)
    }

    func testCancelledOrEmptyRecordingLeavesNothing() async throws {
        let url = recordings.appendingPathComponent("Recording C.mic.m4a")
        let cancelled = MicWriter(url: url)
        try await feed(cancelled, blocks: 3)
        cancelled.cancel()   // e.g. the screen recording failed
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: recordings.path), [])

        let empty = MicWriter(url: url)   // permission taken away or unplugged before any sound
        do {
            _ = try await empty.finish()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No microphone sound"), error.localizedDescription)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: recordings.path), [])

        // Broken input is ignored, not written.
        let broken = MicWriter(url: url)
        broken.append(try RedTeam.audioBuffer(pts: CMTime(value: 1, timescale: 1), frames: 480), hostTime: .invalid)
        broken.append(try RedTeam.sampleBuffer(pts: CMTime(value: 1, timescale: 30)), hostTime: CMTime(value: 1, timescale: 30))
        do {
            _ = try await broken.finish()
            XCTFail("nothing usable was written")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: recordings.path), [])
    }

    func testLeftoverPartialMicFileIsCleanedAtLaunchFinishedOnesKept() throws {
        let partial = recordings.appendingPathComponent("Recording D.mic.partial.m4a")
        let finished = recordings.appendingPathComponent("Recording E.mic.m4a")
        let timing = recordings.appendingPathComponent("Recording E.mic.json")
        for url in [partial, finished, timing] { try Data("x".utf8).write(to: url) }
        let emptyTemp = root.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: emptyTemp, withIntermediateDirectories: true)
        RecordingFiles.cleanUpAtLaunch(folder: recordings, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        XCTAssertFalse(fm.fileExists(atPath: partial.path))
        XCTAssertTrue(fm.fileExists(atPath: finished.path))
        XCTAssertTrue(fm.fileExists(atPath: timing.path))
    }

    func testLinksAtTheMicFileNamesAreNeverWrittenThrough() async throws {
        let video = recordings.appendingPathComponent("Recording F.mov")
        let secretAudio = outside.appendingPathComponent("secret.m4a")
        let secretJSON = outside.appendingPathComponent("secret.mic.json")
        try Data("keep me".utf8).write(to: secretAudio)
        try Data(#"{"offset":9}"#.utf8).write(to: secretJSON)
        try fm.createSymbolicLink(at: MicTrackInfo.audioURL(forVideo: video), withDestinationURL: secretAudio)
        try fm.createSymbolicLink(at: MicTrackInfo.url(forVideo: video), withDestinationURL: secretJSON)
        // A planted link at the partial name is removed (not followed) before writing.
        let partial = RecordingFiles.partialURL(for: MicTrackInfo.audioURL(forVideo: video))
        try fm.createSymbolicLink(at: partial, withDestinationURL: secretAudio)

        let writer = MicWriter(url: MicTrackInfo.audioURL(forVideo: video))
        try await feed(writer, blocks: 3)
        do {
            _ = try await writer.finish()
            XCTFail("a link at the final name must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("link"), error.localizedDescription)
        }
        XCTAssertThrowsError(try MicTrackInfo(offset: 0.1).write(to: MicTrackInfo.url(forVideo: video))) {
            XCTAssertTrue($0 is RecordingFiles.LinkRefused)
        }
        XCTAssertThrowsError(try MicTrackInfo.load(from: MicTrackInfo.url(forVideo: video))) {
            XCTAssertTrue($0 is JSONFileLimit.NotAFile)
        }
        XCTAssertEqual(fm.contents(atPath: secretAudio.path), Data("keep me".utf8))
        XCTAssertEqual(fm.contents(atPath: secretJSON.path), Data(#"{"offset":9}"#.utf8))
        XCTAssertTrue(fm.fileExists(atPath: partial.path), "your recording is still there")
        XCTAssertFalse(RecordingFiles.isSymbolicLink(partial))
    }

    func testMicFilesStayNextToTheVideoForOddNames() throws {
        for name in ["..", "...mov", "a\nb.mov", "名前 🎬.mov", "\u{202E}vom.exe.mov", "%2e%2e%2fx.mov", "noextension"] {
            let video = recordings.appendingPathComponent(name)
            let home = video.standardizedFileURL.deletingLastPathComponent().standardizedFileURL.path
            for url in [MicTrackInfo.audioURL(forVideo: video), MicTrackInfo.url(forVideo: video),
                        RecordingFiles.partialURL(for: MicTrackInfo.audioURL(forVideo: video))] {
                XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, home, name)
                XCTAssertFalse(url.lastPathComponent.contains("/"), name)
            }
        }
    }

    /// The packaged app's permission text and entitlements: exactly the five that Ben approved.
    func testInfoPlistAndEntitlements() throws {
        let scripts = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts", isDirectory: true)
        let info = try XCTUnwrap(NSDictionary(contentsOf: scripts.appendingPathComponent("Info.plist")) as? [String: Any])
        let micText = try XCTUnwrap(info["NSMicrophoneUsageDescription"] as? String)
        XCTAssertTrue(micText.contains("separate"), micText)
        XCTAssertNotNil(info["NSCameraUsageDescription"])
        let entitlements = try XCTUnwrap(NSDictionary(contentsOf: scripts.appendingPathComponent("CaptureOnly.entitlements")) as? [String: Any])
        XCTAssertEqual(Set(entitlements.keys), Set(["com.apple.security.app-sandbox", "com.apple.security.assets.movies.read-write", "com.apple.security.device.camera", "com.apple.security.device.audio-input",
                                                    "com.apple.security.files.user-selected.read-write"]),
                       "sandbox, Movies folder, camera, microphone and what you pick yourself; no network, no library-validation or DYLD exceptions")
        XCTAssertTrue(entitlements.values.allSatisfy { ($0 as? Bool) == true })
    }
}
