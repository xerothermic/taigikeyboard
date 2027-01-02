import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// A finger that slides from Shift or a page key to another key, Shift held while another finger types, and the page that
/// the keyboard goes back to by itself, the way UIKit tells `TouchPresenceRecognizer` of the fingers and KeyboardKit the
/// action handler. Which of the two hears of a touch first is not documented, so everything is tried in both orders.
@MainActor
final class ActionHandlerKeySlideTests: KeyGestureTestCase {
    private final class Finger: UITouch {
        let start: CGPoint
        var point: CGPoint
        var currentPhase = UITouch.Phase.began

        init(at point: CGPoint) {
            start = point
            self.point = point
            super.init()
        }

        override var phase: UITouch.Phase {
            currentPhase
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private final class Touches: UIEvent {
        var fingers: Set<UITouch> = []

        override var allTouches: Set<UITouch>? {
            fingers
        }
    }

    private static let keySize = CGSize(width: 40, height: 50)

    /// Where the keys are drawn: a surface of its own, which no keyboard view writes to.
    private let surface = KeyTouchSurface()
    private let recognizer = TouchPresenceRecognizer(target: nil, action: nil)
    private let event = Touches()
    private var isRecognizerFirst = true

    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    override func setUp() async throws {
        try await super.setUp()
        recognizer.controller = controller
        recognizer.surface = surface
        surface.anchorView = controller.view
    }

    override func tearDown() async throws {
        context.keyboardType = .alphabetic
        try await super.tearDown()
    }

    // MARK: - The keyboard

    /// The keys of the page that is open, row by row, each as large as the next one. A page key and its way back are in
    /// the same place, as in the layouts.
    private var rows: [[KeyboardAction]] {
        switch context.keyboardType {
        case .numeric: [
                "-/:'(".map { .character(String($0)) },
                [.keyboardType(.symbolic), .character("."), .character(","), .character("?"), .backspace],
                [.keyboardType(.alphabetic), .keyboardType(.emojis), .space, .primary(.return)],
            ]
        case .symbolic: [
                "[]{}#".map { .character(String($0)) },
                [.keyboardType(.numeric), .character("…"), .character("—"), .character("~"), .backspace],
                [.keyboardType(.alphabetic), .keyboardType(.emojis), .space, .primary(.return)],
            ]
        default: [
                "asdfg".map { .character(String($0)) },
                [.shift(context.keyboardCase), .character("z"), .character("x"), .character("c"), .backspace],
                [.keyboardType(.numeric), .keyboardType(.emojis), .space, .primary(.return)],
            ]
        }
    }

    /// The keys as they are after SwiftUI has drawn them again.
    private func draw() {
        surface.map.keys = rows.enumerated().flatMap { row, actions in
            actions.enumerated().map { column, action in
                let size = Self.keySize
                let origin = CGPoint(x: CGFloat(column) * size.width, y: CGFloat(row) * size.height)
                return KeyMap.Key(action: action, shape: KeyShape(CGRect(origin: origin, size: size)))
            }
        }
    }

    /// The key that is drawn at `point`, for which KeyboardKit has a finger that came down there.
    private func action(at point: CGPoint) -> KeyboardAction {
        surface.map.key(at: point)?.action ?? .none
    }

    private func place(of action: KeyboardAction) -> CGPoint {
        guard let key = surface.map.keys.first(where: { $0.action.pressedKey == action }) else {
            XCTFail("\(action) is not on the page")
            return .zero
        }
        return key.shape.center
    }

    // MARK: - Fingers

    private func report(_ recognizerHears: () -> Void, _ keyboardKitHears: () -> Void) {
        time += 0.02
        if isRecognizerFirst {
            recognizerHears()
            keyboardKitHears()
        } else {
            keyboardKitHears()
            recognizerHears()
        }
        draw()
    }

    private func down(_ action: KeyboardAction) -> Finger {
        down(at: place(of: action))
    }

    private func down(at point: CGPoint) -> Finger {
        let finger = Finger(at: point)
        event.fingers.insert(finger)
        report(
            { recognizer.touchesBegan([finger], with: event) },
            {
                let key = self.action(at: finger.start)
                press(key)
                // KeyboardKit has turned the page with that.
                if case let .keyboardType(page) = key {
                    context.keyboardType = page
                }
            },
        )
        return finger
    }

    private func move(_ finger: Finger, to point: CGPoint) {
        finger.point = point
        finger.currentPhase = .moved
        report(
            { recognizer.touchesMoved([finger], with: event) },
            { handler.handleDrag(on: action(at: finger.start), from: finger.start, to: point) },
        )
    }

    private func slide(_ finger: Finger, to action: KeyboardAction) {
        let end = place(of: action)
        let start = finger.point
        for step in 1 ... 4 {
            let share = CGFloat(step) / 4
            move(finger, to: CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share))
        }
    }

