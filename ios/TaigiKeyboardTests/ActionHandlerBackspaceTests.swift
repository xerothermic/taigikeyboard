import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// The Backspace key through KeyboardKit's gestures: it deletes on touch-down and on repeats, never
/// on the lift. Which repeat takes a character, a word or nothing is in `BackspaceHoldTests`.
@MainActor
final class ActionHandlerBackspaceTests: KeyGestureTestCase {
    private func holdBackspace(for duration: TimeInterval) {
        let start = time
        press(.backspace)
        hold(.backspace, since: start, until: start + duration)
        lift(.backspace)
    }

    // MARK: - Tap

    func testBackspaceTap_deletesOnceOnTouchDown() {
        startEnglish(with: "abc")
        press(.backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
    }

    func testBackspaceTap_inAComposition_deletesOneOfItsCharacters() {
        type("gua")
        press(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "gu")
        lift(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "gu")
    }

    func testBackspaceTap_quickTaps_deleteOnceEach() {
        startEnglish(with: "abcd")
        press(.backspace)
        lift(.backspace)
        for _ in 0 ..< 2 {
            press(.backspace)
            handler.handle(.doubleTap, on: .backspace)
            lift(.backspace)
        }
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    /// A finger that slides off the key ends with `.end` alone.
    func testBackspaceTap_liftedFarAway_hasDeletedOnce() {
        startEnglish(with: "abc")
        press(.backspace)
        handler.handle(.end, on: .backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
    }

    /// A page turned under the finger can put Backspace where it lifts.
    func testBackspaceTap_liftWithoutTouchDown_deletesNothing() {
        startEnglish(with: "abc")
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "abc")
    }

    func testBackspaceTap_takesOneUserPerceivedCharacter() {
        for character in ["a", "á", "o\u{0358}", "a\u{030D}", "臺", "𪜶", "ㆷ\u{0307}", "👍🏽", "👨‍👩‍👧", "🇹🇼", "7️⃣"] {
            for mode in [InputMode.english, .tl] {
                startEnglish(with: "x" + character)
                SharedSettings.shared.inputMode = mode
                tap(.backspace)
                XCTAssertEqual(proxy.fullDocument, "x", "\(character) in \(mode)")
            }
        }
    }

    /// The GoodTaigi grid and the emoji page have touches of their own.
    func testBackspaceCalledDirectly_deletesOnceEach() {
        startEnglish(with: "abcd")
        handler.handle(.backspace)
        XCTAssertEqual(proxy.fullDocument, "abc")
        handler.handle(.backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
        controller.emojiKeyboardShouldDeleteBackward()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    // MARK: - Feedback

    // INVARIANT_KEYPRESS_FEEDBACK_APP_TOGGLE_GATE (docs/architecture/behavioral-invariants.md §36)
    func testBackspaceFeedback_comesWithTheTouchDownBehindItsSettings() throws {
        let sound = try "audio \(XCTUnwrap(handler.audioFeedback(for: .press, on: .backspace)))"
        let haptic = try "haptic \(XCTUnwrap(handler.hapticFeedback(for: .press, on: .backspace)))"
        let settings = handler.feedbackContext.settings
        for (isSoundOn, isHapticOn, expected) in [
            (true, true, [sound, haptic]), (true, false, [sound]), (false, true, [haptic]), (false, false, []),
        ] {
            settings.isAudioFeedbackEnabled = isSoundOn
            settings.isHapticFeedbackEnabled = isHapticOn
            startEnglish(with: "abc")
            feedback.events = []
            press(.backspace)
            XCTAssertEqual(Set(feedback.events), Set(expected), "sound \(isSoundOn), haptic \(isHapticOn)")
            XCTAssertEqual(feedback.events.count, expected.count)
            lift(.backspace)
            XCTAssertEqual(feedback.events.count, expected.count, "the lift is silent")
        }
    }

    /// Each repeat that deletes clicks; the key is silent once the field is empty.
    func testBackspaceFeedback_repeatsClickWhileThereIsTextToDelete() {
        handler.feedbackContext.settings.isAudioFeedbackEnabled = true
        startEnglish(with: "abc")
        holdBackspace(for: 1.45)
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertEqual(feedback.events.count, 3)
    }

    // MARK: - Hold

    func testBackspaceHold_deletesCharactersThenWords() {
        let text = "one two three four five six"
        startEnglish(with: text)
        holdBackspace(for: 1.05)
        XCTAssertEqual(proxy.fullDocument, String(text.dropLast(7)), "on touch-down and on six repeats")

        startEnglish(with: text + String(repeating: "x", count: 16))
        holdBackspace(for: 2.35)
        XCTAssertEqual(proxy.fullDocument, "one two three four ", "16 characters in 2 s, then two words")
    }

    func testBackspaceHold_inIdleTaigi_deletesWordsToo() {
        proxy.insertText("我欲去臺灣" + String(repeating: "啊", count: 16))
        holdBackspace(for: 2.15)
        XCTAssertEqual(proxy.fullDocument, "我欲去")
    }

    /// The host still has the text as the first word found it when the second one goes.
    func testBackspaceHold_lateHost_countsWordsOnTheTextLeft() {
        startEnglish(with: "aa bbbbbb c" + String(repeating: "x", count: 16))
        let start = time
        press(.backspace)
        hold(.backspace, since: start, until: start + 1.95)
        XCTAssertEqual(proxy.fullDocument, "aa bbbbbb c")
        proxy.lateContextBeforeInput = "aa bbbbbb c"
        hold(.backspace, since: start, until: start + 2.35)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "aa ")
    }

    /// The composition goes character by character, and the text before it stays through the pause
    /// that follows: whoever holds the key to clear a syllable lifts in it.
    func testBackspaceHold_composition_doesNotRunOnIntoTheDocument() {
        proxy.insertText("臺灣")
        type("lang")
        holdBackspace(for: 1.45)
        XCTAssertFalse(handler.composingManager.isComposing)
        XCTAssertEqual(proxy.fullDocument, "臺灣", "emptied after 0.7 s, held for 0.7 s more")
    }

    func testBackspaceHold_keptDownThroughThePause_goesOnInTheDocument() {
        proxy.insertText("臺灣人")
        type("lang")
        holdBackspace(for: 1.65)
        XCTAssertEqual(proxy.fullDocument, "臺", "characters again, one on each of two repeats")
    }

    /// The one letter of a composition goes on touch-down; the same pause follows.
    func testBackspaceHold_compositionEmptiedOnTouchDown_leavesTheDocumentAlone() {
        proxy.insertText("臺灣")
        type("g")
        holdBackspace(for: 0.75)
        XCTAssertEqual(proxy.fullDocument, "臺灣")
    }

    func testBackspaceHold_longComposition_neverLosesAWholeWordAtOnce() {
        type(String(repeating: "a", count: 40))
        holdBackspace(for: 3.05)
        XCTAssertEqual(handler.composingManager.rawInput.count, 40 - 1 - 26)
    }

    /// What another thumb types while Backspace is still down stays.
    func testBackspaceHold_anotherKeyGoingDown_endsIt() {
        startEnglish(with: "hello")
        let start = time
        press(.backspace)
        hold(.backspace, since: start, until: start + 0.55)
        XCTAssertEqual(proxy.fullDocument, "hel")
        tap(.character("p"))
        hold(.backspace, since: start, until: start + 3)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "help")
    }

    func testBackspaceHold_repeatAfterTheLift_deletesNothing() {
        startEnglish(with: "hello")
        holdBackspace(for: 0.55)
        handler.handle(.repeatPress, on: .backspace)
        XCTAssertEqual(proxy.fullDocument, "hel")
    }

    /// The touch goes with the keyboard, and KeyboardKit does not report it: the key repeats on.
    func testBackspaceHold_keyboardGone_deletesNothing() {
        startEnglish(with: "hello world")
        press(.backspace)
        controller.viewWillDisappear(false)
        hold(.backspace, since: time, until: time + 3)
        XCTAssertEqual(proxy.fullDocument, "hello worl")
    }

    /// Control Center or an alert takes the finger away, or a panel the key from under it. KeyboardKit reports
    /// neither and repeats on, also while the next finger is somewhere else.
    func testBackspaceHold_fingerGoneWithoutALift_deletesNothingMore() {
        for isCancelled in [true, false] {
            startEnglish(with: "one two three four five six")
            let start = time
            press(.backspace)
            hold(.backspace, since: start, until: start + 2.15)
            let text = proxy.fullDocument
            XCTAssertLessThan(text.count, 27 - 10, "it was deleting words")
            handler.lastFingerLeft(isCancelled: isCancelled)
            feedback.events = []
            hold(.backspace, since: start, until: start + 2.35)
            handler.fingerWentDown()
            hold(.backspace, since: start, until: start + 6)
            XCTAssertEqual(proxy.fullDocument, text)
            XCTAssertEqual(feedback.events, [])
        }
    }

    /// KeyboardKit has the key pressed still after a cancelled touch, so the next one comes without its
    /// touch-down. It deletes all the same, and the one after it is as always.
    func testBackspaceTap_afterACancelledTouch_deletesOnce() {
        for pause in [0.1, 1] {
            startEnglish(with: "abcdef")
            press(.backspace)
            handler.lastFingerLeft(isCancelled: true)
            XCTAssertEqual(proxy.fullDocument, "abcde")

            time += pause
            handler.fingerWentDown()
            drag(.backspace, left: 0)
            handler.lastFingerLeft(isCancelled: false)
            lift(.backspace)
            XCTAssertEqual(proxy.fullDocument, "abcd", "\(pause)")

            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, "abc", "\(pause)")
        }
    }

    /// Should KeyboardKit report a cancelled touch as a lift after all, it is that touch's own.
    func testBackspaceTap_cancelReportedAsALift_deletesOnce() {
        startEnglish(with: "abcd")
        press(.backspace)
        handler.lastFingerLeft(isCancelled: true)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "abc")

        time += 1
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
    }

    /// KeyboardKit may report the lift just after the finger left, with the next one down already.
    func testBackspaceTap_liftReportedBehindTheFinger_deletesOnce() {
        startEnglish(with: "abc")
        press(.backspace)
        handler.lastFingerLeft(isCancelled: false)
        time += 0.1
        handler.fingerWentDown()
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "ab")
    }

    /// The English strip follows the text once the key is let go, or its touch is cancelled.
    func testBackspaceHold_lift_refreshesTheEnglishStrip() {
        let ends: [() -> Void] = [{ self.lift(.backspace) }, { self.handler.lastFingerLeft(isCancelled: true) }]
        for end in ends {
            startEnglish(with: "hello there")
            press(.backspace)
            hold(.backspace, since: time, until: time + 0.95)
            controller.autocompleteRequests = []
            end()
            XCTAssertEqual(controller.autocompleteRequests.count, 1)
        }
    }
}
