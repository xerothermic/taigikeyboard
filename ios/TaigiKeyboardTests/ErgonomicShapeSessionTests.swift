@testable import TaigiKeyboard
import UIKit
import XCTest

/// Ergonomic layouts: where the keys are drawn on their way from one form to another.
@MainActor
final class ErgonomicShapeSessionTests: XCTestCase {
    private let smile = ErgonomicForm.at(.smile, side: .right, curvature: 1)
    private let fan = ErgonomicForm.at(.fanSplit, side: .right, curvature: 1)
    private var session: ErgonomicShapeSession!

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "nothing moves with Reduce Motion")
        session = ErgonomicShapeSession()
    }

    private func tracker(movedBy moves: CGFloat) -> ErgonomicShapeTracker {
        var tracker = ErgonomicShapeTracker(
            source: session.source, dStart: CGPoint(x: 120, y: 130), jStart: CGPoint(x: 280, y: 130), width: 400,
        )
        _ = tracker.move(d: CGPoint(x: 120, y: 130 + moves), j: CGPoint(x: 280, y: 130 + moves))
        return tracker
    }

    private func waitForArrival() {
        RunLoop.main.run(until: Date().addingTimeInterval(ErgonomicShapeSession.settlingTime + 0.1))
    }

    func testFirstForm_isThereAtOnce() {
        XCTAssertFalse(session.canTakeHold)
        session.settle(in: smile)
        XCTAssertEqual(session.drawing.form, smile)
        XCTAssertEqual(session.phase, .still)
        XCTAssertTrue(session.canTakeHold)
        XCTAssertEqual(session.source, smile.source)
    }

    /// The drawing starts out where the keys were and goes on its way once it is on screen.
    func testAnotherForm_theDrawingGoesThereFromTheOldOne() {
        session.settle(in: .straight)
        session.settle(in: smile)
        XCTAssertEqual(session.phase, .settling)
        XCTAssertEqual(session.drawing.form, .straight)
        session.drawing.settle()
        XCTAssertEqual(session.drawing.form, smile)
        XCTAssertEqual(session.phase, .settling)
        waitForArrival()
        XCTAssertEqual(session.phase, .still)
    }

    /// While the keys are still on their way.
    func testAnotherFormOnTheWay_theDrawingTurnsThere() {
        session.settle(in: .straight)
        session.settle(in: smile)
        session.drawing.settle()
        RunLoop.main.run(until: Date().addingTimeInterval(ErgonomicShapeSession.settlingTime / 2))
        session.settle(in: fan)
        XCTAssertEqual(session.drawing.form, fan)
        RunLoop.main.run(until: Date().addingTimeInterval(ErgonomicShapeSession.settlingTime * 0.7))
        XCTAssertEqual(session.phase, .settling, "the time counts from the last form")
        waitForArrival()
        XCTAssertEqual(session.phase, .still)
    }

    func testHeld_theKeysAreTheFingers() {
        session.settle(in: smile)
        let tracker = tracker(movedBy: -60)
        session.follow(tracker)
        XCTAssertEqual(session.phase, .held)
        XCTAssertEqual(session.drawing.form, .shaping(from: smile.source, tracker.preview))
        XCTAssertEqual(session.drawing.badge, tracker.badge)
        XCTAssertFalse(session.canTakeHold)

        session.settle(in: fan)
        XCTAssertEqual(session.phase, .held, "a change of the settings waits")
        XCTAssertEqual(session.drawing.form, .shaping(from: smile.source, tracker.preview))

        session.letGo(settlingIn: fan)
        XCTAssertEqual(session.drawing.form, fan)
        XCTAssertNil(session.drawing.badge)
        XCTAssertEqual(session.phase, .settling)
        session.settle(in: fan)
        XCTAssertEqual(session.phase, .settling, "the view has the same form then")
        waitForArrival()
        XCTAssertEqual(session.phase, .still)
    }

    /// A lift that changes nothing: the keys go back to where they were.
    func testLetGo_ofKeysThatNobodyHeld_doesNothing() {
        session.settle(in: smile)
        session.letGo(settlingIn: fan)
        XCTAssertEqual(session.drawing.form, smile)
        XCTAssertEqual(session.phase, .still)
    }

    func testPageWhoseKeysCannotBend_hasNoForm() {
        session.settle(in: smile)
        session.settle(in: nil)
        XCTAssertNil(session.drawing.form)
        XCTAssertFalse(session.canTakeHold)
        XCTAssertEqual(session.phase, .still)
        session.settle(in: fan)
        XCTAssertEqual(session.drawing.form, fan, "no keys were there to start from")
        XCTAssertEqual(session.phase, .still)
    }
}
