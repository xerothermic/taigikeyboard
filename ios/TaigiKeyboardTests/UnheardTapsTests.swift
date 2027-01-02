import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Taps of which KeyboardKit reports nothing, or late: each key is typed once, in the order the fingers came down.
@MainActor
final class UnheardTapsTests: ReportedFingersTestCase {
    // MARK: - No press at all

    func testTapWithoutAPress_isTyped() {
        tap(.character("s"))
        tapUnheard(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "s", "KeyboardKit may still report it")
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "sa")
        waitOut(1)
        XCTAssertEqual(proxy.fullDocument, "sa", "once")
    }

    func testTapsWithoutAPress_goAheadOfTheNextKey() {
        tapUnheard(.character("a"))
        time += 0.01
        tapUnheard(.character("s"))
        time += 0.01
        let finger = down(.character("d"))
        press(.character("d"))
        XCTAssertEqual(proxy.fullDocument, "as")
        up(finger)
        lift(.character("d"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "asd")
    }

    /// Backspace takes back the letter the tap meant, not the one before it.
    func testTapWithoutAPress_thenBackspace_leavesWhatWasThere() {
        tap(.character("s"))
        tapUnheard(.character("a"))
        time += 0.01
        let finger = down(.backspace)
        press(.backspace)
        up(finger)
        lift(.backspace)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "s")
    }

    func testSpaceWithoutAPress_isTyped() {
        tap(.character("a"))
        tapUnheard(.space)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a ")
    }

    // MARK: - A late press

    func testLatePress_typesNothingMore() {
        tapUnheard(.character("a"))
        waitOut()
        press(.character("a"))
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "a")
        // The next tap on the key is another one.
        let finger = down(.character("a"))
        press(.character("a"))
        up(finger)
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "aa")
    }

    /// The press comes after the lift, and in time.
    /// The keyboard hangs between our timer and the press.
    func testPressLongBehindTheLift_typesNothingMore() {
        tapUnheard(.character("a"))
        waitOut()
        time += 0.6
        handler.fingerWentDown()
        press(.character("a"))
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    func testPressBehindTheLift_isTheTap() {
        tapUnheard(.character("a"))
        time += 0.02
        press(.character("a"))
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    /// All of it is there at once when the keyboard answers again.
    func testPressesBehindAllTheLifts_keepTheirOrder() {
        "asd".forEach { tapUnheard(.character(String($0))) }
        for letter in "asd" {
            press(.character(String(letter)))
            lift(.character(String(letter)))
        }
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "asd")
    }

    /// The keyboard hangs right behind the lift: the next finger comes ahead of our timer.
    func testTapWithoutAPress_thenAHang_isTyped() {
        tapUnheard(.character("a"))
        time += 0.4
        let finger = down(.character("s"))
        press(.character("s"))
        XCTAssertEqual(proxy.fullDocument, "a")
        up(finger)
        lift(.character("s"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "as")
    }

    /// Thumbs that overlap, and KeyboardKit has said nothing of the first one.
    func testFingerWithoutAPress_thatRestsWhileTheNextOneTaps_isAheadOfIt() {
        let first = down(.character("a"))
        time += 0.06
        let second = down(.character("s"))
        press(.character("s"))
        time += 0.02
        up(first)
        time += 0.03
        up(second)
        lift(.character("s"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "as")
    }

    /// Thumbs that overlap, and KeyboardKit says nothing of either. The second one lifts first, or a moment behind the
    /// first.
    func testFingersWithoutAPress_thatOverlap_keepTheirOrder() {
        for isFirstDown in [true, false] {
            startEnglish()
            let first = down(.character("a"))
            time += 0.06
            let second = down(.character("s"))
            time += 0.04
            up(second)
            time += 0.04
            if !isFirstDown {
                up(first)
            }
            time += 0.02
            handler.typeMissedTaps()
            XCTAssertEqual(proxy.fullDocument, "as", "\(isFirstDown)")
            if isFirstDown {
                up(first)
            }
            waitOut()
            press(.character("a"))
            lift(.character("a"))
            XCTAssertEqual(proxy.fullDocument, "as", "\(isFirstDown), once")
            time += 3
        }
    }

    func testTapWithoutAPress_thenASwipe_isTypedAndLeavesTheSwipe() {
        tapUnheard(.character("a"))
        time += 0.01
        let finger = down(.character("s"))
        time += 0.03
        var ends: [Bool] = []
        handler.beginSwipeTyping(with: ObjectIdentifier(finger)) { ends.append($0) }
        XCTAssertEqual(proxy.fullDocument, "a")
        waitOut(0.03)
        press(.character("s"))
        XCTAssertEqual(ends, [], "the late press is that of the swipe")
        time += 0.2
        up(finger)
        handler.endSwipeTyping(.abandoned)
        lift(.character("s"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    // MARK: - A press ahead of its touch

    func testPressesAheadOfTwoTouchesInOneEvent_areTyped_once() {
        press(.character("s"))
        press(.character("d"))
        let fingers = down([.character("s"), .character("d")].map { key in
            surface.map.keys.first { $0.action == key }!.shape.center
        })
        time += 0.06
        lift(.character("s"))
        up(fingers[0])
        time += 0.01
        lift(.character("d"))
        up(fingers[1])
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "sd")
    }

    /// What the press of a key does may take its time.
    func testPressLongAheadOfItsTouch_isTyped_once() {
        press(.character("a"))
        time += 0.08
        let finger = down(.character("a"))
        time += 0.06
        lift(.character("a"))
        up(finger)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    /// On the edge of two keys our map has the left one, and KeyboardKit the right one.
    func testFingerOnTheEdgeOfTwoKeys_typesTheOneKeyboardKitHas() {
        let edge = CGPoint(x: Self.keySize.width, y: Self.keySize.height / 2)
        XCTAssertEqual(surface.map.key(at: edge)?.action, .character("a"))
        for isPressFirst in [false, true] {
            time += 10
            startEnglish()
            if isPressFirst {
                press(.character("s"))
            }
            let finger = down(at: edge)
            if !isPressFirst {
                press(.character("s"))
            }
            time += 0.06
            up(finger)
            lift(.character("s"))
            waitOut()
            XCTAssertEqual(proxy.fullDocument, "s", "press first: \(isPressFirst)")
        }
    }

    // MARK: - No tap

    func testCancelledTouch_typesNothing() {
        up(down(.character("a")), isCancelled: true)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// KeyboardKit has the key of a touch that the system cancelled pressed still, and reports no press of the next touch on
    /// it, only the lift (`ActionHandler.isBackspaceTouchDownMissing`).
    func testTapOnAKeyThatACancelledTouchLeftPressed_isTyped_once() {
        for isLiftHeardFirst in [true, false] {
            time += 10
            startEnglish()
            let cancelled = down(.character("a"))
            press(.character("a"))
            time += 0.2
            up(cancelled, isCancelled: true)
            time += 2
            let finger = down(.character("a"))
            drag(.character("a"), left: 0)
            time += 0.06
            if isLiftHeardFirst {
                up(finger)
                lift(.character("a"))
            } else {
                lift(.character("a"))
                up(finger)
            }
            waitOut()
            XCTAssertEqual(proxy.fullDocument, "a", "our recogniser hears of the lift first: \(isLiftHeardFirst)")
        }
    }

    func testKeyboardThatGoes_typesNothingMore() throws {
        let handler = try XCTUnwrap(handler)
        tapUnheard(.character("a"))
        controller.viewWillDisappear(false)
        time += 0.06
        handler.typeMissedTaps()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// The letters are drawn under the emoji as well.
    func testTapOnAnEmoji_typesNoLetter() {
        context.keyboardType = .emojis
        tapUnheard(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testTapUnderAPanel_typesNoLetter() {
        surface.isPanelOpen = true
        tapUnheard(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// Above the keys, where the strip is, and nearer to them than `BentKeys.reach`.
    func testTapBesideTheKeys_typesNoLetter() {
        let finger = down(at: CGPoint(x: 20, y: -2))
        XCTAssertNotNil(surface.map.key(at: finger.point))
        up(finger)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSwipeWithoutAPress_typesNoLetter() {
        let finger = down(.character("a"))
        handler.beginSwipeTyping(with: ObjectIdentifier(finger)) { _ in }
        up(finger)
        handler.endSwipeTyping(.abandoned)
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// A second finger on a key that is held already.
    func testSecondFingerOnAKey_typesNothingByItself() {
        let finger = down(.character("a"))
        press(.character("a"))
        tapUnheard(.character("a"))
        waitOut()
        up(finger)
        lift(.character("a"))
        waitOut()
        XCTAssertEqual(proxy.fullDocument, "a")
    }

    // MARK: - At random

    /// Taps one after another, each reported by KeyboardKit in one of its ways. Whatever the way, the text is that of
    /// the keys.
    func testTapsReportedInAnyWay_areTypedOnceAndInOrder() {
        var generator = Seeded(state: 7)
        for round in 0 ..< 300 {
            time += 10
            startEnglish()
            var expected = ""
            for _ in 0 ..< 12 {
                let letter = Self.letters.randomElement(using: &generator)!
                let key = KeyboardAction.character(String(letter))
                expected.append(letter)
                let way = Int.random(in: 0 ..< 5, using: &generator)
                if way == 0 {
                    press(key)
                    time += 0.01
                }
                let finger = down(key)
                if way == 1 {
                    time += 0.03
                    press(key)
                }
                time += Double.random(in: 0.02 ... 0.1, using: &generator)
                up(finger)
                if way == 2 {
                    time += 0.03
                    press(key)
                }
                if way == 3 {
                    waitOut()
                    press(key)
                }
                if way != 4 {
                    lift(key)
                }
                time += Double.random(in: 0.01 ... 0.1, using: &generator)
                if Bool.random(using: &generator) {
                    handler.typeMissedTaps()
                }
            }
            waitOut()
            guard proxy.fullDocument == expected else {
                return XCTFail("round \(round): \(proxy.fullDocument) is not \(expected)")
            }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
