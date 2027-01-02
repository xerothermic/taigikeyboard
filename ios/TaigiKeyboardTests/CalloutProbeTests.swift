// TEMPORARY: what KeyboardKit does, in the messages of tests that fail. Goes with the next commit.

import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

@MainActor
final class ShiftProbeTests: KeyGestureTestCase {
    private func tapShift(after pause: Int) async throws -> String {
        let behavior = try XCTUnwrap(controller.services.keyboardBehavior as? StandardKeyboardBehavior)
        let threshold = behavior.doubleTapThreshold
        try await Task.sleep(for: .milliseconds(pause))
        controller.state.keyboardContext.keyboardCase = .lowercased
        let age = Date().timeIntervalSince(behavior.lastShiftCheck)
        tap(.shift(.lowercased))
        return "age \(age) threshold \(threshold) -> \(controller.state.keyboardContext.keyboardCase)"
    }

    func testProbe_shiftAtOnce() async throws {
        try await XCTFail("PROBE at once: \(tapShift(after: 0))")
    }

    func testProbe_shiftLater() async throws {
        try await XCTFail("PROBE later: \(tapShift(after: 700))")
    }

    func testProbe_ticks() {
        var notes: [String] = []
        for isOn in [false, true] {
            let controller = KeyboardInputViewController()
            let spy = FeedbackSpy()
            controller.services.feedbackService = spy
            controller.state.feedbackContext.settings.isHapticFeedbackEnabled = isOn
            controller.state.calloutContext.selectionFeedbackHandler()
            notes.append("haptics \(isOn): \(spy.events)")
            var count = 0
            controller.state.calloutContext.selectionFeedbackHandler = { count += 1 }
            controller.services.feedbackService = FeedbackSpy()
            controller.state.calloutContext.selectionFeedbackHandler()
            notes.append("mine kept after a new feedback service: \(count == 1)")
            controller.services.actionHandler = StandardKeyboardActionHandler(controller: controller)
            controller.state.calloutContext.selectionFeedbackHandler()
            notes.append("after a new action handler: \(count == 2)")
        }
        XCTFail("PROBE ticks: \(notes)")
    }
}

@MainActor
final class CalloutProbeTests: KeyboardOnScreenTestCase {
    func testProbe_longRow() throws {
        let callout = controller.state.calloutContext
        let actions = "123456789".map { KeyboardAction.character(String($0)) }
        var notes: [String] = []
        for x in [88, 200, 230, 330] as [CGFloat] {
            let before = try picture()
            let frame = CGRect(x: x, y: 100, width: 44, height: 54)
            callout.updateSecondaryActions(actions, for: .character("1"), in: GestureButtonGeometry(size: frame.size, frame: frame))
            fingers.wait(0.2)
            let changes = try XCTUnwrap(picture("probe-row-\(Int(x))").changes(since: before))
            notes.append("\(x) \(callout.secondaryActionsAlignment) rows \(callout.secondaryActionsRowItemCounts): \(changes.minX / 2)...\(changes.maxX / 2)")
            callout.resetSecondaryActions()
            fingers.wait(0.2)
        }
        let insets = KeyboardLayoutConfiguration.standard(for: controller.state.keyboardContext).buttonInsets
        XCTFail("PROBE rows: \(notes) insets \(insets) window \(window.bounds.width)")
    }
}
