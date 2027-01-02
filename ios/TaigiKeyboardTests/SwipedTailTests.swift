@testable import TaigiKeyboard
import XCTest

/// Pins what keeps a swiped Taigi word apart from its neighbours, which keys still belong to it, and what
/// is left of it once a pick has taken the text in front (`SwipedTail`).
final class SwipedTailTests: XCTestCase {
    private let tail = SwipedTail(rawInput: "gua tshi", otherRawInputs: ["gua tsi", "gua tshiu"])

    // MARK: - The space in front of a word

    func testSeparator_isASpace_exceptAtTheStartAndWhereSomethingPartsTheWordsAlready() {
        XCTAssertEqual(SwipedTail.separator(behind: "gua"), " ")
        XCTAssertEqual(SwipedTail.separator(behind: "gua2"), " ")
        XCTAssertEqual(SwipedTail.separator(behind: ""), "")
        XCTAssertEqual(SwipedTail.separator(behind: "gua-"), "", "the hyphen joins them")
        XCTAssertEqual(SwipedTail.separator(behind: "gua--"), "")
        XCTAssertEqual(SwipedTail.separator(behind: "gua "), "")
    }

    // MARK: - Keys behind the word

    /// A tone digit or the nasal mark is the word's, whichever word the swipe meant.
    func testAdding_aToneOrTheNasalMark_goesToEveryReading() {
        for mark in ["2", "\u{207F}", "\u{1D3A}", "nn", "NN"] {
            XCTAssertEqual(
                tail.adding(mark),
                SwipedTail(rawInput: "gua tshi\(mark)", otherRawInputs: ["gua tsi\(mark)", "gua tshiu\(mark)"]),
                mark,
            )
        }
    }

    func testAdding_aLetter_isNoPartOfTheWord() {
        for letter in ["a", "n", "ng", "h", "\u{E1}", "o\u{0358}", "ㄚ"] {
            XCTAssertNil(tail.adding(letter), letter)
        }
    }

    // MARK: - Picks at the front

    func testRemoving_leavesTheWordWithItsReadings() {
        XCTAssertEqual(tail.removing(front: "gua "), SwipedTail(rawInput: "tshi", otherRawInputs: ["tsi", "tshiu"]))
        XCTAssertEqual(tail.removing(front: ""), tail)
    }

    /// 珠 of the swiped `tsua` (or `tsau`): the `a` behind it is what one reading leaves, not the other.
    func testRemoving_partOfTheWord_dropsTheReadingsThatBeginOtherwise() {
        XCTAssertEqual(
            SwipedTail(rawInput: "tsua", otherRawInputs: ["tsau", "tsuan"]).removing(front: "tsu"),
            SwipedTail(rawInput: "a", otherRawInputs: ["an"]),
        )
    }

    /// What the swipe may mean stays with its word (English Words in Taigi), until a tone makes it a Taigi one.
    func testReadings_goWithTheWordUntilAToneIsAdded() {
        let readings = [RustEngineBridge.TouchReading(word: "line", probability: 0.6, isEnglish: true)]
        let tail = SwipedTail(rawInput: "gua line", otherRawInputs: [], readings: readings)
        XCTAssertEqual(tail.removing(front: "gua ")?.readings, readings)
        XCTAssertEqual(tail.adding("2")?.readings, [])
    }

    func testRemoving_theWholeText_orTextThatBeginsOtherwise_leavesNothing() {
        XCTAssertNil(tail.removing(front: "gua tshi"))
        XCTAssertNil(tail.removing(front: "gua tshi an"))
        XCTAssertNil(tail.removing(front: "kua "))
    }
}
