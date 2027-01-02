import Observation
@testable import TaigiKeyboard
import XCTest

/// The words of a swipe under way and the cells they stand in.
final class SwipePreviewTests: XCTestCase {
    private let preview = SwipePreview()

    /// Likeliest first.
    private func show(_ words: String..., probability: Double = 0.5) {
        preview.show(words, probability: probability)
    }

    func testThreeBestWords_standInTheirOrder() {
        show("he", "her", "hey", "here", "hero")
        XCTAssertEqual(preview.cells, ["he", "her", "hey"])
    }

    func testWordThatIsStillThere_keepsItsCell() {
        show("he", "her", "hey")
        show("he", "hey", "help")
        XCTAssertEqual(preview.cells, ["he", "help", "hey"])
        show("he", "hey", "her")
        XCTAssertEqual(preview.cells, ["he", "her", "hey"])
    }

    /// Only the two change places.
    func testNewBestWord_changesPlacesWithTheOldOne() {
        show("he", "her", "hey")
        show("hey", "he", "her")
        XCTAssertEqual(preview.cells, ["hey", "her", "he"])
    }

    func testFewerWords_leaveTheirCellsEmpty() {
        show("he", "her", "hey")
        show("he", "hey")
        XCTAssertEqual(preview.cells, ["he", nil, "hey"])
        show("help")
        XCTAssertEqual(preview.cells, ["help", nil, nil])
    }

    /// `may` and `May` are one word once Shift is on.
    func testSameWordTwice_standsOnce() {
        show("May", "May", "Mary", "Mary", "Marry")
        XCTAssertEqual(preview.cells, ["May", "Mary", "Marry"])
    }

    func testNothing_isShownBeforeSomethingIsLikely() {
        show("it", "is", probability: 0.24)
        XCTAssertEqual(preview.cells, [])
        show("its", "it", probability: 0.25)
        XCTAssertEqual(preview.cells, ["its", "it", nil])
        show("inside", "its", probability: 0.1)
        XCTAssertEqual(preview.cells, ["inside", "its", nil], "a lift would write it")
    }

    func testNoWord_showsNothing() {
        show("he", "her")
        preview.show([], probability: 0)
        XCTAssertEqual(preview.cells, [])
    }

    func testClear_forgetsTheCells() {
        show("he", "her", "hey")
        preview.clear()
        XCTAssertEqual(preview.cells, [])
        show("he", "hey", probability: 0.1)
        XCTAssertEqual(preview.cells, [], "the next swipe has to be likely again")
        show("he", "hey")
        XCTAssertEqual(preview.cells, ["he", "hey", nil])
    }

    /// The strip is drawn anew for other words only.
    func testSameWords_changeNothing() {
        var changeCount = 0
        withObservationTracking { _ = preview.cells } onChange: { changeCount += 1 }
        preview.clear()
        XCTAssertEqual(changeCount, 0)
        show("he", "her", "hey")
        XCTAssertEqual(changeCount, 1)
        withObservationTracking { _ = preview.cells } onChange: { changeCount += 1 }
        show("he", "hey", "her")
        XCTAssertEqual(changeCount, 1)
        show("hey", "he", "her")
        XCTAssertEqual(changeCount, 2)
    }
}