    private func up(_ finger: Finger) {
        finger.currentPhase = .ended
        report(
            { recognizer.touchesEnded([finger], with: event) },
            {
                let key = action(at: finger.start)
                // On the key or within one key size of it.
                if abs(finger.point.x - finger.start.x) < 1.5 * Self.keySize.width,
                   abs(finger.point.y - finger.start.y) < 1.5 * Self.keySize.height
                {
                    handler.handle(.release, on: key)
                }
                handler.handle(.end, on: key)
            },
        )
        event.fingers.remove(finger)
    }

    /// The system takes the touch away, and KeyboardKit hears nothing of it.
    private func cancel(_ finger: Finger) {
        finger.currentPhase = .cancelled
        recognizer.touchesCancelled([finger], with: event)
        event.fingers.remove(finger)
        draw()
    }

    private func touch(_ action: KeyboardAction) {
        up(down(action))
    }

    /// Runs `test` on an English document with nothing in it, on the letters in lower case.
    private func inBothOrders(_ test: (String) -> Void) {
        for isRecognizerFirst in [true, false] {
            self.isRecognizerFirst = isRecognizerFirst
            time += 10
            startEnglish()
            context.keyboardType = .alphabetic
            context.keyboardCase = .lowercased
            draw()
            test(isRecognizerFirst ? "recogniser first" : "KeyboardKit first")
        }
    }

    // MARK: - Two thumbs

    /// Two fast thumbs: the next letter is down before the space bar is let go. The marks are still drawn there then, and
    /// `,` stands where `x` will be.
    func testSpaceBehindAMark_nextLetterBeforeTheSpaceLifts_isTheLetter() {
        inBothOrders { order in
            let letter = place(of: .character("x"))
            touch(.keyboardType(.numeric))
            touch(.character("?"))
            let space = down(.space)
            let next = down(at: letter)
            up(space)
            up(next)
            XCTAssertEqual(proxy.fullDocument, "? x", order)
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
        }
    }

    /// The same at full speed: until the word is through there is always a finger on the keyboard.
    func testSpaceBehindAMark_wordOfOverlappingFingers_isLetters() {
        inBothOrders { order in
            let letters = ["x", "c", "z", "x"].map { place(of: .character($0)) }
            touch(.keyboardType(.numeric))
            touch(.character("?"))
            var last = down(.space)
            for letter in letters {
                let next = down(at: letter)
                up(last)
                last = next
            }
            up(last)
            XCTAssertEqual(proxy.fullDocument, "? xczx", order)
        }
    }

    /// `I'm` with the `m` down before the apostrophe is let go.
    func testApostrophe_nextLetterBeforeItLifts_isTheLetter() {
        inBothOrders { order in
            let letter = place(of: .character("x"))
            touch(.keyboardType(.numeric))
            let apostrophe = down(.character("'"))
            let next = down(at: letter)
            up(apostrophe)
            up(next)
            XCTAssertEqual(proxy.fullDocument, "'x", order)
        }
    }

