import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Which page the keyboard goes back to by itself.
final class PageReturnTests: XCTestCase {
    private var pages = PageReturn()
    private var page = Keyboard.KeyboardType.alphabetic
    private var mode = InputMode.english

    override func setUp() {
        pages = PageReturn()
        page = .alphabetic
        mode = .english
    }

    private func turn(to next: Keyboard.KeyboardType) {
        pages.turn(from: page, to: next)
        page = next
    }

    /// Types `marks` one after the other, and says where the keyboard then goes back to.
    private func type(_ marks: String) -> Keyboard.KeyboardType? {
        for mark in marks {
            pages.type(mark == " " ? .space : .character(String(mark)), on: page, in: mode)
        }
        return pages.page
    }

    func testSpaceBehindAMark_bringsTheLetters() {
        for mode in InputMode.allCases {
            for marks in [Keyboard.KeyboardType.numeric, .symbolic] {
                setUp()
                self.mode = mode
                turn(to: marks)
                XCTAssertNil(type("#~"), "\(mode) \(marks)")
                XCTAssertEqual(type(" "), .alphabetic, "\(mode) \(marks)")
                XCTAssertEqual(pages.take(), .alphabetic)
                XCTAssertNil(pages.take(), "once")
            }
        }
    }

    /// It stands between a word and the mark that the page was opened for.
    func testSpaceAheadOfAnyMark_leavesTheMarks() {
        turn(to: .numeric)
        XCTAssertNil(type("  "))
        XCTAssertEqual(type("( "), .alphabetic)
    }

    /// `don't`. Taigi has no such words.
    func testApostrophe_bringsTheLettersInEnglish() {
        for mode in InputMode.allCases {
            for apostrophe in ["'", "’"] {
                setUp()
                self.mode = mode
                turn(to: .numeric)
                XCTAssertEqual(type(apostrophe), mode == .english ? .alphabetic : nil, "\(mode)")
            }
        }
    }

    /// A space behind a mark was typed when the next finger came down, and that is on a page key.
    func testPageKey_hasTheLastWord() {
        turn(to: .numeric)
        XCTAssertEqual(type(". "), .alphabetic)
        turn(to: .symbolic)
        XCTAssertNil(type(" "), "a new page of marks, and none typed yet")
        XCTAssertEqual(type("~ "), .alphabetic)
        turn(to: .emojis)
        XCTAssertNil(pages.take())
    }

    func testField_thatOpensOnTheMarks_keepsThem() {
        page = .numeric
        XCTAssertNil(type("# "))
        turn(to: .symbolic)
        XCTAssertNil(type("~ "))
        turn(to: .alphabetic)
        turn(to: .numeric)
        XCTAssertEqual(type("# "), .alphabetic, "a key has opened them now")
    }

    func testLetters_stay() {
        turn(to: .numeric)
        turn(to: .alphabetic)
        XCTAssertNil(type("don't a "))
    }

    /// A finger has slid from `#+=` to a mark, or from `ABC` to a letter.
    func testSlide_goesBackToItsPage_andTheMarksGoOn() {
        turn(to: .numeric)
        turn(to: .symbolic)
        XCTAssertNil(type("~"))
        pages.goBack(to: .numeric)
        XCTAssertEqual(pages.take(), .numeric)
        page = .numeric
        XCTAssertEqual(type(" "), .alphabetic, "behind the mark of the slide")
        XCTAssertEqual(pages.take(), .alphabetic)

        setUp()
        turn(to: .numeric)
        XCTAssertNil(type("."))
        turn(to: .alphabetic)
        XCTAssertNil(type("g"))
        pages.goBack(to: .numeric)
        XCTAssertEqual(pages.take(), .numeric)
        page = .numeric
        XCTAssertEqual(type(" "), .alphabetic, "behind the mark from before")
    }
}
