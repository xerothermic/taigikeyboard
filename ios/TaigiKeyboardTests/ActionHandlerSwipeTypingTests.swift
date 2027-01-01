import Foundation
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// What the words of a swipe do to the text: how they are written, swapped for an alternative and
/// taken back (`ActionHandler+SwipeTyping`), and what a second finger does to a swipe under way.
@MainActor
final class ActionHandlerSwipeTypingTests: KeyGestureTestCase {
    /// Writes a swipe that may mean `words`, likeliest first.
    private func swipe(_ words: String...) {
        handler.writeSwipedWords(words.map { RustEngineBridge.TouchReading(word: $0, probability: 0.2) })
    }

    /// One main-thread turn, as the host receives it on iOS 27.
    private func inOneTurn(_ writes: () -> Void) {
        proxy.mergesTurn = true
        writes()
        proxy.endTurn()
    }

    private func pickSwipeAlternative(_ pick: String) {
        handler.handle(AutocompleteSuggestion(text: pick, additionalInfo: [SwipeAlternatives.infoKey: pick]))
    }

    // MARK: - Taigi

    func testTaigiSwipe_composesTheWordAsItsLettersWould() {
        inOneTurn { swipe("tai", "tau") }
        XCTAssertEqual(handler.composingManager.rawInput, "tai")
        XCTAssertEqual(proxy.fullDocument, "tai")

        inOneTurn { swipe("gi") }
        XCTAssertEqual(handler.composingManager.rawInput, "taigi")
        tap(.character("2"))
        XCTAssertEqual(handler.composingManager.rawInput, "taigi2")
    }

    func testTaigiSwipe_followsShiftOnceAndCapsLock() {
        controller.state.keyboardContext.keyboardCase = .uppercased
        swipe("tai")
        XCTAssertEqual(handler.composingManager.rawInput, "Tai")
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .lowercased)

