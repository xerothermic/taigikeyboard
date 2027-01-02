@testable import TaigiKeyboard
import XCTest

/// Which letters are on which side of the gap, and on which side a finger is.
final class KeyboardHalvesTests: XCTestCase {
    private func letters(_ keys: [SwipePath.Key]) -> String {
        keys.map(\.letter).joined()
    }

    func testSplitKeyboard_hasTheLettersOfTheMiddleOnBothSides() throws {
        let halves = try XCTUnwrap(KeyboardHalves(of: DrawnSwipe.halves, bend: nil))
        XCTAssertEqual(letters(halves.left), "qwertasdfgzxcv")
        XCTAssertEqual(letters(halves.right), "yuiopghjklvbnm")
        XCTAssertTrue(halves.has("g", on: .left))
        XCTAssertTrue(halves.has("g", on: .right))
        XCTAssertFalse(halves.has("h", on: .left))
    }

    func testFinger_isOnTheHalfOfTheKeysItIsNearer() throws {
        let halves = try XCTUnwrap(KeyboardHalves(of: DrawnSwipe.halves, bend: nil))
        for key in halves.left {
            XCTAssertEqual(halves.half(at: CGPoint(x: key.frame.maxX - 1, y: key.frame.midY)), .left, key.letter)
        }
        for key in halves.right {
            XCTAssertEqual(halves.half(at: CGPoint(x: key.frame.minX + 1, y: key.frame.midY)), .right, key.letter)
        }
    }

    /// A finger that only leaves the keys of its half has not gone over to the other one.
    func testFinger_isAcrossOnceItIsWellIntoTheOtherHalf() throws {
        let halves = try XCTUnwrap(KeyboardHalves(of: DrawnSwipe.halves, bend: nil))
        // 13 keys wide, the gap of the top row in the middle of it.
        let middle = 6.5 * DrawnSwipe.keySize.width
        for (offset, isAcross) in [(-60.0, false), (15, false), (25, true), (150, true)] {
            XCTAssertEqual(halves.isAcross(CGPoint(x: middle + offset, y: 10), from: .left), isAcross, "\(offset)")
            XCTAssertEqual(halves.isAcross(CGPoint(x: middle - offset, y: 10), from: .right), isAcross, "\(-offset)")
        }
    }

    /// On bent rows the keys are where they are drawn, not where the straight keyboard has them.
    func testBentKeyboard_isHalvedWhereItsKeysAreDrawn() throws {
        let keys = DrawnSwipe.keys(["qwertyuiop"])
        let row = keys.enumerated().map { index, key in
            // The left half bends down to the left, the right one to the right, with a gap of four keys between them.
            BentKeys.Key(
                id: key.letter,
                center: CGPoint(x: key.frame.midX + (index < 5 ? 0 : 4 * key.frame.width), y: 200 - CGFloat(index)),
                size: key.frame.size,
                angle: 0,
                straight: key.frame,
                isLetter: true,
            )
        }
        let halves = try XCTUnwrap(KeyboardHalves(of: keys, bend: BentKeys(rows: [row])))
        XCTAssertEqual(letters(halves.left), "qwert")
        XCTAssertEqual(letters(halves.right), "yuiop")
        XCTAssertEqual(halves.half(at: CGPoint(x: keys[4].frame.maxX + 1.9 * DrawnSwipe.keySize.width, y: 200)), .left)
        XCTAssertEqual(halves.half(at: CGPoint(x: keys[4].frame.maxX + 2.1 * DrawnSwipe.keySize.width, y: 200)), .right)
    }

    func testKeyboardWithoutKeys_hasNoHalves() {
        XCTAssertNil(KeyboardHalves(of: [], bend: nil))
        XCTAssertNil(KeyboardHalves(of: [], missingLetters: DrawnSwipe.halves, bend: nil))
        XCTAssertNil(KeyboardHalves(of: Array(DrawnSwipe.qwerty.prefix(1)), bend: nil))
    }
}
