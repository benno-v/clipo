import CoreGraphics
import XCTest
@testable import CaptureOnly

/// Milestone 15: choosing which screen to record. Uses made-up displays, so no real screens or
/// permissions are needed.
final class DisplayChoiceTests: XCTestCase {
    private let builtIn = DisplayInfo(id: 1, key: "1552-41140-0", name: "Built-in Retina Display",
                                      width: 1512, height: 982, isMain: true)
    private let dell = DisplayInfo(id: 4, key: "4268-41300-12345", name: "DELL U2720Q",
                                   width: 2560, height: 1440, isMain: false)
    private let twinA = DisplayInfo(id: 7, key: "1-2-0", name: "Monitor", width: 1920, height: 1080, isMain: false)
    private let twinB = DisplayInfo(id: 8, key: "1-2-0", name: "Monitor", width: 1920, height: 1080, isMain: false)

    func testNothingRememberedPicksTheMainScreen() {
        XCTAssertEqual(DisplayChooser.choose(savedKey: nil, savedID: nil, from: [dell, builtIn])?.id, builtIn.id)
    }

    func testRememberedScreenIsPickedEvenWithANewNumber() {
        // After a restart macOS may give the same monitor another number: the key still matches.
        XCTAssertEqual(DisplayChooser.choose(savedKey: dell.key, savedID: 99, from: [builtIn, dell])?.id, dell.id)
        XCTAssertFalse(DisplayChooser.rememberedIsMissing(savedKey: dell.key, from: [builtIn, dell]))
    }

    func testMissingScreenFallsBackToMainAndSaysSo() {
        XCTAssertEqual(DisplayChooser.choose(savedKey: dell.key, savedID: dell.id, from: [builtIn])?.id, builtIn.id)
        XCTAssertTrue(DisplayChooser.rememberedIsMissing(savedKey: dell.key, from: [builtIn]))
    }

    func testMissingScreenNeverPicksAnotherScreenWithTheSameNumber() {
        // A different monitor that happens to get the old number is not the remembered one.
        let impostor = DisplayInfo(id: dell.id, key: "9-9-9", name: "Other", width: 800, height: 600, isMain: false)
        XCTAssertEqual(DisplayChooser.choose(savedKey: dell.key, savedID: dell.id, from: [builtIn, impostor])?.id, builtIn.id)
    }

    func testIdenticalMonitorsUseTheRememberedNumber() {
        XCTAssertEqual(DisplayChooser.choose(savedKey: twinA.key, savedID: twinB.id, from: [builtIn, twinA, twinB])?.id, twinB.id)
        XCTAssertEqual(DisplayChooser.choose(savedKey: twinA.key, savedID: 55, from: [builtIn, twinA, twinB])?.id, twinA.id)
    }

    func testNoMainFlagPicksTheFirstAndEmptyListPicksNothing() {
        XCTAssertEqual(DisplayChooser.choose(savedKey: nil, savedID: nil, from: [dell, twinA])?.id, dell.id)
        XCTAssertNil(DisplayChooser.choose(savedKey: "x", savedID: 1, from: []))
    }

    func testLabelsTellScreensApart() {
        XCTAssertEqual(builtIn.label, "Built-in Retina Display (1512 × 982, main)")
        XCTAssertEqual(dell.label, "DELL U2720Q (2560 × 1440)")
    }

    func testStableKeyUsesMakerModelAndSerial() {
        XCTAssertEqual(DisplayInfo.stableKey(vendor: 4268, model: 41300, serial: 12345), "4268-41300-12345")
    }

    func testOddDisplayNamesAreCleaned() {
        XCTAssertEqual(DisplayChooser.cleanName("  DELL\nU2720Q\u{202E}  "), "DELLU2720Q")
        XCTAssertNil(DisplayChooser.cleanName("\n\t "))
        let long = DisplayChooser.cleanName(String(repeating: "A", count: 200))
        XCTAssertEqual(long?.count, 61)
    }
}