        controller.state.keyboardContext.keyboardCase = .capsLocked
        swipe("gi")
        XCTAssertEqual(handler.composingManager.rawInput, "TaiGI")
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .capsLocked)
    }

    /// The pick stays in the pre-edit: the next letter joins it, and nothing is written twice.
    func testTaigiSwipeAlternative_takesTheWordsPlaceInThePreedit() {
        controller.state.keyboardContext.keyboardCase = .uppercased
        inOneTurn { swipe("tai", "tau") }
        inOneTurn { pickSwipeAlternative("tau") }
        XCTAssertEqual(handler.composingManager.rawInput, "Tau")
        inOneTurn { tap(.character("h")) }
        XCTAssertEqual(handler.composingManager.rawInput, "Tauh")
        XCTAssertEqual(proxy.fullDocument, "Tauh")
    }

    func testTaigiSwipeAlternative_leavesTheLettersBeforeTheSwipe() {
        type("gi")
        inOneTurn { swipe("tai", "tau") }
        inOneTurn { pickSwipeAlternative("tau") }
        XCTAssertEqual(handler.composingManager.rawInput, "gitau")
        inOneTurn { pickSwipeAlternative("tai") }
        XCTAssertEqual(handler.composingManager.rawInput, "gitai", "the swiped word is offered in turn")
    }

    func testTaigiSwipe_backspaceTakesTheSwipedLettersBack() {
        type("gi")
        swipe("tai")
        tap(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "gi")
        tap(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "g")
    }

    // MARK: - English

    func testEnglishSwipe_isOneSpaceApartAndBackspaceTakesItBack() {
        for (before, after) in [("", "hello "), ("say", "say hello "), ("say ", "say hello "), ("(", "(hello ")] {
            startEnglish(with: before)
            swipe("hello", "hell")
            XCTAssertEqual(proxy.fullDocument, after)
            XCTAssertTrue(handler.englishAutoSpaceArmed)
            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, before)
        }
    }

    /// Han-Lo spacing decides the space between Hanji and a swiped word (D13), and a Backspace
    /// takes that space back with the word.
    func testEnglishSwipe_afterHanjiFollowsTheSpacingSetting() {
        startEnglish(with: "我")
        swipe("hello")
        XCTAssertEqual(proxy.fullDocument, "我hello ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "我")

        SharedSettings.shared.isAutoSpaceEnabled = true
        SharedSettings.shared.isHanLoAutoSpaceEnabled = true
        startEnglish(with: "我")
        swipe("hello")
        XCTAssertEqual(proxy.fullDocument, "我 hello ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "我")
    }

    func testEnglishSwipeAlternative_takesTheWordsPlace() {
        startEnglish(with: "say ")
        swipe("hello", "hell")
        pickSwipeAlternative("hell")
        XCTAssertEqual(proxy.fullDocument, "say hell ")
        tap(.character(","))
        XCTAssertEqual(proxy.fullDocument, "say hell, ")
    }

    /// A swipe that means no word writes nothing, and leaves what was there as it was.
    func testSwipe_noWord_writesNothing() {
        startEnglish(with: "say ")
        swipe()
        XCTAssertEqual(proxy.fullDocument, "say ")
    }

    // MARK: - Words taken back

    /// Who swipes again where Backspace took a word back did not mean that word.
    func testSwipesTakenBack_addUpUntilSomethingElseIsTyped() {
        startEnglish(with: "say ")
        swipe("hello")
        XCTAssertEqual(handler.takenBackSwipes, [])
        tap(.backspace)
        XCTAssertEqual(handler.takenBackSwipes, ["hello"])

        swipe("hells")
        tap(.backspace)
        XCTAssertEqual(handler.takenBackSwipes, ["hello", "hells"])

        tap(.character("h"))
        XCTAssertEqual(handler.takenBackSwipes, [])
        swipe("hello")
        tap(.backspace)
        XCTAssertEqual(handler.takenBackSwipes, ["hello"])
    }

    func testSwipesTakenBack_taigi() {
        type("gi")
        swipe("tai")
        tap(.backspace)
        XCTAssertEqual(handler.takenBackSwipes, ["tai"])
        tap(.backspace)
        XCTAssertEqual(handler.takenBackSwipes, [], "a second Backspace deletes a letter")
    }

    // MARK: - A second finger

    /// Opens a swipe from `h` whose word is `hello`. Returns how it was asked to end.
    private func openSwipe() -> () -> [Bool] {
        final class Ends {
            var writes: [Bool] = []
        }
        let ends = Ends()
        press(.character("h"))
        handler.beginSwipeTyping { [unowned self] writes in
            ends.writes.append(writes)
            handler.endSwipeTyping(.abandoned)
            if writes {
                swipe("hello")
            }
        }
        return { ends.writes }
    }

    func testAnotherKeyDuringASwipe_isTypedBehindTheWord() {
        startEnglish()
        let ends = openSwipe()
        press(.character("x"))
        XCTAssertEqual(ends(), [true])
        XCTAssertEqual(proxy.fullDocument, "hello ")
        lift(.character("h"))
        lift(.character("x"))
        XCTAssertEqual(proxy.fullDocument, "hello x")
    }

    func testBackspaceDuringASwipe_takesTheWordBackBeforeItIsWritten() {
        startEnglish(with: "say")
        let ends = openSwipe()
        press(.backspace)
        XCTAssertEqual(ends(), [false])
        lift(.backspace)
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "say")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "sa", "the next Backspace deletes as always")
    }

    /// KeyboardKit may report the start key only once the touch is a swipe: that ends no swipe.
    func testStartKeyReportedLate_isNoOtherFinger() {
        startEnglish()
        var ends: [Bool] = []
        handler.beginSwipeTyping { ends.append($0) }
        press(.character("h"))
        XCTAssertEqual(ends, [])
        press(.character("x"))
        XCTAssertEqual(ends, [true])
        handler.endSwipeTyping(.abandoned)
        lift(.character("h"))
        lift(.character("x"))
        XCTAssertEqual(proxy.fullDocument, "x")
    }

    /// The finger only brushed the next key: its own key is typed, once.
    func testBrushedKey_isTypedOnce() {
        startEnglish()
        press(.character("h"))
        handler.beginSwipeTyping { _ in }
        handler.endSwipeTyping(.tap(character: "h"))
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "h")
    }
}
