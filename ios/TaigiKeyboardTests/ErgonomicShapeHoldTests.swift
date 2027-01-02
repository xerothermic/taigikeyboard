import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts: which two fingers have hold of the keys, from the touch to what is kept.
final class ErgonomicShapeHoldTests: XCTestCase {
    private typealias Hold = ErgonomicShapeHold<Int>

    private let width: CGFloat = 400
    private let d = CGPoint(x: 120, y: 130)
    private let j = CGPoint(x: 280, y: 130)
    private let straight = ErgonomicForm.straight.source

    /// D's finger is 1, J's is 2.
    private func resting(from source: ErgonomicShapeGesture.Source? = nil) -> Hold {
        var hold = Hold()
        _ = hold.cameDown(1, at: d)
        _ = hold.cameDown(2, at: j)
        if let source {
            hold.takeHold(from: source, width: width)
        }
        return hold
    }

    private func moved(_ point: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
        CGPoint(x: point.x + dx, y: point.y + dy)
    }

    // MARK: - Coming to rest

    func testRest_isTwoFingersAndNoMore() {
        var hold = Hold()
        XCTAssertFalse(hold.isResting)
        XCTAssertNil(hold.cameDown(1, at: d))
        XCTAssertFalse(hold.isResting)
        XCTAssertNil(hold.cameDown(2, at: j))
        XCTAssertTrue(hold.isResting)
        XCTAssertNil(hold.cameDown(3, at: CGPoint(x: 200, y: 200)))
        XCTAssertFalse(hold.isResting)
        XCTAssertNil(hold.left(3, isCancelled: false))
        XCTAssertFalse(hold.isResting, "two fingers that were three do not rest")
    }

    func testRest_endsWithAMoveAndWithALift() {
        var hold = resting()
        XCTAssertFalse(hold.moved(to: [1: moved(d, 6, -6)]).keys)
        XCTAssertTrue(hold.isResting, "a finger that trembles rests")
        _ = hold.moved(to: [1: moved(d, 0, -Hold.slop - 1)])
        XCTAssertFalse(hold.isResting)

        hold = resting()
        XCTAssertNil(hold.left(2, isCancelled: false))
        XCTAssertFalse(hold.isResting)
        hold.takeHold(from: straight, width: width)
        XCTAssertNil(hold.tracker, "nobody is there to take hold")
    }

    // MARK: - Held

    func testHold_startsWithTheKeysAsTheyAre() {
        for source in [straight, .shaped(curve: 0.5, fan: 0), .shaped(curve: 0.3, fan: 1), .arc(.left)] {
            let hold = resting(from: source)
            XCTAssertFalse(hold.isResting)
            XCTAssertEqual(hold.tracker?.source, source)
            XCTAssertEqual(hold.tracker?.preview, ErgonomicShapeGesture.start(source))
        }
    }

    /// The fingers begin where they are when they take hold, not where they came down.
    func testHold_aTrembleBeforeItMovesNothing() {
        var hold = resting()
        _ = hold.moved(to: [1: moved(d, 9, 0), 2: moved(j, -9, 0)])
        hold.takeHold(from: .shaped(curve: 0.5, fan: 0), width: width)
        XCTAssertEqual(hold.tracker?.dStart, moved(d, 9, 0))
        XCTAssertEqual(hold.tracker?.jStart, moved(j, -9, 0))
        let change = hold.moved(to: [1: moved(d, 9, 1)])
        XCTAssertFalse(change.keys)
    }

    func testHold_theLeftFingerIsDs() {
        var hold = Hold()
        _ = hold.cameDown(1, at: j)
        _ = hold.cameDown(2, at: d)
        hold.takeHold(from: straight, width: width)
        XCTAssertEqual(hold.tracker?.dStart, d)
        XCTAssertEqual(hold.tracker?.jStart, j)
    }

    func testHold_bothFingersUp_bowTheRows() {
        var hold = resting(from: straight)
        let change = hold.moved(to: [1: moved(d, 0, -80), 2: moved(j, 0, -80)])
        XCTAssertTrue(change.keys)
        XCTAssertTrue(change.outcome, "the smile instead of the straight rows")
        XCTAssertGreaterThan(hold.tracker?.preview.curve ?? 0, 0)
        XCTAssertNil(hold.left(1, isCancelled: false))
        guard case let .keeps(outcome) = hold.left(2, isCancelled: false) else { return XCTFail("nothing is kept") }
        XCTAssertEqual(outcome.choice, .smile)
        XCTAssertNotNil(outcome.curvature)
        XCTAssertNil(hold.tracker)
    }

