import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins what the engine is told of letters that may be an English word: the English word before them and how they
/// came to be there (`EnglishInTaigi`).
final class EnglishInTaigiTests: XCTestCase {
    private var textBeforeCaret = ""
    private var isCorrecting = false
    private let touches = TypedTouches()
    private lazy var english = EnglishInTaigi(
        typedTouches: touches,
        textBeforeCaret: { [unowned self] in textBeforeCaret },
        isCorrecting: { [unowned self] in isCorrecting },
    )

    func testWordBeforeCaret_isTheEnglishWordThatTheLastCommitWrote() {
        english.lastWord = "typing"
        for (text, word) in [
            ("typing ", "typing"), ("台語 typing ", "typing"), ("typing  ", "typing"),
            ("", ""), ("typing", ""), ("typing, ", ""), ("typing\n", ""), ("台語", ""), ("typing in ", ""),
        ] {
            textBeforeCaret = text
            XCTAssertEqual(english.wordBeforeCaret, word, "\"\(text)\"")
        }
        english.lastWord = nil
        textBeforeCaret = "taigi "
        XCTAssertEqual(english.wordBeforeCaret, "", "no English word, whatever its letters")
    }

    /// The word before is the one that stood there when the composition began.
    func testPendingWord_ofTypedLetters() throws {
        english.lastWord = "typing"
        textBeforeCaret = "typing "
        english.compositionBegins()
        textBeforeCaret = "typing in"
        let key = try XCTUnwrap(DrawnSwipe.qwerty.first { $0.letter == "i" })
        let point = DrawnSwipe.center(of: "i")
        touches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
        touches.typing("i") { english.lettersChanged(from: "", to: "i") }
        english.lettersChanged(from: "i", to: "in")

        XCTAssertEqual(
            english.pendingWord("in", swiped: []),
            .init(
                origin: .typed(.init(text: "in", points: [point, nil], keys: DrawnSwipe.qwerty), previousWord: "typing"),
                isCorrected: false,
            ),
        )
        isCorrecting = true
        XCTAssertTrue(english.pendingWord("in", swiped: []).isCorrected)

        textBeforeCaret = "typing in. "
        english.compositionBegins()
        XCTAssertEqual(
            english.pendingWord("a", swiped: []).origin,
            .typed(.untouched("a"), previousWord: ""),
        )
    }

    func testPendingWord_ofASwipe_isAllItMayMean() {
        let readings = [
            RustEngineBridge.TouchReading(word: "line", probability: 0.6, isEnglish: true),
            RustEngineBridge.TouchReading(word: "lin", probability: 0.2),
        ]
        XCTAssertEqual(
            english.pendingWord("line", swiped: readings),
            .init(origin: .swiped(readings), isCorrected: false),
        )
    }
}
