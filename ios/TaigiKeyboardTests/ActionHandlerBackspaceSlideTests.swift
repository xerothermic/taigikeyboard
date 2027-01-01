import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// A finger that slides left from the Backspace key, through KeyboardKit's gestures: it deletes by
/// words and brings them back. Which place on the way is which word is in `BackspaceSlideTests`.
@MainActor
final class ActionHandlerBackspaceSlideTests: KeyGestureTestCase {
    func testBackspaceSlide_takesWordsAndKeepsThemGoneOnTheLift() {
        startEnglish(with: "one two three four")
        press(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one two three fou")
        drag(.backspace, left: 20)
        XCTAssertEqual(proxy.fullDocument, "one two three fou")
        drag(.backspace, left: 40)
        XCTAssertEqual(proxy.fullDocument, "one two three ")
        drag(.backspace, left: 60)
        XCTAssertEqual(proxy.fullDocument, "one two ")
        // Too far from the key for a release.
        handler.handle(.end, on: .backspace)
        XCTAssertEqual(proxy.fullDocument, "one two ")
        drag(.backspace, left: 0)
        XCTAssertEqual(proxy.fullDocument, "one two ", "the finger is up")

        press(.backspace)
        drag(.backspace, left: 40)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one ")
    }

    func testBackspaceSlide_wayBack_bringsTheWordsBack() {
        startEnglish(with: "one two three")
        press(.backspace)
        drag(.backspace, left: 90)
        XCTAssertEqual(proxy.fullDocument, "")
        drag(.backspace, left: 30)
        XCTAssertEqual(proxy.fullDocument, "one two ")
        drag(.backspace, left: 2)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one two three")
    }

    func testBackspaceSlide_inIdleTaigi_takesWordsToo() {
        proxy.insertText("我欲去臺灣 tâi-oân")
        press(.backspace)
        drag(.backspace, left: 60)
        XCTAssertEqual(proxy.fullDocument, "我欲去")
        drag(.backspace, left: 0)
        XCTAssertEqual(proxy.fullDocument, "我欲去臺灣 tâi-oân")
        lift(.backspace)
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// A composition has no words to bring back, and the text before it is not the slide's.
    func testBackspaceSlide_onAComposition_isNone() {
        proxy.insertText("臺灣")
        type("lang")
        let start = time
        press(.backspace)
        drag(.backspace, left: 60)
        XCTAssertEqual(handler.composingManager.rawInput, "lan")
        hold(.backspace, since: start, until: start + 0.65)
        XCTAssertEqual(handler.composingManager.rawInput, "l", "the key is held as ever")
        lift(.backspace)

        handler.composingManager.bumpGeneration()
        proxy.reset()
        proxy.insertText("臺灣")
        type("l")
        press(.backspace)
        drag(.backspace, left: 60)
        XCTAssertEqual(proxy.fullDocument, "臺灣", "nor once the touch-down emptied the composition")
        lift(.backspace)
    }

    // MARK: - Slide or hold

    func testBackspaceSlide_heldStill_deletesNoMore() {
        startEnglish(with: "one two three")
        let start = time
        press(.backspace)
        drag(.backspace, left: 40)
        hold(.backspace, since: start, until: start + 3)
        XCTAssertEqual(proxy.fullDocument, "one two ")
        drag(.backspace, left: 0)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one two three")
    }

    func testBackspaceSlide_afterARepeat_isAHoldWhoseFingerMoved() {
        startEnglish(with: "one two three")
        let start = time
        press(.backspace)
        hold(.backspace, since: start, until: start + 0.55)
        drag(.backspace, left: 90)
        XCTAssertEqual(proxy.fullDocument, "one two thr")
        drag(.backspace, left: 0)
        XCTAssertEqual(proxy.fullDocument, "one two thr")
        lift(.backspace)
    }

    func testBackspaceSlide_mostlyUpwards_isNone() {
        startEnglish(with: "one two three")
        press(.backspace)
        drag(.backspace, left: 40, drift: -50)
        XCTAssertEqual(proxy.fullDocument, "one two thre")
        drag(.backspace, left: 60, drift: -50)
        XCTAssertEqual(proxy.fullDocument, "one ", "sideways after all")
        lift(.backspace)
    }

    func testBackspaceSlide_anotherKeyGoingDown_endsIt() {
        startEnglish(with: "one two three")
        press(.backspace)
        drag(.backspace, left: 40)
        tap(.character("x"))
        drag(.backspace, left: 90)
        drag(.backspace, left: 0)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one two x")
    }

    // MARK: - With what the touch-down takes back

    func testBackspaceSlide_afterASwipe_goesOnFromTheWordTakenBack() {
        startEnglish(with: "say ")
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "hello", probability: 1)])
        let swiped = proxy.fullDocument
        XCTAssertTrue(swiped.hasPrefix("say hello"))
        press(.backspace)
        XCTAssertEqual(proxy.fullDocument, "say ")
        drag(.backspace, left: 40)
        XCTAssertEqual(proxy.fullDocument, "")
        drag(.backspace, left: 0)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, swiped)
    }

    // MARK: - Feedback, case and strip

    func testBackspaceSlide_ticksOncePerWordBehindTheHapticSetting() {
        let settings = handler.feedbackContext.settings
        for (isHapticOn, expected) in [(true, 3), (false, 0)] {
            settings.isHapticFeedbackEnabled = isHapticOn
            settings.isAudioFeedbackEnabled = true
            startEnglish(with: "one two three")
            press(.backspace)
            feedback.events = []
            for travel in [20, 40, 45, 50, 60, 30] {
                drag(.backspace, left: CGFloat(travel))
            }
            XCTAssertEqual(
                feedback.events,
                Array(repeating: "haptic \(KeyboardHapticFeedback.selectionChanged)", count: expected),
                "haptics on: \(isHapticOn)",
            )
            lift(.backspace)
        }
    }

    func testBackspaceSlide_shiftFollowsTheTextLeft() {
        let context = controller.state.keyboardContext
        context.settings.isAutocapitalizationEnabled = true
        startEnglish(with: "One two")
        press(.backspace)
        drag(.backspace, left: 60)
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertEqual(context.keyboardCase, .uppercased)
        drag(.backspace, left: 30)
        XCTAssertEqual(proxy.fullDocument, "One ")
        XCTAssertEqual(context.keyboardCase, .lowercased)
        lift(.backspace)
    }

    /// Shift goes by the text the slide left, also while the host still reports the one before it.
    func testBackspaceSlide_lateHost_shiftFollowsTheTextLeft() {
        let context = controller.state.keyboardContext
        context.settings.isAutocapitalizationEnabled = true
        startEnglish(with: "One two")
        press(.backspace)
        proxy.lateContextBeforeInput = "One tw"
        drag(.backspace, left: 60)
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertEqual(context.keyboardCase, .uppercased)
        proxy.lateContextBeforeInput = ""
        drag(.backspace, left: 30)
        XCTAssertEqual(proxy.fullDocument, "One ")
        XCTAssertEqual(context.keyboardCase, .lowercased)
        proxy.lateContextBeforeInput = nil
        lift(.backspace)
    }

    func testBackspaceSlide_lift_refreshesTheEnglishStrip() {
        startEnglish(with: "hello there friend")
        press(.backspace)
        drag(.backspace, left: 40)
        controller.autocompleteRequests = []
        lift(.backspace)
        XCTAssertEqual(controller.autocompleteRequests.count, 1)
    }
}
