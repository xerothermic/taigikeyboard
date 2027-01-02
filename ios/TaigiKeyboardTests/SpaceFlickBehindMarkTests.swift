import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// A flick on the space bar switches between English and Taigi and types nothing
/// (`INVARIANT_space_flick_mutual_exclusion`), also right behind a mark, where a space is typed on touch-down.
@MainActor
final class SpaceFlickBehindMarkTests: KeyGestureTestCase {
    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    override func tearDown() async throws {
        context.keyboardType = .alphabetic
        try await super.tearDown()
    }

    /// `say` and a comma typed on the page that `123` opens.
    private func typeAMark() {
        startEnglish(with: "say")
        context.keyboardType = .alphabetic
        handler.fingerWentDown()
        press(.keyboardType(.numeric))
        // KeyboardKit turns the page with that.
        context.keyboardType = .numeric
        handler.handle(.release, on: .keyboardType(.alphabetic))
        handler.handle(.end, on: .keyboardType(.alphabetic))
        handler.lastFingerLeft(isCancelled: false)
        handler.fingerWentDown()
        tap(.character(","))
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(proxy.fullDocument, "say,")
    }

    /// The order in which `SpaceFlickController` and KeyboardKit hear of the lift is not documented.
    func testSpaceFlick_behindAMark_typesNoSpace() {
        for isReleaseFirst in [true, false] {
            typeAMark()
            handler.fingerWentDown()
            press(.space)
            handler.beginSpaceFlick()
            if isReleaseFirst {
                handler.handle(.release, on: .space)
                handler.endSpaceFlick(isFlick: true)
            } else {
                handler.endSpaceFlick(isFlick: true)
                handler.handle(.release, on: .space)
            }
            handler.handle(.end, on: .space)
            handler.lastFingerLeft(isCancelled: false)
            XCTAssertEqual(proxy.fullDocument, "say,", "release first: \(isReleaseFirst)")
        }
    }

    /// Of a lift KeyboardKit reports the release and the end in one go (`GestureButton.tryHandleRelease` in 9.9), for the key
    /// that is there on the page of letters.
    func testSpaceFlick_behindAMark_whenKeyboardKitIsDoneFirst_typesNoSpace() {
        typeAMark()
        handler.fingerWentDown()
        press(.space)
        handler.beginSpaceFlick()
        lift(.character("."))
        handler.endSpaceFlick(isFlick: true)
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(proxy.fullDocument, "say,")
        typeOnNextTouch("s")
        XCTAssertEqual(proxy.fullDocument, "say,s", "the next key is its own")
    }

    private func typeOnNextTouch(_ letter: String) {
        handler.fingerWentDown()
        tap(.character(letter))
        handler.lastFingerLeft(isCancelled: false)
    }

    /// A tap that wandered is a space, and one only.
    func testSpaceBehindAMark_movedButNoFlick_typesOneSpace() {
        typeAMark()
        handler.fingerWentDown()
        press(.space)
        handler.beginSpaceFlick()
        handler.handle(.release, on: .space)
        handler.endSpaceFlick(isFlick: false)
        handler.handle(.end, on: .space)
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(proxy.fullDocument, "say, ")
    }
}
