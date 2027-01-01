import CoreGraphics
import XCTest
@testable import CaptureOnly

/// The picture that people see before they press play: its shape for each place, what it is made of, and how the app
/// finds a good moment for it.
final class ThumbnailTests: XCTestCase {
    /// A picture in one colour, with a darker block in it.
    private func picture(_ width: Int, _ height: Int, _ red: Double, _ green: Double, _ blue: Double, block: CGRect = .zero, isClear: Bool = false) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if !isClear {
            ctx.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        ctx.setFillColor(CGColor(srgbRed: red / 3, green: green / 3, blue: blue / 3, alpha: 1))
        ctx.fill(block)
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The colours in it, in big steps, to see that something was drawn.
    private func colours(in image: CGImage) throws -> Set<[UInt8]> {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return Set((0..<64 * 64).map { i in (0..<3).map { bytes[i * 4 + $0] / 32 } })
    }

    func testItIsDrawnWithWhatThereIs() throws {
        let photo = try picture(1920, 1080, 0.8, 0.6, 0.5, block: CGRect(x: 800, y: 0, width: 320, height: 900)), screen = try picture(1600, 1000, 0.9, 0.9, 1, block: CGRect(x: 100, y: 100, width: 600, height: 300))
        let person = try picture(1920, 1080, 0.8, 0.6, 0.5, block: CGRect(x: 800, y: 0, width: 320, height: 900), isClear: true)
        let head = CGRect(x: 800, y: 180, width: 320, height: 400), cutOut = Thumbnail.Face(photo: photo, person: person, head: head), whole = Thumbnail.Face(photo: photo, person: nil, head: head)
        for format in VideoFormat.allCases {
            for role in PostFolder.Role.pictures {
                let size = Thumbnail.size(role, format), small = CGSize(width: (size.width / 8).rounded(), height: (size.height / 8).rounded())
                for design in Post.Picture.Design.allCases {
                    for (name, parts) in [("both", Thumbnail.Parts(face: cutOut, screen: screen)), ("a photo", Thumbnail.Parts(face: whole, screen: nil)),
                                          ("a screen", Thumbnail.Parts(face: nil, screen: screen)), ("nothing", Thumbnail.Parts())] {
                        let made = try XCTUnwrap(Thumbnail.draw(Post.Picture(design: design, words: "One minute, once"), parts, look: Look(), size: small))
                        XCTAssertEqual([made.width, made.height], [Int(small.width), Int(small.height)])
                        XCTAssertGreaterThan(try colours(in: made).count, 2, "\(role), \(design) with \(name)")
                        XCTAssertNotNil(Thumbnail.draw(Post.Picture(design: design), parts, look: Look(), size: small), "also without words")
                    }
                }
            }
        }
        XCTAssertNil(Thumbnail.draw(Post.Picture(), Thumbnail.Parts(), look: Look(), size: .zero))
    }

    /// On Substack your photo ends inside the picture. The room goes over into something calm there, and you don't.
    func testYourHairStaysWhole() throws {
        let block = CGRect(x: 800, y: 0, width: 320, height: 990), head = CGRect(x: 800, y: 90, width: 320, height: 450), size = Thumbnail.size(.substackPicture, .wide)
        let photo = try picture(1920, 1080, 0.9, 0.9, 0.9, block: block), cutOut = try picture(1920, 1080, 0.9, 0.9, 0.9, block: block, isClear: true)
        for person in [cutOut, nil] {
            let parts = Thumbnail.Parts(face: Thumbnail.Face(photo: photo, person: person, head: head)), made = try XCTUnwrap(Thumbnail.draw(Post.Picture(design: .photo), parts, look: Look(), size: size))
            // You are one dark colour, so that goes from the bottom all the way up to your hair.
            let you = try column(0.735, of: made).reversed().prefix { abs($0 - 77) < 5 }.count
            XCTAssertGreaterThan(Double(you) / size.height, 0.8, person == nil ? "as a whole photo" : "cut out")
        }
    }

    /// How red the dots are at this place across the picture, from the top down.
    private func column(_ x: Double, of image: CGImage) throws -> [Int] {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(ctx) { (0..<image.height).map { Int(bytes[($0 * image.width + Int(x * Double(image.width))) * 4]) } }
    }

    func testTheShapes() {
        XCTAssertEqual(Thumbnail.size(.youTubePicture, .wide), CGSize(width: 3840, height: 2160))
        XCTAssertEqual(Thumbnail.size(.youTubePicture, .tall), CGSize(width: 2160, height: 3840))
        for format in VideoFormat.allCases {
            let substack = Thumbnail.size(.substackPicture, format)
            XCTAssertTrue(substack.width >= 1200 && substack.height >= 630, "the least that Substack wants")
            XCTAssertEqual(Thumbnail.size(.xArticlePicture, format).width / Thumbnail.size(.xArticlePicture, format).height, 2.5)
        }
    }

    func testAPictureIsOnlyDrawnAgainWhenItWouldLookDifferent() {
        let picture = Post.Picture(words: "One minute", face: 3, screen: 4), old = Thumbnail.fingerprint(of: picture, look: Look(), format: .wide)
        func changed(_ change: (inout Post.Picture) -> Void) -> Bool {
            var new = picture
            change(&new)
            return Thumbnail.fingerprint(of: new, look: Look(), format: .wide) != old
        }
        XCTAssertFalse(changed { $0.ideas = ["Another idea"] })
        XCTAssertFalse(changed { $0.accent = Look().accent }, "the colour that it had already")
        XCTAssertTrue(changed { $0.words = "Two minutes" })
        XCTAssertTrue(changed { $0.design = .photo })
        XCTAssertTrue(changed { $0.accent = .coral })
        XCTAssertTrue(changed { $0.face = 3.5 })
        XCTAssertTrue(changed { $0.screen = nil })
        XCTAssertNotEqual(Thumbnail.fingerprint(of: picture, look: Look(font: "app:other"), format: .wide), old)
        XCTAssertNotEqual(Thumbnail.fingerprint(of: picture, look: Look(), format: .tall), old)
    }

    // MARK: Good moments

    func testWhereItLooksOnYourScreen() {
        func line(_ start: Double, _ end: Double, clicks: [Double] = []) -> TakeLine {
            TakeLine(id: "p\(start)", start: start, end: end, words: [], clicks: clicks.map { TakeClick(t: $0, x: 0.5, y: 0.5) })
        }
        XCTAssertEqual(GoodFrames.moments([line(0, 4), line(4, 10, clicks: [5, 5.5, 8])], length: 60), [5.4, 6.5, 9], "a second after a click, but before the next one")
        XCTAssertEqual(GoodFrames.moments([line(0, 4), line(4, 10)], length: 60), [2, 7], "without a click, halfway through what you say")
        XCTAssertEqual(GoodFrames.moments([line(4, 10, clicks: [9.8])], length: 10), [9.9], "never after the end")
        XCTAssertEqual(GoodFrames.moments([], length: 10), [])
        let many = GoodFrames.moments([line(0, 600, clicks: (0..<500).map { Double($0) * 1.2 })], length: 600)
        XCTAssertLessThanOrEqual(many.count, GoodFrames.looks / 2 + 1)
        XCTAssertEqual(many, many.sorted())
    }

    func testTheBestMomentsAreNotAllTheSame() {
        XCTAssertEqual(GoodFrames.best([(1, 0.2), (2, 0.9), (2.5, 0.8), (9, 0.5)]), [2, 9])
        XCTAssertEqual(GoodFrames.best((0..<100).map { (Double($0) * 3, 1) }).count, GoodFrames.most)
        XCTAssertEqual(GoodFrames.best([]), [])
    }
}