    /// In Taigi only that of an English word does, and only if there are any: else it is a mark behind a Taigi word.
    func testApostrophe_bringsTheLettersInTaigi_insideAnEnglishWord() {
        let settings = SharedSettings.shared
        for (isEnglishInTaigi, letter, page) in [
            (true, "c", Keyboard.KeyboardType.alphabetic), (true, "g", .numeric), (false, "c", .numeric),
        ] {
            inBothOrders { order in
                settings.inputMode = .tl
                settings.isEnglishInTaigiEnabled = isEnglishInTaigi
                touch(.character(letter))
                touch(.keyboardType(.numeric))
                touch(.character("'"))
                XCTAssertEqual(context.keyboardType, page, "\(letter) \(isEnglishInTaigi) \(order)")
                XCTAssertEqual(handler.composingManager.isComposing, page == .alphabetic, "\(letter) \(order)")
                handler.composingManager.reset()
            }
        }
    }

    /// A thumb rests on its letter while the other one slides from `123` to a mark, and is the last to lift.
    func testSlideFromPageKey_letterHeldUntilAfterIt_typesNothingMore() {
        inBothOrders { order in
            let letter = down(.character("g"))
            let finger = down(.keyboardType(.numeric))
            XCTAssertEqual(proxy.fullDocument, "g", order)
            slide(finger, to: .character("?"))
            up(finger)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "g?", order)
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
        }
    }

    /// The other thumb taps `123` while the first one is still on Return.
    func testPageKeyTapped_whileReturnIsHeld_takesNothingFromReturn() {
        inBothOrders { order in
            touch(.character("g"))
            let enter = down(.primary(.return))
            touch(.keyboardType(.numeric))
            up(enter)
            XCTAssertEqual(proxy.fullDocument, "g\n", order)
            XCTAssertEqual(context.keyboardType, .numeric, order)
        }
    }

