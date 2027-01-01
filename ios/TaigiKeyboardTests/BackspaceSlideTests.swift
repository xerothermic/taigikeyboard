import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins what a finger that slides left from Backspace takes and brings back (`BackspaceSlide`), and that
/// a touch is either a slide or a hold (`BackspaceHold`). That the handler runs it on the drags
/// KeyboardKit reports is in `ActionHandlerBackspaceSlideTests`.
final class BackspaceSlideTests: XCTestCase {
    /// The place of a word on the way: from there on that many are gone.
    private func place(ofWord count: Int) -> Double {
        BackspaceSlide.headStart + BackspaceSlide.wordTravel * Double(count)
    }

    /// Writes `edit` into `document` as a host does.
    private func write(_ edit: BackspaceSlide.Edit?, into document: inout String) {
        guard let edit else { return }
        XCTAssertEqual(edit.textBefore, document)
        XCTAssertTrue(edit.deleteCount == 0 || edit.insertedText.isEmpty, "\(edit)")
        document.removeLast(edit.deleteCount)
        document += edit.insertedText
        XCTAssertEqual(edit.textAfter, document)
    }

    /// What `text` becomes as the finger reaches each of `places`. Without `left`, the touch-down
    /// deleted a character.
    private func texts(_ text: String, left: String? = nil, at places: [Double]) -> [String] {
        var document = left ?? String(text.dropLast())
        var slide = BackspaceSlide(found: text, left: document)
        return places.map { place in
            write(slide.move(to: place), into: &document)
            return document
        }
    }

    // MARK: - Travel

    func testBackspaceSlide_begins_afterALetterKeyOfTravelMostlySideways() {
        XCTAssertFalse(BackspaceSlide.begins(at: 32.9, drift: 0))
        XCTAssertTrue(BackspaceSlide.begins(at: 33, drift: 0))
        XCTAssertTrue(BackspaceSlide.begins(at: 33, drift: 33))
        XCTAssertFalse(BackspaceSlide.begins(at: 33, drift: 34))
        XCTAssertFalse(BackspaceSlide.begins(at: -40, drift: 0), "to the right")
    }

    func testBackspaceSlide_everyStretch_takesAWord() {
        XCTAssertEqual(
            texts("one two three four", at: [20, 32.9, 33, 54.9, 55, 77, 99, 300]),
            [
                "one two three fou", "one two three fou", "one two three ", "one two three ", "one two ", "one ", "", "",
            ],
        )
    }

    func testBackspaceSlide_wayBack_bringsTheWordsBack() {
        XCTAssertEqual(
            texts("one two three four", at: [77, 66, 65.9, 44, 43.9, 22, 21.9, 0, -50]),
            [
                "one ", "one ", "one two ", "one two ", "one two three ", "one two three ", "one two three four",
                "one two three four", "one two three four",
            ],
        )
    }

    /// The finger back at its start takes the words anew.
    func testBackspaceSlide_backAndForth_endsWhereTheFingerIs() {
        XCTAssertEqual(
            texts("one two three", at: [55, 0, 33, 0, 55, 44, 33]),
            ["one ", "one two three", "one two ", "one two three", "one ", "one ", "one two "],
        )
    }

    /// A finger that trembles at the place of a word writes once.
    func testBackspaceSlide_restingAtAPlace_doesNotFlicker() {
        var slide = BackspaceSlide(found: "one two three", left: "one two thre")
        let edits = [54.5, 55.5, 54.5, 55.5, 50, 56, 45].compactMap { slide.move(to: $0) }
        XCTAssertEqual(edits.map(\.textAfter), ["one two ", "one "])
    }

    func testBackspaceSlide_fastFinger_takesSeveralWordsInOneEdit() {
        var slide = BackspaceSlide(found: "one two three", left: "one two thre")
        XCTAssertEqual(slide.move(to: 77)?.deleteCount, 12)
        XCTAssertEqual(slide.move(to: 0)?.insertedText, "one two three")
    }

    // MARK: - First word

    /// The touch-down's character belongs to the first word: together they are one step.
    func testBackspaceSlide_firstWord_isTheRestOfWhatTheTouchDownBegan() {
        XCTAssertEqual(texts("say hello", at: [33]), ["say "])
        XCTAssertEqual(texts("say hello ", at: [33]), ["say "])
        XCTAssertEqual(texts("say hello.", at: [33]), ["say "])
    }

