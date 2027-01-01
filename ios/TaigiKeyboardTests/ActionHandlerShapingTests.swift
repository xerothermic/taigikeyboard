import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts: the keys in D's and J's places, which shape the keyboard when they are held together and are
/// letters like any other when they are not.
@MainActor
final class ActionHandlerShapingTests: KeyGestureTestCase {
    private let d = KeyboardAction.character("d")
    private let j = KeyboardAction.character("j")
    private let k = KeyboardAction.character("k")

    override func setUp() async throws {
        try await super.setUp()
        startEnglish()
        handler.shapingPair.keys = [d, j]
    }

    // MARK: - Typed one after the other

    func testPair_rolledOver_isTypedInTouchDownOrder() {
        for (first, second) in [(d, j), (j, d)] {
            for lifts in [[first, second], [second, first]] {
                startEnglish()
                press(first)
                press(second)
                lifts.forEach(lift)
                XCTAssertEqual(proxy.fullDocument, first == d ? "dj" : "jd", "lifted \(lifts)")
            }
        }
    }

    func testPair_oneOfItWithAnotherKey_isTypedAtOnce() {
        press(d)
        press(k)
        XCTAssertEqual(proxy.fullDocument, "d")
        lift(k)
        lift(d)
        XCTAssertEqual(proxy.fullDocument, "dk")
    }

    func testPair_thenAThirdKey_allAreTypedInTouchDownOrder() {
        press(d)
        press(j)
        press(k)
        XCTAssertEqual(proxy.fullDocument, "dj")
        [k, j, d].forEach(lift)
        XCTAssertEqual(proxy.fullDocument, "djk")
    }

    func testPair_thenShift_isTypedBeforeTheCaseChanges() {
        press(d)
        press(j)
        press(.shift(.lowercased))
        XCTAssertEqual(proxy.fullDocument, "dj")
    }

    /// The second key is not in the text yet, so Backspace leaves it out.
    func testPair_thenBackspace_keepsTheFirstKey() {
        press(d)
        press(j)
        press(.backspace)
        XCTAssertEqual(proxy.fullDocument, "d")
        [.backspace, j, d].forEach(lift)
        XCTAssertEqual(proxy.fullDocument, "d")
    }

    func testPair_secondFingerSwipes_firstKeyIsTypedBeforeTheWord() {
        press(d)
        press(j)
        handler.beginSwipeTyping { _ in }
        XCTAssertEqual(proxy.fullDocument, "d")
        handler.endSwipeTyping(.abandoned)
        [d, j].forEach(lift)
        XCTAssertEqual(proxy.fullDocument, "d")
    }

    /// KeyboardKit ends a touch that was lifted far from its key without a release.
    func testPair_secondFingerSlidesAway_onlyTheFirstKeyIsTyped() {
        press(d)
        press(j)
        handler.handle(.end, on: j)
        XCTAssertEqual(proxy.fullDocument, "d")
        XCTAssertFalse(handler.isShapingPairHeld)
        lift(d)
        XCTAssertEqual(proxy.fullDocument, "d")
    }

    func testPair_takenAwayByTheSystem_onlyTheFirstKeyIsTyped() {
        press(d)
        press(j)
        handler.lastFingerLeft(isCancelled: true)
        XCTAssertEqual(proxy.fullDocument, "d")
        XCTAssertFalse(handler.isShapingPairHeld)
    }

    /// A page with no key in one of the places has none to hold.
    func testPair_ofOneKey_shapesNothing() {
        handler.shapingPair.keys = [d]
        press(d)
        press(j)
        XCTAssertEqual(proxy.fullDocument, "d")
        XCTAssertFalse(handler.isShapingPairHeld)
    }

    // MARK: - Held together

    func testPair_isHeldWhileBothAreDownAndNeitherIsTyped() {
        XCTAssertFalse(handler.isShapingPairHeld)
        press(d)
        XCTAssertFalse(handler.isShapingPairHeld)
        press(j)
        XCTAssertTrue(handler.isShapingPairHeld)
        XCTAssertEqual(proxy.fullDocument, "")
        lift(d)
        XCTAssertFalse(handler.isShapingPairHeld)
    }

    func testShaping_bothKeysTypeNothing() {
        for (first, second) in [(d, j), (j, d)] {
            startEnglish(with: "x")
            press(first)
            press(second)
            handler.beginShaping()
            time += 1
            [second, first].forEach(lift)
            XCTAssertEqual(proxy.fullDocument, "x")
        }
    }

    func testShaping_takenAwayByTheSystem_typesNothing() {
        press(d)
        press(j)
        handler.beginShaping()
        handler.lastFingerLeft(isCancelled: true)
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testShaping_theNextKeysTypeAgain() {
        press(d)
        press(j)
        handler.beginShaping()
        [d, j].forEach(lift)
        type("dj")
        XCTAssertEqual(proxy.fullDocument, "dj")
    }

    /// Both are held for longer than a callout takes to open.
    func testShaping_noCalloutOpens() {
        press(d)
        press(j)
        handler.beginShaping()
        XCTAssertEqual(Set(TaigiCallouts.typedHeldKeys), [d, j])
        [d, j].forEach(lift)
        XCTAssertTrue(TaigiCallouts.typedHeldKeys.isEmpty)
    }

    // MARK: - Keys drawn twice

    /// The fan draws `g`, `v` and the space bar for each hand.
    func testTwinKeys_eachTouchIsTyped() {
        let g = KeyboardAction.character("g")
        handler.hasTwinKeys = true
        press(g)
        press(g)
        lift(g)
        lift(g)
        XCTAssertEqual(proxy.fullDocument, "gg")
    }
}