    /// A flick from Shift to `z`: the last move that is reported is still beside Shift, the lift is on `z`.
    func testSlideFromShift_flickedToTheNextKey_typesTheKeyItLiftsOn() {
        inBothOrders { order in
            let end = place(of: .character("z"))
            let finger = down(.shift(.lowercased))
            move(finger, to: CGPoint(x: end.x - 12, y: end.y))
            finger.point = end
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "Z", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    // MARK: - From Shift to a letter

    /// `z` is next to Shift, and KeyboardKit has the lift there for one on Shift. `g` is far off.
    func testSlideFromShift_typesACapitalAndGoesBack() {
        inBothOrders { order in
            for (letter, capital) in [("z", "Z"), ("g", "G")] {
                proxy.reset()
                let finger = down(.shift(.lowercased))
                XCTAssertEqual(context.keyboardCase, .uppercased, "\(order): the keys show what they type")
                slide(finger, to: .character(letter))
                XCTAssertEqual(proxy.fullDocument, "", order)
                up(finger)
                XCTAssertEqual(proxy.fullDocument, capital, order)
                XCTAssertEqual(context.keyboardCase, .lowercased, order)
                touch(.character("a"))
                XCTAssertEqual(proxy.fullDocument, capital + "a", order)
            }
        }
    }

    /// A fast finger lifts on another key than the one it was last heard of on. KeyboardKit has both for near Shift.
    func testSlideFromShift_typesTheKeyItLiftsOn() {
        inBothOrders { order in
            let finger = down(.shift(.lowercased))
            slide(finger, to: .character("z"))
            finger.point = place(of: .character("a"))
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "A", order)
        }
    }

    func testSlideFromShift_inTaigi_goesIntoTheWord() {
        inBothOrders { order in
            SharedSettings.shared.inputMode = .tl
            handler.composingManager.bumpGeneration()
            let finger = down(.shift(.lowercased))
            slide(finger, to: .character("s"))
            up(finger)
            touch(.character("a"))
            XCTAssertEqual(handler.composingManager.rawInput, "Sa", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// It is then as if Shift had been tapped.
    func testSlideFromShift_liftedOnNoKeyThatTypes_leavesShiftOn() {
        inBothOrders { order in
            for action in [KeyboardAction.shift(.lowercased), .backspace, .primary(.return), .keyboardType(.numeric)] {
                proxy.reset()
                proxy.insertText("x")
                context.keyboardCase = .lowercased
                let finger = down(.shift(.lowercased))
                slide(finger, to: .character("z"))
                slide(finger, to: action)
                up(finger)
                XCTAssertEqual(proxy.fullDocument, "x", "\(order) \(action)")
                XCTAssertNotEqual(context.keyboardCase, .lowercased, "\(order) \(action)")
                XCTAssertEqual(context.keyboardType, .alphabetic, "\(order) \(action)")
            }
        }
    }

    // MARK: - From a page key

    func testSlideFromPageKey_typesTheMarkAndGoesBack() {
        inBothOrders { order in
            for (key, mark) in [("?", "?"), ("(", "(")] {
                proxy.reset()
                let finger = down(.keyboardType(.numeric))
                XCTAssertEqual(context.keyboardType, .numeric, order)
                slide(finger, to: .character(key))
                up(finger)
                XCTAssertEqual(proxy.fullDocument, mark, order)
                XCTAssertEqual(context.keyboardType, .alphabetic, order)
                touch(.character("a"))
                XCTAssertEqual(proxy.fullDocument, mark + "a", order)
            }
        }
    }

    /// The page it goes back to is the one it came from, whichever page key it is.
    func testSlideFromPageKey_goesBackToThePageItCameFrom() {
        inBothOrders { order in
            context.keyboardType = .numeric
            draw()
            var finger = down(.keyboardType(.symbolic))
            XCTAssertEqual(context.keyboardType, .symbolic, order)
            slide(finger, to: .character("#"))
            up(finger)
            XCTAssertEqual(context.keyboardType, .numeric, order)

            finger = down(.keyboardType(.alphabetic))
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
            slide(finger, to: .character("g"))
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "#g", order)
            XCTAssertEqual(context.keyboardType, .numeric, order)
        }
    }

    func testSlideFromPageKey_liftedOnNoKeyThatTypes_leavesThePageOpen() {
        inBothOrders { order in
            for action in [KeyboardAction.keyboardType(.alphabetic), .keyboardType(.emojis), .backspace] {
                proxy.reset()
                proxy.insertText("x")
                context.keyboardType = .alphabetic
                draw()
                let finger = down(.keyboardType(.numeric))
                slide(finger, to: .character("?"))
                slide(finger, to: action)
                up(finger)
                XCTAssertEqual(context.keyboardType, .numeric, "\(order) \(action)")
                XCTAssertEqual(proxy.fullDocument, "x", "\(order) \(action)")
            }
        }
    }

    // MARK: - A space behind a mark

    func testSpaceBehindAMark_bringsTheLetters() {
        for mode in InputMode.allCases {
            inBothOrders { order in
                SharedSettings.shared.inputMode = mode
                touch(.keyboardType(.numeric))
                touch(.character("-"))
                XCTAssertEqual(context.keyboardType, .numeric, "\(mode) \(order)")
                touch(.space)
                XCTAssertEqual(context.keyboardType, .alphabetic, "\(mode) \(order)")
            }
        }
    }

    /// Return stands where it did, and is pressed while the space bar is still held.
    func testSpaceBehindAMark_returnBeforeItLifts_comesAfterTheSpace() {
        inBothOrders { order in
            touch(.keyboardType(.numeric))
            touch(.character("."))
            let space = down(.space)
            let enter = down(.primary(.return))
            up(space)
            up(enter)
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
            XCTAssertEqual(proxy.fullDocument, ". \n", order)
        }
    }

    /// The marks are there for as long as their key is held.
    func testSpaceBehindAMark_withThePageKeyHeld_bringsTheLettersAfterIt() {
        inBothOrders { order in
            let finger = down(.keyboardType(.numeric))
            touch(.character("."))
            touch(.space)
            touch(.character("?"))
            XCTAssertEqual(context.keyboardType, .numeric, order)
            up(finger)
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
            XCTAssertEqual(proxy.fullDocument, ". ?", order)
        }
    }

    /// The space bar types on its press then, and held on it moves the cursor as ever.
    func testSpaceBarMovesTheCursor_behindAMark_hasTypedASpace() {
        inBothOrders { order in
            touch(.keyboardType(.numeric))
            touch(.character("."))
            let space = down(.space)
            context.isSpacebarDragGestureActive = true
            up(space)
            context.isSpacebarDragGestureActive = false
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
            XCTAssertEqual(proxy.fullDocument, ". ", order)
        }
    }

    // MARK: - Shift held

    func testShiftHeld_everyLetterMeanwhileIsACapital() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            touch(.character("a"))
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
            time += 2
            touch(.character("s"))
            up(shift)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
            touch(.character("s"))
            XCTAssertEqual(proxy.fullDocument, "GASs", order)
        }
    }

    /// The last letter is still down when Shift lifts.
    func testShiftHeld_lastLetterLiftsLater_isACapitalToo() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            let letter = down(.character("a"))
            up(shift)
            XCTAssertEqual(proxy.fullDocument, "G", order)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "GA", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// `GA` with Shift held, then `s` and `d` before the finger on `a` lifts.
    func testShiftHeld_fastTyping_onlyLettersPressedMeanwhileAreCapitals() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            let first = down(.character("g"))
            let second = down(.character("a"))
            up(first)
            up(shift)
            let third = down(.character("s"))
            up(second)
            up(third)
            XCTAssertEqual(proxy.fullDocument, "GAs", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// Shift goes off though no letter spent it.
    func testShiftHeld_forAnythingTyped_goesOff() {
        inBothOrders { order in
            SharedSettings.shared.inputMode = .tl
            let shift = down(.shift(.lowercased))
            touch(.space)
            up(shift)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// A long press on the space bar moves the cursor and types nothing.
    func testShiftHeld_liftedWhileTheSpaceBarMovesTheCursor_goesOffAfterIt() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            let space = down(.space)
            context.isSpacebarDragGestureActive = true
            up(shift)
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
            up(space)
            context.isSpacebarDragGestureActive = false
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
            XCTAssertEqual(proxy.fullDocument, "G", order)
        }
    }

    /// A tap that runs into the next key: the letter is typed after Shift lifted, and spends it.
    func testShiftTapped_letterDownBeforeItLifts_isOneCapital() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            let letter = down(.character("g"))
            up(shift)
            XCTAssertEqual(proxy.fullDocument, "", order)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "G", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// The same to be rid of the capital that a sentence begins with.
    func testShiftTapped_onAnAutomaticCapital_letterDownBeforeItLifts_isASmallOne() {
        context.settings.isAutocapitalizationEnabled = true
        inBothOrders { order in
            context.keyboardCase = .uppercased
            draw()
            let shift = down(.shift(.lowercased))
            let letter = down(.character("g"))
            up(shift)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "g", order)
        }
    }

    func testShiftTappedTwice_locksTheCapitals() {
        inBothOrders { order in
            touch(.shift(.lowercased))
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
            touch(.shift(.lowercased))
            XCTAssertEqual(context.keyboardCase, .capsLocked, order)
        }
    }

    /// The letter that the finger slides to is one between two taps, as a tapped one is.
    func testShiftTapped_thenSlidFrom_thenTapped_locksNothing() {
        inBothOrders { order in
            touch(.shift(.lowercased))
            let finger = down(.shift(.lowercased))
            slide(finger, to: .character("z"))
            up(finger)
            touch(.shift(.lowercased))
            XCTAssertEqual(proxy.fullDocument, "Z", order)
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
        }
    }

    func testShiftHeld_fromCapsLock_goesOff() {
        inBothOrders { order in
            context.keyboardCase = .capsLocked
            draw()
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            touch(.character("a"))
            up(shift)
            XCTAssertEqual(proxy.fullDocument, "GA", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// Auto-capitalization sets the case after every letter, but not while a finger is on Shift.
    func testShiftHeld_withAutoCapitalization() {
        context.settings.isAutocapitalizationEnabled = true
        inBothOrders { order in
            proxy.insertText("x ")
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            touch(.character("a"))
            up(shift)
            XCTAssertEqual(proxy.fullDocument, "x GA", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)

            proxy.reset()
            proxy.insertText("x.")
            let again = down(.shift(.lowercased))
            touch(.space)
            up(again)
            XCTAssertEqual(context.keyboardCase, .uppercased, "\(order): a new sentence")
        }
    }

    /// A swipe is under way when Shift lifts, which had a letter to itself before.
    func testShiftHeld_liftedDuringASwipe_staysOnUntilItsWord() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            press(.character("a"))
            handler.beginSwipeTyping { _ in }
            up(shift)
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
            handler.endSwipeTyping(.abandoned)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
            handler.handle(.end, on: .character("a"))
        }
    }

    /// A swiped word is one that Shift was held for, as typed letters are.
    func testShiftHeld_forASwipedWord_goesOff() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            press(.character("w"))
            handler.beginSwipeTyping { _ in }
            handler.endSwipeTyping(.path(DrawnSwipe.path("world")))
            handler.handle(.end, on: .character("w"))
            XCTAssertEqual(proxy.fullDocument, "World ", order)
            XCTAssertEqual(context.keyboardCase, .uppercased, order)
            up(shift)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    // MARK: - Another finger

    func testSlide_anotherFingerGoesDown_typesTheSlidesKeyFirst() {
        inBothOrders { order in
            let finger = down(.shift(.lowercased))
            slide(finger, to: .character("g"))
            let other = down(.character("a"))
            XCTAssertEqual(proxy.fullDocument, "G", order)
            up(finger)
            up(other)
            XCTAssertEqual(proxy.fullDocument, "Ga", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// The page does not turn under a finger.
    func testSlideFromPageKey_anotherFingerOnTheOpenPage_typesWhatItCameDownOn() {
        inBothOrders { order in
            let finger = down(.keyboardType(.numeric))
            slide(finger, to: .character("?"))
            let other = down(.character("."))
            XCTAssertEqual(proxy.fullDocument, "?", order)
            up(finger)
            XCTAssertEqual(context.keyboardType, .numeric, order)
            up(other)
            XCTAssertEqual(proxy.fullDocument, "?.", order)
            XCTAssertEqual(context.keyboardType, .alphabetic, order)
        }
    }

    /// A letter held from before is typed when Shift goes down, in the case before it. Its finger may rest on.
    func testSlideFromShift_letterHeldFromBefore_isNoCapital() {
        inBothOrders { order in
            let letter = down(.character("a"))
            let finger = down(.shift(.lowercased))
            XCTAssertEqual(proxy.fullDocument, "a", order)
            slide(finger, to: .character("g"))
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "aG", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "aG", order)
        }
    }

    /// Like a letter under another finger: it is left out, and nothing is deleted.
    func testSlide_backspaceGoesDown_takesTheKeyBack() {
        inBothOrders { order in
            proxy.insertText("x")
            let finger = down(.shift(.lowercased))
            slide(finger, to: .character("g"))
            touch(.backspace)
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "x", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
            touch(.backspace)
            XCTAssertEqual(proxy.fullDocument, "", order)
        }
    }

    // MARK: - Touches that are no slide

    /// Control Center or an alert comes.
    func testSlide_cancelled_typesNothing() {
        inBothOrders { order in
            for action in [KeyboardAction.shift(.lowercased), .keyboardType(.numeric)] {
                let finger = down(action)
                slide(finger, to: .space)
                cancel(finger)
                XCTAssertEqual(proxy.fullDocument, "", "\(order) \(action)")
                XCTAssertEqual(context.keyboardCase, .lowercased, "\(order) \(action)")
            }
            XCTAssertEqual(context.keyboardType, .numeric, "\(order): as after a tap")
        }
    }

    /// The capital that Shift brought has been typed.
    func testShiftHeld_cancelled_goesOff() {
        inBothOrders { order in
            context.keyboardCase = .uppercased
            draw()
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            cancel(shift)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    /// The keyboard is put away with a finger on Shift, and may be shown again with the same context.
    func testShiftHeld_keyboardGoes_leavesNoCapitals() {
        draw()
        _ = down(.shift(.lowercased))
        XCTAssertEqual(context.keyboardCase, .uppercased)
        controller.viewWillDisappear(false)
        XCTAssertEqual(context.keyboardCase, .lowercased)
    }

    func testSlide_cancelledWhileAnotherFingerStays_typesNothing() {
        inBothOrders { order in
            let letter = down(.character("g"))
            let finger = down(.keyboardType(.numeric))
            slide(finger, to: .character("?"))
            cancel(finger)
            up(letter)
            XCTAssertEqual(proxy.fullDocument, "g", order)
        }
    }

    /// The recogniser has the finger on no key, as where the expanded candidates lie over them. KeyboardKit alone says
    /// which one it is on, and reports no lift far from that.
    func testFinger_thatIsNotFollowed_taps() {
        surface.isPanelOpen = true
        inBothOrders { order in
            var finger = down(.keyboardType(.numeric))
            slide(finger, to: .character("?"))
            up(finger)
            XCTAssertEqual(proxy.fullDocument, "", order)
            XCTAssertEqual(context.keyboardType, .numeric, order)

            touch(.keyboardType(.alphabetic))
            finger = down(.shift(.lowercased))
            slide(finger, to: .character("g"))
            up(finger)
            touch(.character("g"))
            touch(.character("g"))
            XCTAssertEqual(proxy.fullDocument, "Gg", order)

            cancel(down(.shift(.lowercased)))
            touch(.character("g"))
            XCTAssertEqual(proxy.fullDocument, "Ggg", order)
        }
    }

    /// The other way round: for KeyboardKit it is on no key, just beside one.
    func testFinger_besideAPageKey_leavesAHeldShiftAlone() {
        inBothOrders { order in
            let shift = down(.shift(.lowercased))
            touch(.character("g"))
            let other = Finger(at: CGPoint(x: -5, y: place(of: .keyboardType(.numeric)).y))
            event.fingers.insert(other)
            recognizer.touchesBegan([other], with: event)
            other.currentPhase = .ended
            recognizer.touchesEnded([other], with: event)
            event.fingers.remove(other)
            touch(.character("a"))
            up(shift)
            XCTAssertEqual(proxy.fullDocument, "GA", order)
            XCTAssertEqual(context.keyboardCase, .lowercased, order)
        }
    }

    // MARK: - What it looks and sounds like

    /// The key under the finger looks pressed. None does on the way, nor one that is not typed.
    func testSlide_showsTheKeyItWouldType() {
        inBothOrders { order in
            var shown: [KeyboardAction?] = []
            handler.showSlideTarget = { shown.append($0?.action) }
            let finger = down(.shift(.lowercased))
            XCTAssertEqual(shown, [], order)
            for action in [KeyboardAction.character("z"), .character("x"), .backspace, .space] {
                move(finger, to: place(of: action))
            }
            up(finger)
            XCTAssertEqual(shown, [.character("z"), .character("x"), nil, .space, nil], order)
        }
    }

    func testSlide_clicksWhenTheKeyIsTyped_asATapOnItDoes() {
        let settings = handler.feedbackContext.settings
        settings.isAudioFeedbackEnabled = true
        settings.isHapticFeedbackEnabled = true
        inBothOrders { order in
            feedback.events = []
            touch(.character("g"))
            let click = feedback.events
            XCTAssertFalse(click.isEmpty, order)

            let finger = down(.shift(.lowercased))
            feedback.events = []
            slide(finger, to: .character("g"))
            XCTAssertEqual(feedback.events, [], order)
            up(finger)
            XCTAssertEqual(feedback.events, click, order)
        }
    }
}
