import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Two thumbs at once, through KeyboardKit's gestures: what the keys write comes in the order the
/// keys went down. The order rule alone, for every order of two and three fingers, is in
/// `HeldKeysTests`.
@MainActor
final class ActionHandlerHeldKeysTests: KeyGestureTestCase {
    /// A finger on a key that the text does not say: what it does when it goes down and when it lifts.
    private enum Event {
        case press(KeyboardAction)
        case lift(KeyboardAction)
    }

    private func run(_ events: [Event]) {
        for event in events {
            time += 0.02
            switch event {
            case let .press(action): press(action)
            case let .lift(action): lift(action)
            }
        }
    }

    /// Every order in which the keys of `text` can go down and lift, each once.
    private func overlaps(of text: String) -> [[Event]] {
        func interleavings(of touches: [[Event]]) -> [[Event]] {
            let open = touches.indices.filter { !touches[$0].isEmpty }
            guard !open.isEmpty else { return [[]] }
            return open.flatMap { index in
                var rest = touches
                let first = rest[index].removeFirst()
                return interleavings(of: rest).map { [first] + $0 }
            }
        }
        return interleavings(of: text.map { character in
            let action: KeyboardAction = character == " " ? .space : .character(String(character))
            return [.press(action), .lift(action)]
        })
    }

    /// The keys in the order `events` has them go down.
    private func pressedText(_ events: [Event]) -> String {
        events.map { event in
            switch event {
            case let .press(.character(character)): character
            case .press(.space): " "
            default: ""
            }
        }.joined()
    }

    // MARK: - Order

    func testHeldKeys_english_everyOverlapWritesInTouchDownOrder() {
        for events in overlaps(of: "ab") + overlaps(of: "ab ") {
            startEnglish(with: "x")
            run(events)
            XCTAssertEqual(proxy.fullDocument, "x" + pressedText(events))
        }
    }

    func testHeldKeys_taigi_everyOverlapComposesInTouchDownOrder() {
        for events in overlaps(of: "ai") + overlaps(of: "tai") {
            handler.composingManager.bumpGeneration()
            proxy.reset()
            run(events)
            XCTAssertEqual(handler.composingManager.rawInput, pressedText(events))
        }
    }

    /// The split keyboard shows `g`, `v` and the space bar in both halves, one for each thumb.
    func testHeldKeys_splitKeyboard_sameKeyInBothHalvesWritesEachTouchOnce() {
        let settings = SharedSettings.shared
        let isSplitKeyboardShown = settings.isSplitKeyboardShown
        settings.isSplitKeyboardShown = true
        defer { settings.isSplitKeyboardShown = isSplitKeyboardShown }
        for events in overlaps(of: "gg") + overlaps(of: "ggh") {
            startEnglish(with: "x")
            run(events)
            XCTAssertEqual(proxy.fullDocument, "x" + pressedText(events))

            SharedSettings.shared.inputMode = .tl
            handler.composingManager.bumpGeneration()
            proxy.reset()
            run(events)
            XCTAssertEqual(handler.composingManager.rawInput, pressedText(events))
        }

        // Both space bars around a letter, in an order that the keys' names alone cannot tell apart.
        startEnglish(with: "x")
        run([
            .press(.space), .press(.character("a")), .lift(.character("a")), .press(.space), .lift(.space),
            .lift(.space),
        ])
        XCTAssertEqual(proxy.fullDocument, "x a ")
    }

    /// The room between a short row and the edge of the keyboard (`LayoutConverter`).
    func testRoomBesideAShortRow_typesTheLetterNextToIt() {
        startEnglish()
        tap(.characterMargin("a"))
        tap(.characterMargin("l"))
        XCTAssertEqual(proxy.fullDocument, "al")
    }

