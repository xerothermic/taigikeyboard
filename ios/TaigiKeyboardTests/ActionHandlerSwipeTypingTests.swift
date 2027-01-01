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

    /// Hanji first and no typed text in front of the candidates, until the test ends.
    private func listHanjiFirst() {
        let settings = SharedSettings.shared
        let isHanjiFirst = settings.storedIsHanjiFirst
        let candidateDisplayMode = settings.candidateDisplayMode
        let isLiteralRomanCandidateEnabled = settings.isLiteralRomanCandidateEnabled
        addTeardownBlock { @MainActor in
            settings.storedIsHanjiFirst = isHanjiFirst
            settings.candidateDisplayMode = candidateDisplayMode
            settings.isLiteralRomanCandidateEnabled = isLiteralRomanCandidateEnabled
        }
        settings.storedIsHanjiFirst = true
        settings.candidateDisplayMode = .sideBySide
        settings.isLiteralRomanCandidateEnabled = false
    }

    /// The Taigi candidate strip as it is now.
    private var strip: [AutocompleteSuggestion] {
        TaigiAutocompleteService.buildContinuousSuggestions(
            from: handler.composingManager.fetchContinuousCandidates(),
        )
    }

    /// The first cell of `word` in the strip.
    private func cell(_ word: String) throws -> AutocompleteSuggestion {
        try XCTUnwrap(strip.first { $0.additionalInfo["displayText"] == word }, "\(word) is not in the strip")
    }

    // MARK: - Taigi

    /// Each swiped word is a word of its own, and a tone typed behind it is its tone.
    func testTaigiSwipes_composeAWordEach() {
        inOneTurn { swipe("tai", "tau") }
        XCTAssertEqual(handler.composingManager.rawInput, "tai")
        XCTAssertEqual(proxy.fullDocument, "tai")

        inOneTurn { swipe("gi") }
        XCTAssertEqual(handler.composingManager.rawInput, "tai gi")
        XCTAssertEqual(proxy.fullDocument, "tai gi")
        tap(.character("2"))
        XCTAssertEqual(handler.composingManager.rawInput, "tai gi2")
    }

    func testTaigiSwipe_followsShiftOnceAndCapsLock() throws {
        listHanjiFirst()
        controller.state.keyboardContext.keyboardCase = .uppercased
        swipe("tai", "tau")
        XCTAssertEqual(handler.composingManager.rawInput, "Tai")
        XCTAssertEqual(try cell("兜").additionalInfo["pendingRaw"], "Tau", "so do the other readings")
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .lowercased)

        controller.state.keyboardContext.keyboardCase = .capsLocked
        swipe("gi")
        XCTAssertEqual(handler.composingManager.rawInput, "Tai GI")
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .capsLocked)
    }

    // INVARIANT_ALTERNATIVE_READINGS (behavioral-invariants.md §68)
    /// trace: 台 7602 and 大 8292 are the cheapest words of `tai` in `dictionary.bin`, 兜 8256 that of `tau`.
    func testTaigiSwipe_listsTheWordsOfWhatItMayMeanBesides() throws {
        listHanjiFirst()
        swipe("tai", "tau")
        XCTAssertEqual(strip.prefix(3).map { $0.additionalInfo["displayText"] }, ["台", "大", "兜"])
        XCTAssertEqual(strip.prefix(3).map { $0.additionalInfo["pendingRaw"] }, [nil, nil, "tau"])

        let wanted = try cell("兜")
        inOneTurn { handler.handle(wanted) }
        XCTAssertEqual(proxy.fullDocument, "兜")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// The other reading of the last word, behind the words before it: 我欲 of `gua beh` for `gua be`.
    func testTaigiSwipe_otherReadingsGoWithTheWordsInFront() throws {
        listHanjiFirst()
        swipe("gua")
        swipe("be", "beh")
        let wanted = try cell("我欲")
        XCTAssertEqual(wanted.additionalInfo["pendingRaw"], "gua beh")
        inOneTurn { handler.handle(wanted) }
        XCTAssertEqual(proxy.fullDocument, "我欲")
    }

    /// Once something else is typed the other readings are out of the strip, and a tap on a cell drawn
    /// before that writes nothing.
    func testTaigiSwipe_staleCellOfAnotherReading_writesNothing() throws {
        listHanjiFirst()
        swipe("tai", "tau")
        let stale = try cell("兜")
        inOneTurn { tap(.character("g")) }
        XCTAssertFalse(strip.isEmpty)
        XCTAssertTrue(strip.allSatisfy { $0.additionalInfo["pendingRaw"] == nil })
        inOneTurn { handler.handle(stale) }
        XCTAssertEqual(handler.composingManager.rawInput, "tai g")
        XCTAssertEqual(proxy.fullDocument, "tai g")
    }

    func testTaigiSwipe_backspaceTakesTheSwipedWordBack() {
        type("gi")
        swipe("tai")
        XCTAssertEqual(handler.composingManager.rawInput, "gi tai")
        tap(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "gi", "its space goes too")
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

    /// The swiped word is offered where the pick was, so a wrong tap can be taken back.
    func testEnglishSwipeAlternative_canBeTakenBack() {
        startEnglish(with: "say ")
        swipe("hello", "hell", "hills")
        pickSwipeAlternative("hell")
        XCTAssertEqual(handler.swipeAlternatives.current?.alternatives, ["hello", "hills"])
        pickSwipeAlternative("hello")
        XCTAssertEqual(proxy.fullDocument, "say hello ")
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
