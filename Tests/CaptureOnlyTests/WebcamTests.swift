import AVFoundation
import CoreVideo
import XCTest
@testable import CaptureOnly

/// Webcam bubble layout maths (used by the recorder preview and documented for an external
/// editor) and sync offsets.
final class WebcamLayoutTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 1000, height: 500)

    func testDefaultsAreBottomRightMediumCircleMirrored() {
        let s = WebcamBubbleSettings()
        XCTAssertEqual(s.corner, .bottomRight)
        XCTAssertEqual(s.size, WebcamBubbleSettings.mediumSize)
        XCTAssertEqual(s.shape, .circle)
        XCTAssertTrue(s.mirror)
    }

    func testCornersWithMargin() {
        // Shorter side 500: medium bubble = 0.26 × 500 = 130, margin = 0.04 × 500 = 20.
        var s = WebcamBubbleSettings()
        let expected: [WebcamBubbleSettings.Corner: CGPoint] = [
            .topLeft: CGPoint(x: 20, y: 20),
            .topRight: CGPoint(x: 850, y: 20),
            .bottomLeft: CGPoint(x: 20, y: 350),
            .bottomRight: CGPoint(x: 850, y: 350),
        ]
        for (corner, origin) in expected {
            s.corner = corner
            let rect = WebcamLayout.rect(settings: s, frame: frame, cameraAspect: 16.0 / 9.0)
            XCTAssertEqual(rect.origin.x, origin.x, accuracy: 0.001, "\(corner)")
            XCTAssertEqual(rect.origin.y, origin.y, accuracy: 0.001, "\(corner)")
            XCTAssertEqual(rect.size, CGSize(width: 130, height: 130), "\(corner)")
        }
    }

    func testFrameOffsetIsRespected() {
        let shifted = frame.offsetBy(dx: 40, dy: 30)
        let rect = WebcamLayout.rect(settings: WebcamBubbleSettings(), frame: shifted, cameraAspect: 1)
        XCTAssertEqual(rect.maxX, shifted.maxX - 20, accuracy: 0.001)
        XCTAssertEqual(rect.maxY, shifted.maxY - 20, accuracy: 0.001)
    }

    func testSizesAndShapes() {
        var s = WebcamBubbleSettings()
        s.size = WebcamBubbleSettings.smallSize
        XCTAssertEqual(WebcamLayout.bubbleSize(settings: s, frame: frame.size, cameraAspect: 1.5).height, 90, accuracy: 0.001)
        s.size = WebcamBubbleSettings.largeSize
        XCTAssertEqual(WebcamLayout.bubbleSize(settings: s, frame: frame.size, cameraAspect: 1.5).height, 180, accuracy: 0.001)

        // Rounded rectangle keeps the camera's shape; a circle is square.
        s.size = 0.2
        s.shape = .roundedRectangle
        let rr = WebcamLayout.bubbleSize(settings: s, frame: frame.size, cameraAspect: 16.0 / 9.0)
        XCTAssertEqual(rr.height, 100, accuracy: 0.001)
        XCTAssertEqual(rr.width, 177.78, accuracy: 0.01)
        XCTAssertEqual(WebcamLayout.cornerRadius(for: CGRect(origin: .zero, size: rr), shape: .roundedRectangle), 14, accuracy: 0.001)
        XCTAssertEqual(WebcamLayout.cornerRadius(for: CGRect(x: 0, y: 0, width: 100, height: 100), shape: .circle), 50)

        // Out-of-range sizes are clamped.
        s.size = 9
        XCTAssertEqual(s.sanitized.size, WebcamBubbleSettings.sizeRange.upperBound)
        s.size = -1
        XCTAssertEqual(s.sanitized.size, WebcamBubbleSettings.sizeRange.lowerBound)
        s.size = .nan
        XCTAssertEqual(s.sanitized.size, WebcamBubbleSettings.mediumSize)
    }

    func testSameLayoutAtAnyResolution() {
        // The recorder preview and an editor's full-size frame differ in size: the bubble scales.
        var s = WebcamBubbleSettings()
        s.corner = .topRight
        let small = WebcamLayout.rect(settings: s, frame: CGRect(x: 0, y: 0, width: 640, height: 400), cameraAspect: 1.33)
        let big = WebcamLayout.rect(settings: s, frame: CGRect(x: 0, y: 0, width: 1920, height: 1200), cameraAspect: 1.33)
        XCTAssertEqual(big.minX / 3, small.minX, accuracy: 0.001)
        XCTAssertEqual(big.width / 3, small.width, accuracy: 0.001)
    }

    func testAspectFitForThePreview() {
        // A 16:10 screen in a wide preview: centred, full height.
        let r = WebcamLayout.aspectFitRect(content: CGSize(width: 2880, height: 1800), in: CGRect(x: 0, y: 0, width: 800, height: 300))
        XCTAssertEqual(r.height, 300, accuracy: 0.001)
        XCTAssertEqual(r.width, 480, accuracy: 0.001)
        XCTAssertEqual(r.midX, 400, accuracy: 0.001)
        // Unknown sizes fall back to the whole area.
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(WebcamLayout.aspectFitRect(content: .zero, in: bounds), bounds)
    }

    // MARK: Sync

    func testSyncOffset() {
        XCTAssertEqual(WebcamSync.offset(screenStartHostTime: 100, webcamStartHostTime: 100.25), 0.25, accuracy: 1e-9)

        // Webcam started 0.25 s after the screen and is 2 s long.
        let later = WebcamSync(offset: 0.25, webcamDuration: 2)
        XCTAssertEqual(later.webcamTime(atVideoTime: 1), 0.75)
        XCTAssertEqual(later.webcamTime(atVideoTime: 0), 0, "a short delay shows the first picture from the start")
        XCTAssertEqual(later.webcamTime(atVideoTime: 2.25), 2)
        XCTAssertNil(later.webcamTime(atVideoTime: 2.3), "after the webcam ends it is not shown")

        // Webcam started 0.4 s before the screen.
        let earlier = WebcamSync(offset: -0.4, webcamDuration: 5)
        XCTAssertEqual(earlier.webcamTime(atVideoTime: 0)!, 0.4, accuracy: 1e-9)
        XCTAssertEqual(earlier.webcamTime(atVideoTime: 1)!, 1.4, accuracy: 1e-9)

        // Webcam started much later: nothing shown until then.
        let muchLater = WebcamSync(offset: 3, webcamDuration: 5)
        XCTAssertNil(muchLater.webcamTime(atVideoTime: 1))
        XCTAssertEqual(muchLater.webcamTime(atVideoTime: 2.7), 0)
        XCTAssertEqual(muchLater.webcamTime(atVideoTime: 4), 1)

        // Broken values never show anything.
        XCTAssertNil(WebcamSync(offset: .nan, webcamDuration: 2).webcamTime(atVideoTime: 1))
        XCTAssertNil(WebcamSync(offset: 0, webcamDuration: 0).webcamTime(atVideoTime: 0))
    }
}