    /// The letter is written when the other thumb goes down, not when its own lifts.
    func testHeldKeys_heldLetter_isWrittenOnTheSecondTouchDown() {
        startEnglish()
        press(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "")
        press(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    /// Auto-capitalization and Shift are the first key's, which was pressed while they held.
    func testHeldKeys_shiftedLetter_isTheFirstOne() {
        startEnglish()
        controller.state.keyboardContext.keyboardCase = .uppercased
        press(.character("a"))
        press(.character("b"))
        lift(.character("b"))
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument.lowercased(), "ab")
        XCTAssertEqual(proxy.fullDocument.first, "A")
    }

    func testHeldKeys_eachKeyClicksWhenItGoesDown() {
        handler.feedbackContext.settings.isAudioFeedbackEnabled = true
        startEnglish()
        press(.character("a"))
        XCTAssertEqual(feedback.events.count, 1)
        press(.character("b"))
        XCTAssertEqual(feedback.events.count, 2)
        lift(.character("b"))
        lift(.character("a"))
        XCTAssertEqual(feedback.events.count, 2)
    }

    // MARK: - Keys that type nothing

    /// Return, Shift and the page keys come after the letter another finger still holds.
    func testHeldKeys_otherKeyGoingDown_writesTheHeldLetterFirst() {
        for action in [KeyboardAction.primary(.return), .shift(.lowercased), .keyboardType(.numeric)] {
            startEnglish(with: "x")
            controller.state.keyboardContext.keyboardType = .alphabetic
            controller.state.keyboardContext.keyboardCase = .lowercased
            press(.character("a"))
            press(action)
            XCTAssertEqual(proxy.fullDocument, "xa", "\(action)")
            handler.handle(.end, on: action)
            lift(.character("a"))
            XCTAssertEqual(proxy.fullDocument, "xa", "\(action)")
        }
        controller.state.keyboardContext.keyboardType = .alphabetic
    }

    /// `o`, then `123` before it lifts: its lift comes for the number that took its place.
    func testHeldKeys_pageTurnedUnderAFinger_writesTheKeyThatWentDown() {
        startEnglish(with: "hell")
        let context = controller.state.keyboardContext
        context.keyboardType = .alphabetic
        defer { context.keyboardType = .alphabetic }
        press(.character("o"))
        press(.keyboardType(.numeric))
        context.keyboardType = .numeric
        lift(.keyboardType(.alphabetic))
        lift(.character("9"))
        XCTAssertEqual(proxy.fullDocument, "hello")
        tap(.character("9"))
        XCTAssertEqual(proxy.fullDocument, "hello9")
    }

    /// `-` stays down while the page is turned twice: on the page it went down on it is known again.
    func testHeldKeys_pageTurnedAndTurnedBack_writesTheKeyOnce() {
        startEnglish()
        let context = controller.state.keyboardContext
        context.keyboardType = .numeric
        defer { context.keyboardType = .alphabetic }
        press(.character("-"))
        press(.keyboardType(.alphabetic))
        context.keyboardType = .alphabetic
        press(.character("o"))
        lift(.keyboardType(.numeric))
        press(.keyboardType(.numeric))
        context.keyboardType = .numeric
        lift(.character("9"))
        lift(.character("-"))
        lift(.keyboardType(.alphabetic))
        XCTAssertEqual(proxy.fullDocument, "-o")
    }

    /// The rows of two pages do not match. With the TPS layout Return lies where `ㄙ` was, and `，` where the
    /// Backspace of the symbols was.
    func testHeldKeys_pageTurnedUnderAFinger_otherKindOfKeyInItsPlaceDoesNothing() {
        startEnglish(with: "x")
        let context = controller.state.keyboardContext
        context.keyboardType = .alphabetic
        defer { context.keyboardType = .alphabetic }
        press(.character("ㄙ"))
        press(.keyboardType(.numeric))
        context.keyboardType = .numeric
        lift(.keyboardType(.alphabetic))
        lift(.primary(.return))
        XCTAssertEqual(proxy.fullDocument, "xㄙ")

        press(.backspace)
        press(.keyboardType(.alphabetic))
        context.keyboardType = .alphabetic
        lift(.keyboardType(.numeric))
        lift(.character("，"))
        XCTAssertEqual(proxy.fullDocument, "x")
    }

    /// English is left with `w` held: `?` lies there on the Taigi letters.
    func testHeldKeys_modeSwitchedUnderAFinger_typesTheKeyThatWentDown() {
        SharedSettings.shared.keyboardLayoutType = .phahTaigi
        startEnglish()
        press(.character("w"))
        SharedSettings.shared.inputMode = .tl
        lift(.character("?"))
        XCTAssertEqual(handler.composingManager.rawInput, "w")
        tap(.character("a"))
        XCTAssertEqual(handler.composingManager.rawInput, "wa")
        XCTAssertEqual(proxy.fullDocument, "wa")
    }

    /// `,` is still held when 文/A turns it into `，`: its lift is no second mark.
    func testHeldKeys_widthTurnedUnderAFinger_writesTheMarkOnce() {
        let settings = SharedSettings.shared
        let isHanjiFirst = settings.storedIsHanjiFirst
        defer { settings.storedIsHanjiFirst = isHanjiFirst }
        settings.storedIsHanjiFirst = false
        XCTAssertFalse(settings.isFullWidthPunctuation)
        press(.character(","))
        tap(.custom(named: "translate"))
        XCTAssertTrue(settings.isFullWidthPunctuation)
        lift(.character("，"))
        XCTAssertEqual(proxy.fullDocument, ",")
        tap(.character("，"))
        XCTAssertEqual(proxy.fullDocument, ",，")
    }

    /// Backspace takes back the letter that is on its way, and nothing else.
    func testHeldKeys_backspaceGoingDown_takesTheHeldLetterBack() {
        for held in [KeyboardAction.character("a"), .space] {
            startEnglish(with: "xy")
            press(held)
            press(.backspace)
            XCTAssertEqual(proxy.fullDocument, "xy", "\(held)")
            lift(.backspace)
            lift(held)
            XCTAssertEqual(proxy.fullDocument, "xy", "\(held)")
            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, "x", "\(held)")
        }

        SharedSettings.shared.inputMode = .tl
        proxy.reset()
        type("ta")
        press(.character("i"))
        press(.backspace)
        lift(.character("i"))
        lift(.backspace)
        XCTAssertEqual(handler.composingManager.rawInput, "ta")
    }

