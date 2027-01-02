import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// The space bar that brings the letters back turns the page on touch-down. KeyboardKit tells its keys
/// apart by their place in the row (`ForEach(Array(row.enumerated()), id: \.offset)` in 9.9, its last open-source
/// version; so does `ErgonomicPage`), and the finger stays with the key that is there now: its moves and its lift are
/// reported for that one. Its long press is not: `GestureButton.tryTriggerLongPressAfterDelay()` keeps the closure of
/// the key that went down.
@MainActor
final class KeyHeldBehindPageTurnTests: KeyGestureTestCase {
    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    override func tearDown() async throws {
        context.keyboardType = .alphabetic
        context.isSpacebarDragGestureActive = false
        try await super.tearDown()
    }

    private func touch(_ action: KeyboardAction, liftingFrom lifted: KeyboardAction? = nil) {
        handler.fingerWentDown()
        press(action)
        if case let .keyboardType(page) = action {
            context.keyboardType = page
        }
        time += 0.06
        handler.handle(.release, on: lifted ?? action)
        handler.handle(.end, on: lifted ?? action)
        handler.lastFingerLeft(isCancelled: false)
        time += 0.2
    }

    /// Holds `key` for a second and a half and moves on it; `next` is what has its place on the page of letters. `isLiftedOnIt`:
    /// KeyboardKit reports a release only of a finger that lifts on the key or close by.
    private func hold(
        _ key: KeyboardAction,
        overtakenBy next: KeyboardAction,
        isLiftedOnIt: Bool,
        meanwhile: () -> Void = {},
    ) {
        handler.fingerWentDown()
        press(key)
        let action = context.keyboardType == .alphabetic ? next : key
        time += 0.5
        handler.handle(.longPress, on: key)
        for move in 1 ... 10 {
            time += 0.1
            handler.handleDrag(on: action, from: .zero, to: CGPoint(x: -10 * move, y: 0))
        }
        meanwhile()
        if isLiftedOnIt {
            handler.handle(.release, on: action)
        }
        handler.handle(.end, on: action)
        handler.lastFingerLeft(isCancelled: false)
    }

    /// Left of the space bar TL and POJ have a comma on the page of letters (QWERTY, MOE 2), TPS has letters there, and
    /// the page of marks nothing.
    func testSpaceBarHeld_behindAMark_leavesNoBlankKeys() {
        for (next, isLiftedOnIt) in [(",", false), (",", true), ("ㆡ", false)] {
            context.keyboardType = .alphabetic
            context.isSpacebarDragGestureActive = false
            touch(.keyboardType(.numeric), liftingFrom: .keyboardType(.alphabetic))
            touch(.character("!"))
            let typed = proxy.fullDocument
            hold(.space, overtakenBy: .character(next), isLiftedOnIt: isLiftedOnIt)
            // KeyboardKit draws every key cap blank for as long.
            XCTAssertFalse(context.isSpacebarDragGestureActive, "the cursor drag is over (\(next))")
            let more = proxy.fullDocument.dropFirst(typed.count)
            XCTAssertFalse(more.contains(next), "typed after the mark: [\(more)]")
        }
    }

    func testSpaceBarHeld_behindAMark_withAnotherFingerTyping_leavesNoBlankKeys() {
        touch(.keyboardType(.numeric), liftingFrom: .keyboardType(.alphabetic))
        touch(.character("!"))
        hold(.space, overtakenBy: .character(","), isLiftedOnIt: false) {
            tap(.character("a"))
        }
        XCTAssertFalse(context.isSpacebarDragGestureActive)
    }

    /// The space bar that brought the letters back is held for the caret, and another finger picks an accent.
    func testAccentPicked_whileTheSpaceBarIsHeld_isTyped() throws {
        touch(.keyboardType(.numeric), liftingFrom: .keyboardType(.alphabetic))
        touch(.character("!"))
        handler.fingerWentDown()
        press(.space)
        time += 0.5
        handler.handle(.longPress, on: .space)
        XCTAssertTrue(context.isSpacebarDragGestureActive)
        press(.character("a"))
        longPress(.character("a"))
        let accent = try XCTUnwrap(controller.state.calloutContext.secondaryActions.first { $0 != .character("a") })
        lift(.character("a"), picking: accent)
        guard case let .character(picked) = accent else { return XCTFail("\(accent)") }
        XCTAssertEqual(proxy.fullDocument, "! " + picked)
    }

    /// The system takes the finger from that space bar. KeyboardKit has the key that is there now pressed still, and
    /// reports the next touch on it without a press.
    func testSpaceBarCancelled_behindAMark_leavesTheNextKeyItsOwn() {
        touch(.keyboardType(.numeric), liftingFrom: .keyboardType(.alphabetic))
        touch(.character("!"))
        handler.fingerWentDown()
        press(.space)
        time += 0.2
        handler.lastFingerLeft(isCancelled: true)
        time += 2
        handler.fingerWentDown()
        time += 0.06
        lift(.character("a"))
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(proxy.fullDocument, "! a")
    }

    /// The thumb with the mark lifts when the other one is on the space bar already, which then moves the caret.
    func testMarkThatLiftsBehindTheSpaceBar_leavesTheSpaceBarHeld() {
        touch(.keyboardType(.numeric), liftingFrom: .keyboardType(.alphabetic))
        handler.fingerWentDown()
        press(.character("!"))
        time += 0.05
        press(.space)
        time += 0.03
        lift(.character("d"))
        time += 0.47
        handler.handle(.longPress, on: .space)
        XCTAssertTrue(context.isSpacebarDragGestureActive)
        lift(.character(","))
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertFalse(context.isSpacebarDragGestureActive, "until it lifts")
        XCTAssertEqual(proxy.fullDocument, "! ")
    }
}
