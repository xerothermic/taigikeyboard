// Pins which touch belongs to which letter before the caret (`TypedTouches`).

import CoreGraphics
@testable import TaigiKeyboard
import XCTest

final class TypedTouchesTests: XCTestCase {
    private let keys = DrawnSwipe.qwerty
    private let touches = TypedTouches()

    private func key(_ letter: Character) -> SwipePath.Key {
        keys.first { $0.letter == String(letter) }!
    }

    /// Puts a finger down on `letter`, `offset` points right of the middle of its key. Returns where.
    @discardableResult
    private func down(_ letter: Character, right offset: CGFloat = 0) -> CGPoint {
        let center = DrawnSwipe.center(of: letter)
        let point = CGPoint(x: center.x + offset, y: center.y)
        touches.fingerCameDown(on: key(letter), at: point, of: keys)
        return point
    }

    /// The key of `text` writes it.
    private func write(_ text: String) {
        touches.typing(text) { touches.wrote(text) }
    }

    /// Types `letters` one after the other. Returns where the fingers came down.
    @discardableResult
    private func type(_ letters: String) -> [CGPoint] {
        letters.map { letter in
            let point = down(letter, right: 3)
            write(String(letter))
            return point
        }
    }

    // MARK: - The points of a word

    func testWord_hasThePointOfEachLetterAndTheKeys() {
        let points = type("the")
        XCTAssertEqual(touches.word("the"), .init(text: "the", points: points, keys: keys))
    }

    /// The key keeps its letter whatever its case, and the host may write the word in its own.
    func testWord_ofCapitals() {
        let point = down("t")
        write("T")
        let others = type("he")
        XCTAssertEqual(touches.word("The").points, [point] + others)
        XCTAssertEqual(touches.word("the").points, [point] + others)
    }

    /// Two thumbs overlap: both are down before the first letter is written.
    func testWord_ofOverlappingFingers() {
        let first = down("t", right: -5)
        let second = down("h", right: 5)
        write("t")
        write("h")
        XCTAssertEqual(touches.word("th").points, [first, second])
    }

    func testWord_ofADoubledLetter() {
        let first = down("o", right: -5)
        write("o")
        let second = down("o", right: 5)
        write("o")
        XCTAssertEqual(touches.word("oo").points, [first, second])
    }

    /// A touch that typed nothing (it became a swipe, or picked from a callout) is not another letter's.
    func testWord_leavesOutTouchesThatTypedNothing() {
        down("a", right: -9)
        let point = down("t")
        write("t")
        XCTAssertEqual(touches.word("t").points, [point])

        // Its own key's old touch does not come back either.
        write("a")
        XCTAssertEqual(touches.word("ta").points, [point, nil])
    }

    func testWord_withWhatStandsBehindIt() {
        let points = type("the")
        touches.wrote(" ")
        XCTAssertEqual(touches.word("the", before: " ").points, points)
        XCTAssertEqual(touches.word("the", before: "\u{00A0}").points, points, "the host's own space")
        XCTAssertEqual(touches.word("the", before: ", ").points, [nil, nil, nil], "another text")
    }

    func testWord_afterBackspace() {
        let points = type("tha")
        touches.deletedBackward()
        let last = type("e")
        XCTAssertEqual(touches.word("the").points, points.dropLast() + last)
    }

    /// What no finger typed has no point: the text before the field was opened, a pick, a swipe.
    func testWord_writtenOtherwise_hasNoPoint() {
        let points = type("lo")
        XCTAssertEqual(touches.word("hello").points, [nil, nil, nil] + points)

        touches.forgetText()
        touches.wrote("hello")
        XCTAssertEqual(touches.word("hello"), .init(text: "hello", points: Array(repeating: nil, count: 5), keys: []))
    }

    /// A space or an apostrophe that the keyboard writes with a letter is not the key's.
    func testWord_ofAKeyThatWritesMore() {
        let point = down("w")
        touches.typing("w") { touches.wrote(" w") }
        XCTAssertEqual(touches.word("w").points, [point])
        XCTAssertFalse(touches.hasTypedEnd(of: "say "))
    }

    /// One point for each Unicode scalar, as the engine counts them.
    func testWord_ofALetterWithAMark() {
        let point = down("e")
        write("e")
        write("e\u{301}")
        XCTAssertEqual(touches.word("ee\u{301}").points, [point, nil, nil])
    }

    /// The caret stands at another word: the letters typed last are not its.
    func testWord_whereTheCaretWasMoved_hasNoPoint() {
        type("the")
        XCTAssertEqual(touches.word("dog").points, [nil, nil, nil])
        XCTAssertEqual(touches.word("dog").keys, [])
    }

    func testWord_afterForgetText_hasNoPoint() {
        type("the")
        touches.forgetText()
        XCTAssertEqual(touches.word("the").points, [nil, nil, nil])
    }

    // MARK: - Letters being composed

    /// The letters of a composition are followed as a whole: what was added to them, deleted from their end or
    /// taken from their front by a pick.
    func testComposed_followsTheLettersOfAComposition() {
        var points: [CGPoint] = []
        for (before, after) in [("", "g"), ("g", "gu"), ("gu", "gua"), ("gua", "guat")] {
            points.append(down(after.last!, right: 3))
            touches.typing(String(after.last!)) { touches.composed(after, after: before) }
        }
        XCTAssertEqual(touches.word("guat").points, points)

        touches.composed("gu", after: "guat")
        XCTAssertEqual(touches.word("gu").points, Array(points.prefix(2)))
        touches.composed("u", after: "gu")
        XCTAssertEqual(touches.word("u").points, [points[1]], "a pick took the front")
    }

