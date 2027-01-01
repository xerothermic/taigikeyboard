import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins what a held Backspace deletes: on which repeats a character and on which a word
/// (`BackspaceHold`), and how much text a word is (`BackspaceWord`). That the handler runs it on
/// KeyboardKit's gestures is in `ActionHandlerBackspaceTests`.
///
/// Times are seconds from touch-down; KeyboardKit repeats at 0.5 s and every 0.1 s from then on.
final class BackspaceHoldTests: XCTestCase {
    /// A key that went down at time 0.
    private func heldKey() -> BackspaceHold {
        var hold = BackspaceHold()
        hold.touchDown(at: 0)
        return hold
    }

    /// The repeats KeyboardKit sends between two times, both included.
    private func repeats(from start: TimeInterval, to end: TimeInterval) -> [TimeInterval] {
        (0 ... Int(((end - start) / 0.1).rounded())).map { start + Double($0) * 0.1 }
    }

    private func steps(
        of hold: inout BackspaceHold,
        from start: TimeInterval,
        to end: TimeInterval,
        takesWords: Bool = true,
    ) -> [BackspaceHold.Step] {
        repeats(from: start, to: end).map { hold.repeatStep(at: $0, takesWords: takesWords) }
    }

    // MARK: - Characters, then words

    func testBackspaceHold_repeatsInTheFirstTwoSeconds_takeOneCharacterEach() {
        var hold = heldKey()
        let steps = steps(of: &hold, from: 0.5, to: 1.9)
        XCTAssertEqual(steps, Array(repeating: .character, count: 15))
    }

    func testBackspaceHold_afterTwoSeconds_takesAWordOnEverySecondRepeat() {
        var hold = heldKey()
        _ = steps(of: &hold, from: 0.5, to: 1.9)
        XCTAssertEqual(
            steps(of: &hold, from: 2.05, to: 2.65),
            [.word, .nothing, .word, .nothing, .word, .nothing, .word],
        )
    }

    /// At the start of a line, or in a host that reports no text, the key keeps its pace.
    func testBackspaceHold_withoutTextToReadWordsFrom_staysWithCharacters() {
        var hold = heldKey()
        XCTAssertEqual(
            steps(of: &hold, from: 2.05, to: 2.55, takesWords: false),
            Array(repeating: .character, count: 6),
        )
    }

    // MARK: - Lift

    func testBackspaceHold_lift_tellsAHoldFromATap() {
        var tap = heldKey()
        XCTAssertFalse(tap.lift())

        var hold = heldKey()
        _ = hold.repeatStep(at: 0.5, takesWords: true)
        XCTAssertTrue(hold.lift())
        XCTAssertFalse(hold.lift(), "`.end` follows `.release`")
    }

    func testBackspaceHold_repeatAfterTheLift_deletesNothing() {
        var hold = heldKey()
        _ = hold.repeatStep(at: 0.5, takesWords: true)
        _ = hold.lift()
        XCTAssertEqual(hold.repeatStep(at: 0.6, takesWords: true), .nothing)
    }

    func testBackspaceHold_eachTouchStartsOver() {
        var hold = heldKey()
        _ = steps(of: &hold, from: 0.5, to: 3)
        _ = hold.lift()
        hold.touchDown(at: 4)
        XCTAssertEqual(hold.repeatStep(at: 4.5, takesWords: true), .character)
    }

    // MARK: - Another key

    func testBackspaceHold_anotherKeyGoingDown_stopsTheRepeats() {
        var hold = heldKey()
        _ = hold.repeatStep(at: 0.5, takesWords: true)
        hold.interrupt()
        XCTAssertEqual(steps(of: &hold, from: 0.6, to: 3), Array(repeating: .nothing, count: 25))
        hold.touchDown(at: 5)
        XCTAssertEqual(hold.repeatStep(at: 5.5, takesWords: true), .character)
    }

    // MARK: - A composition emptied while the key is held

    /// The key rests after the composition is gone, then goes on in the document as if pressed anew.
    func testBackspaceHold_emptiedComposition_restsBeforeTheDocument() {
        var hold = heldKey()
        XCTAssertEqual(steps(of: &hold, from: 0.5, to: 0.9, takesWords: false), Array(repeating: .character, count: 5))
        hold.compositionEmptied(at: 0.9)
        XCTAssertEqual(steps(of: &hold, from: 1, to: 1.6), Array(repeating: .nothing, count: 7))
        XCTAssertEqual(steps(of: &hold, from: 1.75, to: 2.85), Array(repeating: .character, count: 12))
        XCTAssertEqual(hold.repeatStep(at: 2.95, takesWords: true), .word)
    }

    /// A long composition cleared by a long hold is no reason to start the document with words.
    func testBackspaceHold_compositionEmptiedLate_startsTheDocumentWithCharacters() {
        var hold = heldKey()
        _ = steps(of: &hold, from: 0.5, to: 4, takesWords: false)
        hold.compositionEmptied(at: 4)
        XCTAssertEqual(hold.repeatStep(at: 4.85, takesWords: true), .character)
        XCTAssertEqual(hold.repeatStep(at: 5.95, takesWords: true), .character)
        XCTAssertEqual(hold.repeatStep(at: 6.05, takesWords: true), .word)
    }

    /// The finger that emptied it at touch-down has longer than KeyboardKit's first repeat to lift.
    func testBackspaceHold_compositionEmptiedAtTouchDown_skipsTheFirstRepeats() {
        var hold = heldKey()
        hold.compositionEmptied(at: 0)
        XCTAssertEqual(steps(of: &hold, from: 0.5, to: 0.7), Array(repeating: .nothing, count: 3))
        XCTAssertFalse(hold.lift())
    }