    func testBackspaceSlide_touchDownTookAWholeWord_takesTheNextOne() {
        XCTAssertEqual(texts("say I", at: [33, 0]), ["", "say I"])
        XCTAssertEqual(texts("say hello ", left: "say ", at: [33, 0]), ["", "say hello "], "a swiped word taken back")
    }

    /// A selection was deleted, or an auto-correction taken back: that is not undone by the slide.
    func testBackspaceSlide_touchDownChangedOtherText_goesBackToWhatItLeft() {
        XCTAssertEqual(texts("one two", left: "one two", at: [33, 0]), ["one ", "one two"])
        XCTAssertEqual(texts("say the ", left: "say teh", at: [33, 0]), ["say ", "say teh"])
    }

    // MARK: - Start of the line

    func testBackspaceSlide_stopsAtTheStartOfTheLine() {
        XCTAssertEqual(
            texts("one\ntwo three", at: [33, 55, 300, 44, 43.9, 0]),
            ["one\ntwo ", "one\n", "one\n", "one\n", "one\ntwo ", "one\ntwo three"],
        )
        XCTAssertEqual(texts("one\n  two", at: [33, 55, 77]), ["one\n  ", "one\n", "one\n"], "indentation goes")
        XCTAssertEqual(texts("\u{FFFC}two", at: [33, 55]), ["\u{FFFC}", "\u{FFFC}"])
    }

    /// Only what can be typed again comes back.
    func testBackspaceSlide_touchDownTookALineBreakOrAnAttachment_leavesItDeleted() {
        XCTAssertEqual(texts("one two\n", at: [33, 0]), ["one ", "one two"])
        XCTAssertEqual(texts("one two\u{FFFC}", at: [33, 0]), ["one ", "one two"])
    }

    func testBackspaceSlide_nothingBeforeTheCaret_writesNothing() {
        for (found, left) in [("", ""), ("a", ""), ("one\n\n", "one\n"), ("one\na", "one\n")] {
            var slide = BackspaceSlide(found: found, left: left)
            XCTAssertNil(slide.move(to: 200), found)
        }
    }

    // MARK: - Scripts

    func testBackspaceSlide_takesWordsAsTheHeldKeyDoes() {
        XCTAssertEqual(texts("lí beh khì--bô? ", at: [33, 55, 77]), ["lí beh ", "lí ", ""])
        XCTAssertEqual(texts("我欲去臺灣", at: [33, 55, 77, 0]), ["我欲去", "我", "", "我欲去臺灣"])
        XCTAssertEqual(texts("好o\u{0358}-á 👍🏽👍🏽", at: [33, 55, 0]), ["好o\u{0358}-á ", "好", "好o\u{0358}-á 👍🏽👍🏽"])
    }

    // MARK: - Any way a finger can go

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// The document is always one with whole words gone, and the same for the same place on the way
    /// out; the finger back at its start has changed nothing.
    func testBackspaceSlide_anyPath_keepsTheDocumentInStep() {
        var generator = SeededGenerator(state: 20_270_101)
        let texts = [
            "one two three four five", "  lí hó, 臺灣人!  ", "我欲去臺灣tâi-oân 食飯🍚🍚", "a b c d e f g", "first line\nsecond line here",
            "ㄍㄨㄚˋ ㄅㆤㆷ\u{0307}", "“quoted” words… and (more)",
        ]
        for text in texts {
            for _ in 0 ..< 40 {
                let left = String(text.dropLast())
                var document = left
                var slide = BackspaceSlide(found: text, left: left)
                var travel = 0.0
                for _ in 0 ..< 60 {
                    travel += Double.random(in: -45 ... 50, using: &generator)
                    write(slide.move(to: travel), into: &document)
                    XCTAssertTrue(text.hasPrefix(document))
                    XCTAssertTrue(slide.knows(document))
                }
                let hasSlid = document != left
                write(slide.move(to: 200), into: &document)
                var untouched = BackspaceSlide(found: text, left: left)
                XCTAssertEqual(document, untouched.move(to: 200)?.textAfter ?? left)
                write(slide.move(to: 0), into: &document)
                XCTAssertEqual(document, text, "slid before: \(hasSlid)")
            }
        }
    }

    // MARK: - The host's report

    func testBackspaceSlide_knows_everyTextItWentThrough() {
        var slide = BackspaceSlide(found: "one two three", left: "one two thre")
        _ = slide.move(to: 55)
        for reported in ["one two three", "one two thre", "one two ", "one ", "two ", "before one ", "one\u{00A0}", "", nil] {
            XCTAssertTrue(slide.knows(reported), "\(String(describing: reported))")
        }
        for reported in ["on", "one two thr", "other ", "one two three four"] {
            XCTAssertFalse(slide.knows(reported), reported)
        }
    }