    /// The first of two equal words was picked, or the last one deleted.
    func testComposed_ofEqualFrontAndEnd_knowsNoTouch() {
        type("guagua")
        touches.composed("gua", after: "guagua")
        XCTAssertEqual(touches.word("gua").points, [nil, nil, nil])
    }

    func testComposed_withOtherLettersOrNone_knowsNoTouch() {
        type("gu")
        touches.composed("kui", after: "gu")
        XCTAssertEqual(touches.word("gu").points, [nil, nil])
        type("gu")
        touches.composed("", after: "gu")
        XCTAssertEqual(touches.word("gu").points, [nil, nil])
    }

    /// The keyboard was turned: the old points lie on other keys.
    func testWord_onKeysThatMoved_hasOnlyTheNewPoints() {
        type("th")
        let turned = keys.map { SwipePath.Key(letter: $0.letter, frame: $0.frame.offsetBy(dx: 40, dy: 0)) }
        let point = CGPoint(x: 150, y: 20)
        touches.fingerCameDown(on: turned[2], at: point, of: turned)
        write("e")
        XCTAssertEqual(touches.word("the"), .init(text: "the", points: [nil, nil, point], keys: turned))
    }

    /// The split keyboard draws `g` in both halves, and the engine takes one key for a letter.
    func testWord_ofAKeyDrawnTwice_hasThePointsOfTheFirst() {
        let twin = SwipePath.Key(letter: "g", frame: key("g").frame.offsetBy(dx: 200, dy: 0))
        let split = keys + [twin]
        let point = DrawnSwipe.center(of: "g")
        touches.fingerCameDown(on: key("g"), at: point, of: split)
        write("g")
        touches.fingerCameDown(on: twin, at: CGPoint(x: point.x + 200, y: point.y), of: split)
        write("g")
        XCTAssertEqual(touches.word("gg"), .init(text: "gg", points: [point, nil], keys: keys))
    }

    // MARK: - Who typed the end of the text

    func testHasTypedEnd_afterAKey() {
        type("teh")
        XCTAssertTrue(touches.hasTypedEnd(of: "teh"))
        XCTAssertTrue(touches.hasTypedEnd(of: "say teh"), "the text before is the host's")
        write("1")
        XCTAssertTrue(touches.hasTypedEnd(of: "teh1"), "a key without a letter")
    }

    func testHasTypedEnd_notAfterASpaceAPickOrASwipe() {
        XCTAssertFalse(touches.hasTypedEnd(of: "teh"), "nothing was typed")
        type("teh")
        touches.wrote(" ")
        XCTAssertFalse(touches.hasTypedEnd(of: "teh "))
        touches.wrote("dog")
        XCTAssertFalse(touches.hasTypedEnd(of: "teh dog"))
        touches.deletedBackward()
        XCTAssertFalse(touches.hasTypedEnd(of: "teh do"))
    }

    func testHasTypedEnd_notWhereTheCaretWasMoved() {
        type("teh")
        XCTAssertFalse(touches.hasTypedEnd(of: "dog"))
        XCTAssertFalse(touches.hasTypedEnd(of: ""))
    }

    /// The caret was moved behind `tom` and two letters typed there.
    func testHasTypedEnd_inAWordBegunBefore() {
        type("hello")
        touches.wrote(" ")
        type("or")
        XCTAssertTrue(touches.hasTypedEnd(of: "see you tomor"))
    }

    /// A host that is a letter behind is not asked to edit what it does not show, also when the letter is
    /// the same as the one before.
    func testHasTypedEnd_notWhileTheHostIsBehind() {
        type("will")
        XCTAssertFalse(touches.hasTypedEnd(of: "I wi"))
        XCTAssertFalse(touches.hasTypedEnd(of: "I wil"))
        XCTAssertTrue(touches.hasTypedEnd(of: "I will"))
    }

    // MARK: - Who typed the whole word

    func testHasTyped_aWordOfWhichKeysTypedEveryLetter() {
        type("xiulan")
        XCTAssertTrue(touches.hasTyped("xiulan"))
        XCTAssertTrue(touches.hasTyped("Xiulan"), "the host's own case")
        write("e\u{301}")
        XCTAssertTrue(touches.hasTyped("xiulane\u{301}"), "an accent, which no finger came down for")
    }

    func testHasTyped_notAWordThatWasWrittenOtherwise() {
        touches.wrote("xiu")
        type("lan")
        XCTAssertFalse(touches.hasTyped("xiulan"), "a pick typed on")
        XCTAssertTrue(touches.hasTyped("lan"))

        touches.forgetText()
        type("lan")
        XCTAssertFalse(touches.hasTyped("lanlan"), "it began in the text from before")
        XCTAssertFalse(touches.hasTyped("dog"), "the caret was moved")
    }

    // MARK: - The last character

    func testLastCharacter_isTheOneBeforeTheCaret() {
        XCTAssertNil(touches.lastCharacter)
        type("lan")
        XCTAssertEqual(touches.lastCharacter, "n")
        touches.wrote(". ")
        XCTAssertEqual(touches.lastCharacter, " ")
        touches.deletedBackward()
        XCTAssertEqual(touches.lastCharacter, ".")
        touches.forgetText()
        XCTAssertNil(touches.lastCharacter)
    }
}