    /// KeyboardKit sends a finger that slid far from its key an end without a release.
    func testHeldKeys_fingerLiftedFarFromItsKey_writesNothing() {
        startEnglish()
        press(.character("a"))
        handler.handle(.end, on: .character("a"))
        tap(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "b")
    }

    /// A key of the GoodTaigi grid, whose touches never come through KeyboardKit.
    func testHeldKeys_actionRunByCode_writesAtOnce() {
        startEnglish()
        handler.handle(.character("a"))
        handler.handle(.space)
        handler.handle(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "a b")
    }

    // MARK: - Touches the system cancels

    /// A swipe up from the space bar opens Control Center on an iPhone with a Home button. KeyboardKit does
    /// not report that the touch is gone and goes on repeating the key: its text does not turn up in front of
    /// what is typed afterwards.
    func testHeldKeys_cancelledTouch_isNotWrittenForALaterKey() {
        startEnglish(with: "hel")
        for cancelled in [KeyboardAction.space, .character("b")] {
            press(cancelled)
            hold(cancelled, since: time, until: time + 2)
            tap(.character("l"))
        }
        XCTAssertEqual(proxy.fullDocument, "helll")
    }

    /// The touch watcher tells of the cancelled touch: its key is not held any more, however soon another follows.
    func testHeldKeys_cancelledTouch_isOverAtOnce() {
        for cancelled in [KeyboardAction.space, .character("b")] {
            startEnglish(with: "hel")
            press(cancelled)
            handler.lastFingerLeft(isCancelled: true)
            time += 0.1
            tap(.character("l"))
            XCTAssertEqual(proxy.fullDocument, "hell", "\(cancelled)")
        }
    }