    func testHold_fingersGoApart_fanTheRows() {
        var hold = resting(from: straight)
        _ = hold.moved(to: [1: moved(d, -110, 0), 2: moved(j, 110, 0)])
        XCTAssertNil(hold.left(2, isCancelled: false))
        XCTAssertEqual(hold.left(1, isCancelled: false), .keeps(ErgonomicShapeGesture.Outcome(choice: .fanSplit)))
    }

    /// The second finger never lifts at the same moment: by then the first one has let go of the keys.
    func testHold_firstLift_freezesTheKeys() {
        var hold = resting(from: straight)
        _ = hold.moved(to: [1: moved(d, 0, -80), 2: moved(j, 0, -80)])
        let held = hold.tracker?.preview
        XCTAssertNil(hold.left(2, isCancelled: false))
        XCTAssertFalse(hold.moved(to: [1: moved(d, 0, 60)]).keys)
        XCTAssertEqual(hold.tracker?.preview, held)
        guard case let .keeps(outcome) = hold.left(1, isCancelled: false) else { return XCTFail("nothing is kept") }
        XCTAssertEqual(outcome.choice, .smile)
    }

    func testHold_keysMovedAndBack_keepTheShape() {
        for (source, choice) in [
            (straight, ErgonomicShapeChoice.normal), (.shaped(curve: 0.5, fan: 0), .smile),
            (.shaped(curve: 0.5, fan: 1), .fanSplit),
        ] {
            var hold = resting(from: source)
            XCTAssertTrue(hold.moved(to: [1: moved(d, 0, -50), 2: moved(j, 0, -50)]).keys)
            XCTAssertTrue(hold.moved(to: [1: d, 2: j]).keys)
            XCTAssertNil(hold.left(1, isCancelled: false))
            guard case let .keeps(outcome) = hold.left(2, isCancelled: false) else { return XCTFail("nothing is kept") }
            XCTAssertEqual(outcome.choice, choice)
        }
    }

    /// The second finger has nothing to end: whoever types slowly lifts one finger soon and the other one whenever.
    func testHold_fingersThatMovedNoKeys_letGoWithTheFirstLift() {
        for source in [straight, .arc(.left), .arc(.right), .shaped(curve: 0.5, fan: 0), .shaped(curve: 0.5, fan: 1)] {
            for first in [1, 2] {
                var hold = resting(from: source)
                XCTAssertFalse(hold.moved(to: [1: moved(d, 3, -3)]).keys)
                XCTAssertEqual(hold.left(first, isCancelled: false), .untouched)
                XCTAssertNil(hold.tracker)
                XCTAssertFalse(hold.isResting)
                XCTAssertNil(hold.left(3 - first, isCancelled: false))
            }
        }
    }

    func testHold_fingersThatMovedNoKeys_takenAwayByTheSystem_areCancelled() {
        var hold = resting(from: straight)
        XCTAssertEqual(hold.left(1, isCancelled: true), .cancelled)
        XCTAssertNil(hold.left(2, isCancelled: true))
    }

    /// It types, and so do the two, whose keys are all where they were.
    func testHold_aThirdFingerBeforeAnyKeyMoved_endsIt() {
        var hold = resting(from: straight)
        XCTAssertEqual(hold.cameDown(3, at: CGPoint(x: 200, y: 200)), .untouched)
        XCTAssertNil(hold.tracker)
        XCTAssertFalse(hold.isResting)
        XCTAssertFalse(hold.moved(to: [1: moved(d, 0, -80), 2: moved(j, 0, -80)]).keys)
        for finger in 1 ... 3 {
            XCTAssertNil(hold.left(finger, isCancelled: false))
        }
    }

    func testHold_aThirdFingerOnMovedKeys_changesNothing() {
        var hold = resting(from: straight)
        XCTAssertTrue(hold.moved(to: [1: moved(d, 0, -60), 2: moved(j, 0, -60)]).keys)
        XCTAssertNil(hold.cameDown(3, at: CGPoint(x: 200, y: 200)))
        XCTAssertFalse(hold.isResting)
        XCTAssertFalse(hold.moved(to: [3: CGPoint(x: 200, y: 20)]).keys)
        XCTAssertTrue(hold.moved(to: [1: moved(d, 0, -80), 2: moved(j, 0, -80)]).keys)
        XCTAssertNil(hold.left(3, isCancelled: false))
        XCTAssertNotNil(hold.tracker)
    }

    func testHold_oneFingerTakenAwayByTheSystem_keepsNothing() {
        for cancelled in [1, 2] {
            var hold = resting(from: straight)
            _ = hold.moved(to: [1: moved(d, 0, -80), 2: moved(j, 0, -80)])
            XCTAssertNil(hold.left(1, isCancelled: cancelled == 1))
            XCTAssertEqual(hold.left(2, isCancelled: cancelled == 2), .cancelled)
        }
    }
}
