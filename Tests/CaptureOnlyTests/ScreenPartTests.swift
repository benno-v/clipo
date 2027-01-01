import CoreGraphics
import XCTest
@testable import CaptureOnly

/// Which part of your screen goes on a thumbnail.
final class ScreenPartTests: XCTestCase {
    private static let rows = 62

    /// A white screen, as 384 dots across and 248 down, with words in these places and with the edges of boxes.
    private func map(words: [CGRect], boxes: [CGRect] = [], rows: Int = rows) -> ScreenPart.Map {
        ScreenPart.Map(rows: rows) { x, y in
            let dot = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
            // Words are small things next to each other, and lines of them have some room in between.
            if words.contains(where: { $0.contains(dot) }) { return (x / 2 + y / 2) % 2 == 0 ? 40 : 230 }
            if boxes.contains(where: { $0.contains(dot) && !$0.insetBy(dx: 1, dy: 1).contains(dot) }) { return 90 }
            return 250
        }
    }

    private func part(_ map: ScreenPart.Map, _ pointer: CGPoint?, points: Double = 1512) -> CGRect {
        let found = ScreenPart.best(on: map, near: pointer, points: points).part
        // In the same dots as the words.
        return CGRect(x: found.minX * 384, y: found.minY * Double(map.rows) * 4, width: found.width * 384, height: found.height * Double(map.rows) * 4)
    }

    /// A list with a name at the left and a button at the right, like a page with settings. You press the second button.
    func testAWholeRowIsInIt() {
        let names = (0..<6).map { CGRect(x: 120, y: 56 + $0 * 20, width: 60, height: 12) }, buttons = (0..<6).map { CGRect(x: 304, y: 56 + $0 * 20, width: 24, height: 12) }
        let part = part(map(words: names + buttons, boxes: [CGRect(x: 40, y: 20, width: 300, height: 200)]), CGPoint(x: 316.0 / 384, y: 82.0 / 248))
        for place in names.prefix(4) + buttons.prefix(4) { XCTAssertTrue(part.contains(place), "\(place) in \(part)") }
        XCTAssertEqual(part.width / part.height, ScreenPart.shape, accuracy: 0.05)
    }

    func testItStaysNearWhereYouPointed() {
        let texts = [CGRect(x: 12, y: 12, width: 100, height: 60), CGRect(x: 268, y: 170, width: 100, height: 60)]
        XCTAssertTrue(part(map(words: texts), CGPoint(x: 0.1, y: 0.1)).contains(texts[0]))
        XCTAssertTrue(part(map(words: texts), CGPoint(x: 0.85, y: 0.8)).contains(texts[1]))
    }

    func testItCutsNoWordsInHalf() {
        // A column of text that is a little wider than the part usually is.
        let text = (0..<8).map { CGRect(x: 92, y: 40 + $0 * 16, width: 180, height: 8) }, part = part(map(words: text), CGPoint(x: 0.3, y: 0.3))
        XCTAssertLessThanOrEqual(part.minX, 92)
        XCTAssertGreaterThanOrEqual(part.maxX, 272)
        // The edge of a window may run out of it.
        let window = CGRect(x: 8, y: 8, width: 368, height: 232)
        XCTAssertEqual(self.part(map(words: text, boxes: [window]), CGPoint(x: 0.3, y: 0.3)).width, part.width)
    }

    /// A page in a browser, with a title above a list, a little higher or lower each time.
    func testItNeverStartsHalfwayThroughATitle() {
        for down in stride(from: 0.0, to: 64, by: 4) {
            func place(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x / 1512 * 384, y: (y + down) / 1512 * 384, width: w / 1512 * 384, height: h / 1512 * 384) }
            let rows = (0..<6).map { Double($0) * 76 }, title = [place(446, 140, 145, 20), place(446, 177, 270, 11)]
            let words = title + rows.flatMap { [place(462, 246 + $0, 32, 32), place(510, 248 + $0, 130, 28), place(1202, 246 + $0, 84, 32)] }
            let map = map(words: words, boxes: [place(166, 90, 1180, 800)] + rows.map { place(446, 230 + $0, 860, 64) })
            let top = part(map, CGPoint(x: 1244.0 / 1512, y: (338 + down) / 982)).minY
            XCTAssertFalse(words.contains { $0.minY < top && top < $0.maxY }, "it starts at \(top), with the title at \(title[0])")
        }
    }

    func testABigScreenIsShownCloser() {
        let words = [CGRect(x: 160, y: 100, width: 60, height: 40)]
        XCTAssertGreaterThan(part(map(words: words), nil, points: 1280).width, part(map(words: words), nil, points: 2560).width)
    }

    func testItIsAlwaysInsideTheScreen() {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -0.0001, dy: -0.0001), all = [CGRect(x: 0, y: 0, width: 384, height: 400)]
        for rows in [1, 2, Self.rows, 100] {
            for pointer in [nil, CGPoint(x: 1, y: 1), CGPoint(x: -3, y: 9)] {
                for points in [0, 6000.0] {
                    for words in [[], all] {
                        let (part, good) = ScreenPart.best(on: map(words: words, rows: rows), near: pointer, points: points)
                        XCTAssertTrue(whole.contains(part), "\(part) with \(rows) rows")
                        XCTAssertGreaterThan(part.width * part.height, 0)
                        XCTAssertTrue(good.isFinite)
                    }
                }
            }
        }
    }

    func testThereIsMoreToSeeOnAFullScreen() {
        let little = map(words: [CGRect(x: 160, y: 100, width: 20, height: 8)]), much = map(words: (0..<8).map { CGRect(x: 120, y: 60 + $0 * 12, width: 150, height: 8) })
        XCTAssertGreaterThan(ScreenPart.best(on: much, near: nil, points: 1512).good, ScreenPart.best(on: little, near: nil, points: 1512).good)
        XCTAssertGreaterThan(ScreenPart.best(on: little, near: nil, points: 1512).good, ScreenPart.best(on: map(words: []), near: nil, points: 1512).good)
    }
}