/// The `.webcam.json` sidecar: timing offset plus the bubble metadata (versions 2 and 3), and
/// older version-1 files. (The version-3 `audio` section is tested in MergedWebcamSoundTests.)
final class WebcamSidecarTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("sidecar")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, _ name: String = "x.webcam.json") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testSidecarNames() {
        let video = URL(fileURLWithPath: "/tmp/Recording 2026-01-01 at 10.00.00.mov")
        XCTAssertEqual(WebcamTrackInfo.videoURL(forVideo: video).lastPathComponent, "Recording 2026-01-01 at 10.00.00.webcam.mov")
        XCTAssertEqual(WebcamTrackInfo.url(forVideo: video).lastPathComponent, "Recording 2026-01-01 at 10.00.00.webcam.json")
    }

    func testRoundTripWithBubble() throws {
        let bubble = WebcamBubbleSettings(corner: .topLeft, size: 0.33, shape: .roundedRectangle, mirror: false)
        let url = folder.appendingPathComponent("r.webcam.json")
        try WebcamTrackInfo(offset: -0.125, bubble: bubble).write(to: url)
        let back = try WebcamTrackInfo.load(from: url)
        XCTAssertEqual(back.version, 3)
        XCTAssertEqual(back.offset, -0.125)
        XCTAssertEqual(back.bubble, bubble)

        // The file is plain, documented JSON an external editor can read without this app.
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 3)
        XCTAssertEqual(json["offset"] as? Double, -0.125)
        XCTAssertNotNil(json["timeBase"] as? String)
        XCTAssertTrue((json["bubbleNote"] as? String)?.contains("Metadata only") == true)
        let b = try XCTUnwrap(json["bubble"] as? [String: Any])
        XCTAssertEqual(b["corner"] as? String, "topLeft")
        XCTAssertEqual(b["size"] as? Double, 0.33)
        XCTAssertEqual(b["shape"] as? String, "roundedRectangle")
        XCTAssertEqual(b["mirror"] as? Bool, false)
        XCTAssertEqual(b["margin"] as? Double, WebcamLayout.marginFraction)
        XCTAssertEqual(Set(b.keys), ["corner", "size", "shape", "mirror", "margin"])
        // The camera's name is not written.
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("cameraName"))
    }

    func testEveryCornerShapeAndMirrorRoundTrips() throws {
        for corner in WebcamBubbleSettings.Corner.allCases {
            for shape in WebcamBubbleSettings.Shape.allCases {
                for mirror in [true, false] {
                    let bubble = WebcamBubbleSettings(corner: corner, size: 0.2, shape: shape, mirror: mirror)
                    let back = try WebcamTrackInfo.decode(WebcamTrackInfo(offset: 0.5, bubble: bubble).encoded())
                    XCTAssertEqual(back.bubble, bubble)
                }
            }
        }
    }

    func testWithoutBubbleNoBubbleKeysAreWritten() throws {
        let data = try WebcamTrackInfo(offset: 0.1).encoded()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["bubble"])
        XCTAssertNil(json["bubbleNote"])
        XCTAssertNil(try WebcamTrackInfo.decode(data).bubble)
    }

    /// Version-1 files from older recordings (some with the camera's name) still load, with no bubble.
    func testOldVersionOneSidecarsStillLoad() throws {
        let old = #"{"cameraName":"Ben's iPhone Camera","offset":0.25,"timeBase":"x","version":1}"#
        let info = try WebcamTrackInfo.load(from: write(old))
        XCTAssertEqual(info.offset, 0.25)
        XCTAssertEqual(info.version, 1)
        XCTAssertNil(info.bubble)
        // Even older or hand-made: only an offset.
        let bare = try WebcamTrackInfo.load(from: write(#"{"offset":-0.5}"#))
        XCTAssertEqual(bare.offset, -0.5)
        XCTAssertEqual(bare.version, 1)
        XCTAssertNil(bare.bubble)
    }

    func testBubbleValuesAreRangeChecked() throws {
        let cases: [(String, WebcamBubbleSettings)] = [
            (#"{"size":9}"#, WebcamBubbleSettings(corner: .bottomRight, size: 0.5, shape: .circle, mirror: true)),
            (#"{"size":-1}"#, WebcamBubbleSettings(corner: .bottomRight, size: 0.1, shape: .circle, mirror: true)),
            (#"{"size":1e308}"#, WebcamBubbleSettings(corner: .bottomRight, size: 0.5, shape: .circle, mirror: true)),
            (#"{"size":"big"}"#, WebcamBubbleSettings()),
            (#"{"corner":"middle","shape":"star"}"#, WebcamBubbleSettings()),
            (#"{"corner":"topLeft","mirror":"yes"}"#, WebcamBubbleSettings(corner: .topLeft, size: 0.26, shape: .circle, mirror: true)),
            (#"{}"#, WebcamBubbleSettings()),
            // Old project-file style entries are ignored.
            (#"{"isVisible":false,"customX":0.3,"customY":0.6,"shape":"roundedRectangle"}"#,
             WebcamBubbleSettings(corner: .bottomRight, size: 0.26, shape: .roundedRectangle, mirror: true)),
        ]
        for (bubble, expected) in cases {
            let info = try WebcamTrackInfo.load(from: write(#"{"version":2,"offset":0.1,"bubble":"# + bubble + "}"))
            XCTAssertEqual(info.bubble, expected, bubble)
            XCTAssertTrue(WebcamBubbleSettings.sizeRange.contains(try XCTUnwrap(info.bubble).size), bubble)
            XCTAssertEqual(info.offset, 0.1)
        }
        // In memory, values JSON cannot express are fixed before writing.
        var raw = WebcamBubbleSettings()
        raw.size = .infinity
        XCTAssertEqual(try WebcamTrackInfo.decode(WebcamTrackInfo(offset: .nan, bubble: raw).encoded()),
                       WebcamTrackInfo(offset: 0, bubble: WebcamBubbleSettings()))
    }

    func testDamagedBubbleIsDroppedButTheOffsetStillLoads() throws {
        for bubble in [#""nonsense""#, "7", "[]", "null", #"[{"size":0.2}]"#] {
            let info = try WebcamTrackInfo.load(from: write(#"{"offset":0.75,"bubble":"# + bubble + "}"))
            XCTAssertEqual(info.offset, 0.75, bubble)
            XCTAssertNil(info.bubble, bubble)
        }
        // A newer version number with extra keys still loads.
        let future = #"{"version":9,"offset":0.2,"bubble":{"corner":"topRight","glow":true},"hologram":[1]}"#
        let info = try WebcamTrackInfo.load(from: write(future))
        XCTAssertEqual(info.version, 9)
        XCTAssertEqual(info.bubble?.corner, .topRight)
    }
}
