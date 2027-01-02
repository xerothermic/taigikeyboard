import CoreGraphics
import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import XCTest

/// A finger that slides over the cells of an open callout. KeyboardKit picks one for every move and then hands the move
/// on, which is done here in the same order.
@MainActor
final class ActionHandlerCalloutCellTests: KeyGestureTestCase {
    private static let accents = ["e", "é", "è", "ê", "ë", "ē", "ė", "ę"].map { KeyboardAction.character($0) }

    private var callout: KeyboardCalloutContext {
        controller.state.calloutContext
    }

    /// The finger that rests in the middle of `key`, 44 points wide with 3 on either side of its cap.
    private let start = CGPoint(x: 22, y: 27)

    private func open(_ key: KeyboardAction = .character("e"), at x: CGFloat = 88) {
        press(key)
        // A touch-down has feedback of its own.
        feedback.events = []
        time += 0.5
        let frame = CGRect(x: x, y: 54, width: 44, height: 54)
        callout.updateSecondaryActions(Self.accents, for: key, in: GestureButtonGeometry(size: frame.size, frame: frame))
        handler.handle(.longPress, on: key)
    }

    private func slide(_ key: KeyboardAction = .character("e"), by way: CGFloat, down: CGFloat = 0) {
        let point = CGPoint(x: start.x + way, y: start.y + down)
        callout.updateSecondaryActionsSelection(with: GestureButtonDragValue(startLocation: start, location: point))
        handler.handleDrag(on: key, from: start, to: point)
    }

    private var picked: String? {
        guard case let .character(character) = callout.selectedSecondaryAction else { return nil }
        return character
    }

    override func setUp() async throws {
        try await super.setUp()
        startEnglish()
    }

    func testSlide_picksTheCellAboveTheFinger() {
        open()
        XCTAssertEqual(callout.secondaryActionsAlignment, .leading)
        XCTAssertEqual(picked, "e")
        for (index, accent) in ["e", "é", "è", "ê", "ë", "ē", "ė", "ę", "ę", "ę"].enumerated() {
            slide(by: 38 * CGFloat(index))
            XCTAssertEqual(picked, accent, "cell \(index)")
        }
        for (index, accent) in ["e", "é", "è", "ê", "ë", "ē", "ė", "ę"].enumerated().reversed() {
            slide(by: 38 * CGFloat(index))
            XCTAssertEqual(picked, accent, "back at cell \(index)")
        }
        slide(by: -60)
        XCTAssertEqual(picked, "e", "the other way")
    }

    /// At the right of the screen the cells go to the left.
    func testSlide_toTheLeft_picksTheCellAboveTheFinger() {
        open(at: 360)
        XCTAssertEqual(callout.secondaryActionsAlignment, .trailing)
        XCTAssertEqual(picked, "e")
        for (index, accent) in ["e", "é", "è", "ê", "ë", "ē", "ė", "ę", "ę", "ę"].enumerated() {
            slide(by: -38 * CGFloat(index))
            XCTAssertEqual(picked, accent, "cell \(index)")
        }
        slide(by: -38 * 2)
        XCTAssertEqual(picked, "è")
        slide(by: 60)
        XCTAssertEqual(picked, "e", "the other way")
    }

    func testLift_writesThePickedCell() {
        open()
        slide(by: 38 * 5)
        lift(.character("e"), picking: .character("ē"))
        XCTAssertEqual(proxy.fullDocument, "ē")
    }

    /// KeyboardKit closes the callout of a finger that went down past its key.
    func testSlideDown_closesTheCallout() {
        open()
        slide(by: 38, down: 60)
        XCTAssertEqual(callout.secondaryActions, [])
        slide(by: 38 * 2, down: 60)
        XCTAssertEqual(callout.secondaryActions, [])
    }

    /// Another finger that moves on its own key picks nothing, though KeyboardKit takes it for the one of the callout.
    func testAnotherFinger_leavesThePick() {
        open()
        slide(by: 38 * 4)
        XCTAssertEqual(picked, "ë")
        for key in [KeyboardAction.character("h"), .backspace, .space] {
            slide(key, by: 3)
            XCTAssertEqual(picked, "ë", "\(key)")
            slide(key, by: 15)
            XCTAssertEqual(picked, "ë", "\(key)")
        }
        slide(by: 38 * 3)
        XCTAssertEqual(picked, "ê")
    }

    /// One tick when it opens and one for each cell that the finger comes to, however KeyboardKit counts.
    func testSlide_ticksForEachCell() {
        handler.feedbackContext.settings.isHapticFeedbackEnabled = true
        open()
        XCTAssertEqual(feedback.events.filter { $0 == "haptic selectionChanged" }.count, 1, "\(feedback.events)")
        feedback.events = []
        for way in stride(from: 2, through: 38 * 3, by: 4) {
            slide(by: CGFloat(way))
        }
        XCTAssertEqual(feedback.events, Array(repeating: "haptic selectionChanged", count: 3))
        XCTAssertEqual(picked, "ê")
    }

    func testSlide_withHapticsOff_ticksNot() {
        open()
        slide(by: 38 * 3)
        XCTAssertEqual(feedback.events, [])
    }
}