    /// KeyboardKit sends no touch-down for the next touch on a key whose last one the system cancelled, here
    /// one that was typed already when the finger beside it went down.
    func testHeldKeys_nextTouchOnACancelledKey_isWritten() {
        startEnglish()
        press(.character("a"))
        press(.character("b"))
        handler.lastFingerLeft(isCancelled: true)
        XCTAssertEqual(proxy.fullDocument, "a")

        handler.fingerWentDown()
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "aa")
    }

    /// Should KeyboardKit take the cancelled touches for lifts after all, they write nothing more.
    func testHeldKeys_cancelReportedAsALift_writesNothing() {
        startEnglish()
        press(.character("a"))
        press(.character("b"))
        handler.lastFingerLeft(isCancelled: true)
        lift(.character("a"))
        lift(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "a")

        time += 0.1
        tap(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "ab")

        press(.character("b"))
        handler.lastFingerLeft(isCancelled: true)
        time += 0.5
        handler.handle(.release, on: .space)
        XCTAssertEqual(proxy.fullDocument, "ab ", "a release without a touch, as a menu of KeyboardKit sends")
    }

    /// KeyboardKit may report a lift just after the finger left.
    func testHeldKeys_liftReportedBehindTheFinger_isWritten() {
        startEnglish()
        for character in ["a", "b"] {
            handler.fingerWentDown()
            press(.character(character))
            handler.lastFingerLeft(isCancelled: false)
            time += 0.1
            lift(.character(character))
        }
        XCTAssertEqual(proxy.fullDocument, "ab")
    }

    /// A panel that opens takes the key from under the finger, and with it the lift.
    func testHeldKeys_lostLift_isNotWrittenForALaterKey() {
        startEnglish()
        press(.character("a"))
        handler.lastFingerLeft(isCancelled: false)
        time += 0.5
        handler.fingerWentDown()
        tap(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "b")
    }

    /// The callout of a cancelled touch closes: the next lift, of whatever key, would pick from it. One that
    /// KeyboardKit opens for the finger that is gone types nothing either.
    func testHeldKeys_cancelledLongPress_leavesNoCallout() {
        startEnglish()
        let callouts = controller.state.calloutContext
        press(.character("-"))
        longPress(.character("-"))
        XCTAssertFalse(callouts.secondaryActions.isEmpty)
        handler.lastFingerLeft(isCancelled: true)
        XCTAssertEqual(callouts.secondaryActions, [])
    }

    /// The space bar's long press comes half a second after the touch-down, whatever became of the touch.
    func testHeldKeys_fingerGoneFromTheSpaceBar_movesNoCursor() {
        for isCancelled in [true, false] {
            startEnglish(with: "x")
            press(.space)
            handler.lastFingerLeft(isCancelled: isCancelled)
            time += 0.5
            feedback.events = []
            handler.handle(.longPress, on: .space)
            XCTAssertFalse(controller.state.keyboardContext.isSpacebarDragGestureActive)
            XCTAssertEqual(feedback.events, [])
        }
    }

    /// The long press says that the finger is there still.
    func testHeldKeys_longPressedKey_isWrittenBeforeALaterKey() {
        startEnglish()
        press(.character("b"))
        time += 0.5
        longPress(.character("b"))
        time += 0.5
        tap(.character("y"))
        XCTAssertEqual(proxy.fullDocument, "by")
        lift(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "by")
    }

    /// A finger that moves is there, however long it has been down.
    func testHeldKeys_fingerRestingOnAKey_isWrittenBeforeALaterKey() {
        for key in [KeyboardAction.character("a"), .characterMargin("a")] {
            startEnglish()
            press(key)
            hold(key, since: time, until: time + 2)
            drag(key, left: 1)
            tap(.character("y"))
            XCTAssertEqual(proxy.fullDocument, "ay", "\(key)")
            lift(key)
            XCTAssertEqual(proxy.fullDocument, "ay", "\(key)")
        }
    }

    // MARK: - Long press

    /// Half a second after `key` went down KeyboardKit opens its callout. A key without one leaves an open one be.
    private func longPress(_ key: KeyboardAction) {
        let params = KeyboardCalloutActions.BuilderParams(action: key, context: controller.state.keyboardContext)
        time += 0.5
        if let actions = TaigiCallouts.taigiCalloutActions(params) {
            let callout = controller.state.calloutContext
            callout.updateSecondaryActions(actions, for: key, in: GestureButtonGeometry())
        }
        handler.handle(.longPress, on: key)
    }

    /// The finger on `key` lifts while a callout is open, its own or another key's: KeyboardKit sends what is
    /// selected there in place of `key`, and closes it.
    private func lift(_ key: KeyboardAction, picking action: KeyboardAction) {
        let callout = controller.state.calloutContext
        XCTAssertTrue(callout.secondaryActions.contains(action), "\(callout.secondaryActions)")
        handler.handle(.release, on: action)
        callout.resetSecondaryActions()
        handler.handle(.end, on: key)
    }

    func testHeldKeys_openCallout_leavesItsKeyAlone() {
        startEnglish()
        press(.character("-"))
        longPress(.character("-"))
        press(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "", "what - types is not picked yet")
        press(.character("c"))
        XCTAssertEqual(proxy.fullDocument, "b")
        lift(.character("-"), picking: .character("–"))
        XCTAssertEqual(proxy.fullDocument, "b–")
        lift(.character("b"))
        lift(.character("c"))
        XCTAssertEqual(proxy.fullDocument, "b–c")
    }

    /// A letter has no callout in English: held for as long, it leaves the one that is open to its key.
    func testHeldKeys_longPressWithoutCallout_leavesTheOpenOneToItsKey() {
        startEnglish()
        press(.character("-"))
        longPress(.character("-"))
        press(.character("b"))
        longPress(.character("b"))
        press(.character("c"))
        XCTAssertEqual(proxy.fullDocument, "b")
        lift(.character("-"), picking: .character("–"))
        lift(.character("b"))
        lift(.character("c"))
        XCTAssertEqual(proxy.fullDocument, "b–c")
    }

    /// The first thumb still rests on the letter before when the callout opens, and lifts ahead of the second.
    func testHeldKeys_calloutPickedByAnotherFingersLift_writesEachKeyOnce() {
        startEnglish()
        press(.character("b"))
        press(.character("-"))
        longPress(.character("-"))
        lift(.character("b"), picking: .character("–"))
        XCTAssertEqual(proxy.fullDocument, "b–")
        lift(.character("-"))
        XCTAssertEqual(proxy.fullDocument, "b–", "its own finger lifts after the pick")
        tap(.character("-"))
        XCTAssertEqual(proxy.fullDocument, "b–-")
    }

    /// A key tapped while a callout is open does what it does, behind the pick its lift made.
    func testHeldKeys_keyTappedBesideAnOpenCallout_actsAfterThePick() {
        startEnglish()
        press(.character("-"))
        longPress(.character("-"))
        press(.character("c"))
        lift(.character("c"), picking: .character("–"))
        XCTAssertEqual(proxy.fullDocument, "–c")
        lift(.character("-"))
        XCTAssertEqual(proxy.fullDocument, "–c")

        startEnglish(with: "xy")
        press(.character("b"))
        press(.character("-"))
        longPress(.character("-"))
        press(.backspace)
        XCTAssertEqual(proxy.fullDocument, "xy", "it deletes b, which is written already")
        lift(.backspace, picking: .character("–"))
        press(.character("c"))
        handler.handle(.end, on: .character("c"))
        XCTAssertEqual(proxy.fullDocument, "xy–", "a finger that slides away from its key picks nothing")
        lift(.character("b"))
        lift(.character("-"))
        XCTAssertEqual(proxy.fullDocument, "xy–")
    }

    /// A thumb that rests on a key after it was typed opens no callout: its pick would be a second letter.
    func testHeldKeys_typedKey_opensNoCallout() {
        SharedSettings.shared.keyboardLayoutType = .qwerty
        let params = KeyboardCalloutActions.BuilderParams(
            action: .character("a"),
            context: controller.state.keyboardContext,
        )
        press(.character("a"))
        XCTAssertEqual(TaigiCallouts.taigiCalloutActions(params)?.isEmpty, false)
        press(.character("b"))
        XCTAssertEqual(TaigiCallouts.taigiCalloutActions(params)?.isEmpty, true)
        lift(.character("a"))
        XCTAssertEqual(TaigiCallouts.taigiCalloutActions(params)?.isEmpty, false)
    }

    /// A thumb rests on `o`, typed when `123` went down, and the page has put a symbol with a callout under it.
    func testHeldKeys_keyUnderATurnedPage_opensNoCallout() {
        startEnglish()
        let context = controller.state.keyboardContext
        context.keyboardType = .alphabetic
        defer { context.keyboardType = .alphabetic }
        press(.character("o"))
        tap(.keyboardType(.numeric))
        context.keyboardType = .numeric
        longPress(.character("#"))
        XCTAssertEqual(controller.state.calloutContext.secondaryActions, [])
        lift(.character("#"))
        XCTAssertEqual(proxy.fullDocument, "o")
        press(.character("#"))
        longPress(.character("#"))
        XCTAssertNotEqual(controller.state.calloutContext.secondaryActions, [])
    }

    // MARK: - Space bar

    /// A thumb that rests on the space bar after its space was written does not start to move the cursor.
    func testHeldKeys_typedSpace_ignoresItsLongPress() {
        startEnglish(with: "x")
        press(.space)
        press(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "x ")
        feedback.events = []
        handler.handle(.longPress, on: .space)
        XCTAssertFalse(controller.state.keyboardContext.isSpacebarDragGestureActive)
        XCTAssertEqual(feedback.events, [], "KeyboardKit would announce the cursor drag with a haptic")
        lift(.space)
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "x a")
    }

    func testHeldKeys_spaceBarMovingTheCursor_writesNoSpace() {
        startEnglish(with: "x")
        press(.space)
        controller.state.keyboardContext.isSpacebarDragGestureActive = true
        defer { controller.state.keyboardContext.isSpacebarDragGestureActive = false }
        press(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "x")
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "xa")

        handler.handle(.end, on: .space)
        controller.state.keyboardContext.isSpacebarDragGestureActive = false
        tap(.character("b"))
        XCTAssertEqual(proxy.fullDocument, "xab", "the finger on the space bar is gone")
    }

    /// A touch that may be a flick is held back; called off, it is a space again, once.
    func testHeldKeys_spaceBarFlick_writesNoSpaceUntilItIsNone() {
        startEnglish(with: "x")
        press(.space)
        handler.beginSpaceFlick()
        press(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "x")
        handler.endSpaceFlick(isFlick: false)
        lift(.character("a"))
        lift(.space)
        XCTAssertEqual(proxy.fullDocument, "xa ")

        press(.space)
        handler.beginSpaceFlick()
        handler.endSpaceFlick(isFlick: true)
        lift(.space)
        XCTAssertEqual(proxy.fullDocument, "xa ")
    }

    // MARK: - Swipe typing

    func testHeldKeys_swipe_startKeyIsNotWritten() {
        startEnglish()
        press(.character("h"))
        handler.beginSwipeTyping { _ in }
        press(.character("x"))
        XCTAssertEqual(proxy.fullDocument, "")
        lift(.character("x"))
        XCTAssertEqual(proxy.fullDocument, "x", "a second finger's letter is not the swipe's")
        handler.endSwipeTyping(.abandoned)
        time += 1
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "x")
    }

    /// A swipe is over with its finger, also one whose start key KeyboardKit never reported.
    func testHeldKeys_swipeOfAnUnreportedKey_leavesTheNextKeyAlone() {
        startEnglish()
        handler.beginSwipeTyping { _ in }
        handler.endSwipeTyping(.abandoned)
        tap(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    func testHeldKeys_swipeRightAfterATap_writesBothInOrder() {
        startEnglish()
        press(.character("I"))
        press(.character("h"))
        lift(.character("I"))
        handler.beginSwipeTyping { _ in }
        handler.endSwipeTyping(.abandoned)
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "hello", probability: 1)])
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument.lowercased(), "i hello ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument.lowercased(), "i")
    }
}
