import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// What KeyboardKit shows over a key, its preview and its long-press callout, goes when the touch
/// on the key turns into a swipe.
@MainActor
final class ActionHandlerKeyCalloutTests: KeyGestureTestCase {
    func testKeyPreview_touchBecomesSwipe_goes() {
        let callouts = controller.state.calloutContext
        press(.character("h"))
        callouts.updateInputAction(.character("h"), in: GestureButtonGeometry())
        XCTAssertEqual(callouts.inputAction, .character("h"))

        handler.beginSwipeTyping { _ in }
        XCTAssertNil(callouts.inputAction)
        handler.endSwipeTyping(.abandoned)
    }

    func testLongPressCallout_touchBecomesSwipe_closesAndNoneOpens() {
        SharedSettings.shared.keyboardLayoutType = .qwerty
        let callouts = controller.state.calloutContext
        let params = KeyboardCalloutActions.BuilderParams(
            action: .character("a"),
            context: controller.state.keyboardContext,
        )
        press(.character("a"))
        callouts.updateSecondaryActions(
            TaigiCallouts.taigiCalloutActions(params),
            for: .character("a"),
            in: GestureButtonGeometry(),
        )
        XCTAssertFalse(callouts.secondaryActions.isEmpty)

        handler.beginSwipeTyping { _ in }
        XCTAssertTrue(callouts.secondaryActions.isEmpty)
        XCTAssertEqual(TaigiCallouts.taigiCalloutActions(params)?.isEmpty, true)
        handler.endSwipeTyping(.abandoned)
        XCTAssertEqual(TaigiCallouts.taigiCalloutActions(params)?.isEmpty, false)
    }
}