    // MARK: - Slide or hold

    /// A touch that deleted the last character of `text` in the document.
    private func touch(on text: String) -> BackspaceHold {
        var hold = BackspaceHold()
        hold.touchDown(at: 0)
        hold.noteEdit(before: text, after: String(text.dropLast()))
        return hold
    }

    func testBackspaceHold_slide_repeatsNoMore() {
        var hold = touch(on: "one two three")
        XCTAssertEqual(hold.slide(to: 40, drift: 5, reported: { "one two thre" })?.textAfter, "one two ")
        XCTAssertEqual(hold.repeatStep(at: 0.5, takesWords: true), .nothing)
        XCTAssertEqual(hold.repeatStep(at: 2.5, takesWords: true), .nothing)
        XCTAssertEqual(hold.slide(to: 0, drift: 60, reported: { "one two " })?.textAfter, "one two three")
        XCTAssertEqual(hold.repeatStep(at: 2.6, takesWords: true), .nothing, "back at the start it is still a slide")
        XCTAssertTrue(hold.lift())
        XCTAssertNil(hold.slide(to: 90, drift: 0, reported: { "one two three" }), "the finger is up")
    }

    func testBackspaceHold_repeated_slidesNoMore() {
        var hold = touch(on: "one two three")
        XCTAssertNil(hold.slide(to: 30, drift: 0, reported: { "one two thre" }), "not far enough")
        XCTAssertEqual(hold.repeatStep(at: 0.5, takesWords: true), .character)
        XCTAssertNil(hold.slide(to: 90, drift: 0, reported: { "one two thr" }))
        XCTAssertEqual(hold.repeatStep(at: 0.6, takesWords: true), .character)
    }

    /// The touch went down on a composition, or on text the host does not report.
    func testBackspaceHold_noKnownText_staysAHold() {
        var hold = BackspaceHold()
        hold.touchDown(at: 0)
        XCTAssertNil(hold.slide(to: 90, drift: 0, reported: { "one two" }))
        XCTAssertEqual(hold.repeatStep(at: 0.5, takesWords: false), .character)
    }

    /// At the start of a line there is no word to take; the held key goes on over the line break.
    func testBackspaceHold_slideWithoutAWord_staysAHold() {
        var hold = touch(on: "one\n\n")
        XCTAssertNil(hold.slide(to: 90, drift: 0, reported: { "one\n" }))
        XCTAssertEqual(hold.repeatStep(at: 0.5, takesWords: true), .character)
    }

    func testBackspaceHold_otherKeyDown_endsTheSlide() {
        var hold = touch(on: "one two three")
        XCTAssertNotNil(hold.slide(to: 40, drift: 0, reported: { "one two thre" }))
        hold.interrupt()
        XCTAssertNil(hold.slide(to: 0, drift: 0, reported: { "one two x" }))
    }

    /// A tag that the host deletes whole, a caret that moved: the slide would write in the wrong place.
    func testBackspaceHold_hostHasOtherText_endsTheSlide() {
        var hold = touch(on: "hi @Ann")
        XCTAssertNil(hold.slide(to: 40, drift: 0, reported: { "hi " }))
        XCTAssertNil(hold.slide(to: 60, drift: 0, reported: { "hi @An" }))
        XCTAssertEqual(hold.repeatStep(at: 0.5, takesWords: true), .nothing)

        hold = touch(on: "ask @Ann now")
        XCTAssertNotNil(hold.slide(to: 40, drift: 0, reported: { "ask @Ann no" }))
        XCTAssertNotNil(hold.slide(to: 60, drift: 0, reported: { "ask @Ann " }))
        XCTAssertNil(hold.slide(to: 0, drift: 0, reported: { "as" }))
    }

    func testBackspaceHold_lateHost_slidesOn() {
        var hold = touch(on: "one two three")
        XCTAssertEqual(hold.slide(to: 40, drift: 0, reported: { "one two three" })?.textAfter, "one two ")
        XCTAssertEqual(hold.slide(to: 60, drift: 0, reported: { "one two three" })?.textAfter, "one ")
        XCTAssertEqual(hold.slide(to: 0, drift: 0, reported: { nil })?.textAfter, "one two three")
    }
}
