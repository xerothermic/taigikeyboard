import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins what the engine is told of letters composed in Taigi: the English word before them and how they
/// came to be there (`PendingLetters`).
final class PendingLettersTests: XCTestCase {
    private var textBeforeCaret = ""
    private var isEnglishCorrected = false
    private var isTaigiCorrected = false
    private let touches = TypedTouches()
    private lazy var letters = PendingLetters(
        typedTouches: touches,
        textBeforeCaret: { [unowned self] in textBeforeCaret },
        isEnglishCorrected: { [unowned self] in isEnglishCorrected },
        isTaigiCorrected: { [unowned self] in isTaigiCorrected },
    )

    func testWordBeforeCaret_isTheEnglishWordThatTheLastCommitWrote() {
        letters.lastWord = "typing"
        for (text, word) in [
            ("typing ", "typing"), ("台語 typing ", "typing"), ("typing  ", "typing"),
            ("", ""), ("typing", ""), ("typing, ", ""), ("typing\n", ""), ("台語", ""), ("typing in ", ""),
        ] {
            textBeforeCaret = text
            XCTAssertEqual(letters.wordBeforeCaret, word, "\"\(text)\"")
        }
        letters.lastWord = nil
        textBeforeCaret = "taigi "
        XCTAssertEqual(letters.wordBeforeCaret, "", "no English word, whatever its letters")
    }

    /// The word before is the one that stood there when the composition began.
    func testPendingWord_ofTypedLetters() throws {
        letters.lastWord = "typing"
        textBeforeCaret = "typing "
        letters.compositionBegins()
        textBeforeCaret = "typing in"
        let key = try XCTUnwrap(DrawnSwipe.qwerty.first { $0.letter == "i" })
        let point = DrawnSwipe.center(of: "i")
        touches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
        touches.typing("i") { letters.lettersChanged(from: "", to: "i") }
        letters.lettersChanged(from: "i", to: "in")

        XCTAssertEqual(
            letters.pendingWord("in", swiped: []),
            .init(
                origin: .typed(.init(text: "in", points: [point, nil], keys: DrawnSwipe.qwerty), previousWord: "typing"),
                isEnglishCorrected: false,
                isTaigiCorrected: false,
            ),
        )
        isEnglishCorrected = true
        XCTAssertTrue(letters.pendingWord("in", swiped: []).isEnglishCorrected)
        XCTAssertFalse(letters.pendingWord("in", swiped: []).isTaigiCorrected)
        isTaigiCorrected = true
        XCTAssertTrue(letters.pendingWord("in", swiped: []).isTaigiCorrected)

        textBeforeCaret = "typing in. "
        letters.compositionBegins()
        XCTAssertEqual(
            letters.pendingWord("a", swiped: []).origin,
            .typed(.untouched("a"), previousWord: ""),
        )
    }

    /// trace: §71 and §70 compare the letters with the pending text without the spaces at its ends.
    func testPendingWord_isToldWithoutTheSpacesAtItsEnds() throws {
        let key = try XCTUnwrap(DrawnSwipe.qwerty.first { $0.letter == "i" })
        let point = DrawnSwipe.center(of: "i")
        touches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
        touches.typing("i") { letters.lettersChanged(from: " a ", to: " a i") }
        letters.lettersChanged(from: " a i", to: " a i ")
        XCTAssertEqual(
            letters.pendingWord(" a i ", swiped: []).origin,
            .typed(.init(text: "a i", points: [nil, nil, point], keys: DrawnSwipe.qwerty), previousWord: ""),
        )
        XCTAssertEqual(letters.pendingWord("  ", swiped: []).origin, .typed(.untouched(""), previousWord: ""))
    }

    func testPendingWord_ofASwipe_isAllItMayMean() {
        let readings = [
            RustEngineBridge.TouchReading(word: "line", probability: 0.6, isEnglish: true),
            RustEngineBridge.TouchReading(word: "lin", probability: 0.2),
        ]
        XCTAssertEqual(
            letters.pendingWord("line", swiped: readings),
            .init(origin: .swiped(readings), isEnglishCorrected: false, isTaigiCorrected: false),
        )
    }
}