    // MARK: - Text before the caret

    func testBackspaceHold_textBeforeCaret_isTheHostsUntilTheTouchDeletes() {
        let hold = heldKey()
        XCTAssertEqual(hold.textBeforeCaret(reported: "one two"), "one two")
        XCTAssertNil(hold.textBeforeCaret(reported: nil))
    }

    func testBackspaceHold_textBeforeCaret_isWhatTheDeletesLeftWhileTheHostIsLate() {
        var hold = heldKey()
        hold.noteDelete(before: "one two", after: "one tw")
        hold.noteDelete(before: "one tw", after: "one t")
        XCTAssertEqual(hold.textBeforeCaret(reported: "one two"), "one t")
        XCTAssertEqual(hold.textBeforeCaret(reported: "one tw"), "one t")
        XCTAssertEqual(hold.textBeforeCaret(reported: "one t"), "one t")
    }

    func testBackspaceHold_textBeforeCaret_isWhatTheDeletesLeftWhenTheHostReportsNone() {
        var hold = heldKey()
        hold.noteDelete(before: "a", after: "")
        XCTAssertEqual(hold.textBeforeCaret(reported: nil), "")
    }

    /// A host that reports one line at a time has the line before once the break is gone.
    func testBackspaceHold_textBeforeCaret_takesANewReport() {
        var hold = heldKey()
        hold.noteDelete(before: "\n", after: "")
        XCTAssertEqual(hold.textBeforeCaret(reported: "the line before"), "the line before")
    }

    func testBackspaceHold_textBeforeCaret_forgetsWithTheTouch() {
        var hold = heldKey()
        hold.noteDelete(before: "one", after: "on")
        _ = hold.lift()
        XCTAssertEqual(hold.textBeforeCaret(reported: "one"), "one")
    }

    // MARK: - Words

    /// What is left of a text after each step, until it is empty.
    private func stepsBack(through text: String) -> [String] {
        var rest = text
        var left: [String] = []
        while !rest.isEmpty {
            let length = BackspaceWord.length(atEndOf: rest)
            guard length > 0 else {
                XCTFail("no step from \(rest)")
                break
            }
            rest = String(rest.dropLast(length))
            left.append(rest)
        }
        return left
    }

    func testBackspaceWord_english() {
        XCTAssertEqual(stepsBack(through: "we don't know"), ["we don't ", "we ", ""])
        XCTAssertEqual(stepsBack(through: "one two  "), ["one ", ""])
        XCTAssertEqual(stepsBack(through: "a well-known one"), ["a well-known ", "a ", ""])
    }

    func testBackspaceWord_marksGoWithTheWordBeforeThem() {
        XCTAssertEqual(stepsBack(through: "yes, sir."), ["yes, ", ""])
        XCTAssertEqual(stepsBack(through: "(really?) "), ["(", ""])
    }

    func testBackspaceWord_romanizedTaigi_isOneWordWithItsHyphens() {
        for word in ["tâi-gí", "khì--ah", "ta̍k-ke", "hó͘-lâng", "peh-ōe-jī"] {
            XCTAssertEqual(stepsBack(through: "i " + word), ["i ", ""], word)
        }
    }

    func testBackspaceWord_hanji_isUpToTwoCharacters() {
        XCTAssertEqual(stepsBack(through: "我欲去臺灣"), ["我欲去", "我", ""])
        XCTAssertEqual(stepsBack(through: "我欲去臺灣。"), ["我欲去", "我", ""])
        XCTAssertEqual(stepsBack(through: "𪜶兜"), [""], "𪜶 is outside the basic plane")
    }

    func testBackspaceWord_mixedScripts_endsWhereTheScriptDoes() {
        XCTAssertEqual(stepsBack(through: "我ài你"), ["我ài", "我", ""])
        XCTAssertEqual(stepsBack(through: "line 3我"), ["line 3", "line ", ""])
    }

    func testBackspaceWord_bopomofo_isASyllable() {
        XCTAssertEqual(stepsBack(through: "ㄉㄞˊㆣㄧˋ"), ["ㄉㄞˊ", ""])
        XCTAssertEqual(stepsBack(through: "ㄉㄚㆻ\u{0307}ㄍㆤ"), ["ㄉㄚㆻ\u{0307}", ""], "tone 8 is a dot over the coda")
    }

    func testBackspaceWord_emoji_isUpToTwo() {
        XCTAssertEqual(stepsBack(through: "hi 👨‍👩‍👧👍🏽🇹🇼"), ["hi 👨‍👩‍👧", "hi ", ""])
        XCTAssertEqual(stepsBack(through: "7️⃣7"), ["7️⃣", ""], "a keycap is no digit")
    }

    /// Line breaks and attachments go one at a time: a whole line must not vanish with its neighbour.
    func testBackspaceWord_lineBreaksAndAttachments_areStepsOfTheirOwn() {
        XCTAssertEqual(stepsBack(through: "one\ntwo"), ["one\n", "one", ""])
        XCTAssertEqual(stepsBack(through: "one\n\n"), ["one\n", "one", ""])
        XCTAssertEqual(stepsBack(through: "one\n  "), ["one\n", "one", ""])
        XCTAssertEqual(stepsBack(through: "see \u{FFFC}\u{FFFC} "), ["see \u{FFFC}\u{FFFC}", "see \u{FFFC}", "see ", ""])
    }

    func testBackspaceWord_emptyText_isZero() {
        XCTAssertEqual(BackspaceWord.length(atEndOf: ""), 0)
        XCTAssertEqual(BackspaceWord.length(atEndOf: "   "), 3)
    }
}
