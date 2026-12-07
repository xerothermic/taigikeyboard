@testable import TaigiKeyboard
import UIKit
import XCTest

/// Teardown must unparent KeyboardKit's hosting controller in `viewWillDisappear`
/// (`KeyboardViewController+Cleanup.swift`). Deallocation needs a real extension host
/// (simulator `heap` count), so only the detach is checked here.
final class KeyboardViewControllerTeardownTests: XCTestCase {
    func testKeyboardViewController_willDisappear_unparentsHostingControllerAndKeepsView() {
        let controller = KeyboardViewController()
        controller.loadViewIfNeeded()
        controller.viewWillAppear(false)
        XCTAssertEqual(controller.children.count, 1, "precondition: KeyboardKit installs one hosting controller by viewWillAppear")
        let hostingView = controller.children.first?.view

        controller.viewWillDisappear(false)

        XCTAssertTrue(controller.children.isEmpty, "hosting controller still parented after viewWillDisappear: \(controller.children)")
        XCTAssertTrue(
            hostingView?.superview === controller.view,
            "hosting view must stay in place so the dismissal still shows the keys",
        )
        XCTAssertEqual(hostingView?.isUserInteractionEnabled, false, "detached keys must not reach the torn-down ActionHandler")
    }

    /// iOS may re-show the same controller after cleanup (rotation on a foldable's inner
    /// screen); it must rebuild a real keyboard instead of KeyboardKit's empty view.
    func testKeyboardViewController_reshownAfterDisappear_rebuildsSession() {
        let controller = KeyboardViewController()
        controller.loadViewIfNeeded()
        controller.viewWillAppear(false)
        controller.viewWillDisappear(false)
        XCTAssertTrue(controller.isCleanedUp, "precondition: viewWillDisappear cleans up")
        XCTAssertNil(controller.actionHandler, "precondition: cleanup drops the ActionHandler")

        controller.viewWillAppear(false)

        XCTAssertFalse(controller.isCleanedUp, "re-shown controller must leave the cleaned-up state")
        XCTAssertNotNil(controller.actionHandler, "re-shown controller must rebuild its ActionHandler")
        XCTAssertEqual(controller.children.count, 1, "KeyboardKit must install a fresh hosting controller")
        XCTAssertEqual(controller.children.first?.view.isUserInteractionEnabled, true)
    }

    /// Some rotations on a foldable arrive without `viewWillTransition`; a layout pass at a new
    /// size must re-lay out the keyboard, and one at the same size must not (no layout loop).
    func testKeyboardViewController_sizeChangeWithoutTransition_relayoutsOnce() {
        let controller = KeyboardViewController()
        controller.loadViewIfNeeded()
        controller.viewWillAppear(false)
        controller.view.frame = CGRect(x: 0, y: 0, width: 655, height: 330)
        controller.relayoutKeyboardIfGeometryChanged()

        XCTAssertFalse(controller.relayoutKeyboardIfGeometryChanged(), "same geometry must not lay out again")
        XCTAssertEqual(controller.lastKeyboardGeometry?.size, CGSize(width: 655, height: 330))

        controller.view.frame = CGRect(x: 0, y: 0, width: 801, height: 294)

        XCTAssertTrue(controller.relayoutKeyboardIfGeometryChanged(), "new size must re-lay out the keyboard")
        XCTAssertEqual(controller.lastKeyboardGeometry?.size, CGSize(width: 801, height: 294))
    }
}
