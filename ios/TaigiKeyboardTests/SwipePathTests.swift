import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins the path a swipe is read from (`SwipePath`): the key under the finger, a bounded number
/// of samples, and which key stands for a letter that is drawn twice.
final class SwipePathTests: XCTestCase {
    private static func key(_ letter: String, x: CGFloat, y: CGFloat = 0) -> SwipePath.Key {
        SwipePath.Key(letter: letter, frame: CGRect(x: x, y: y, width: 40, height: 50))
    }

    // MARK: - Key under the finger

    func testKeyAtPoint_anEdgeBelongsToTheKeyRightOfItOrBelow() {
        let path = SwipePath(keys: [Self.key("q", x: 0), Self.key("w", x: 40), Self.key("a", x: 0, y: 50)])

        XCTAssertEqual(path.key(at: CGPoint(x: 0, y: 0))?.letter, "q")
        XCTAssertEqual(path.key(at: CGPoint(x: 39.9, y: 49.9))?.letter, "q")
        XCTAssertEqual(path.key(at: CGPoint(x: 40, y: 10))?.letter, "w")
        XCTAssertEqual(path.key(at: CGPoint(x: 10, y: 50))?.letter, "a")
    }

    func testKeyAtPoint_offTheKeys_isNil() {
        // The split keyboard's gap lies between the two.
        let path = SwipePath(keys: [Self.key("t", x: 0), Self.key("y", x: 160)])

        XCTAssertNil(path.key(at: CGPoint(x: 100, y: 25)))
        XCTAssertNil(path.key(at: CGPoint(x: 200, y: 25)))
        XCTAssertNil(path.key(at: CGPoint(x: 20, y: -1)))
        XCTAssertNil(SwipePath(keys: []).key(at: CGPoint(x: 20, y: 25)))
    }

    // MARK: - Samples

    func testAdd_keepsTheSamplesInOrder() {
        var path = SwipePath(keys: [])
        path.add(CGPoint(x: 1, y: 2), at: 0)
        path.add(CGPoint(x: 3, y: 4), at: 0.01)

        XCTAssertEqual(path.samples, [
            SwipePath.Sample(point: CGPoint(x: 1, y: 2), time: 0),
            SwipePath.Sample(point: CGPoint(x: 3, y: 4), time: 0.01),
        ])
    }

    /// A finger that rests on the keys for a minute: still one path, with both its ends.
    func testAdd_heldForLong_staysWithinTheMostSamples() {
        var path = SwipePath(keys: [])
        for index in 0 ..< 7200 {
            path.add(CGPoint(x: index, y: 0), at: Double(index) / 120)
            XCTAssertLessThanOrEqual(path.samples.count, SwipePath.maxSampleCount)
        }

        XCTAssertEqual(path.samples.first?.time, 0)
        XCTAssertEqual(path.samples.last?.point.x, 7199)
        XCTAssertEqual(path.samples.map(\.time), path.samples.map(\.time).sorted())
    }

    // MARK: - Letters without a key

    private static func missingLetters(_ rows: [String]) -> [String: String] {
        let keys = DrawnSwipe.keys(rows)
        let letters = keys.filter { SwipeTypingKeys.letter(forCharacter: $0.letter) != nil }
        let missing = SwipeTypingKeys.letters(missingFrom: letters, marks: keys)
        return Dictionary(uniqueKeysWithValues: missing.map { key in
            (key.letter, keys.first { $0.frame == key.frame }!.letter)
        })
    }

    func testMissingLetters_areOnTheMarksInTheirPlaces() {
        XCTAssertEqual(
            Self.missingLetters(["1234567890", "!?ertyuiop", "asdfghjkl-", ",.cvbnm"]),
            ["q": "!", "w": "?", "z": ",", "x": "."],
            "PhahTaigi",
        )
        XCTAssertEqual(
            Self.missingLetters(["1234567890", "*?ertyuiop", "asdfghjkl-", ",.()bnm"]),
            ["q": "*", "w": "?", "z": ",", "x": ".", "c": "(", "v": ")"],
            "the first layout of the Ministry of Education",
        )
        XCTAssertEqual(Self.missingLetters(["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm", ",-"]), [:], "QWERTY")
        XCTAssertEqual(Self.missingLetters(["!ertyuiop", "asdfghjkl-", "wzxcvbnm"]), [:], "it has a `w` elsewhere")
    }

    func testMissingLetters_areReadWithTheSwipe() {
        let mark = Self.key("w", x: 40)
        let path = SwipePath(keys: [Self.key("e", x: 80)], missingLetters: [mark])

        XCTAssertEqual(path.keyOfEachLetter, [Self.key("e", x: 80), mark])
        XCTAssertNil(path.key(at: CGPoint(x: 50, y: 25)), "the key types no letter")
    }

    // MARK: - One key for each letter

    /// The split keyboard draws `g` in both halves.
    func testKeyOfEachLetter_letterDrawnTwice_isTheKeyTheFingerCameNearestTo() {
        let (left, right) = (Self.key("g", x: 80), Self.key("g", x: 240))
        let keys = [Self.key("d", x: 0), left, right, Self.key("h", x: 280)]

        var leftSwipe = SwipePath(keys: keys)
        leftSwipe.add(CGPoint(x: 20, y: 25), at: 0)
        leftSwipe.add(CGPoint(x: 110, y: 25), at: 0.1)
        XCTAssertEqual(leftSwipe.keyOfEachLetter, [keys[0], left, keys[3]])

        var rightSwipe = SwipePath(keys: keys)
        rightSwipe.add(CGPoint(x: 300, y: 25), at: 0)
        rightSwipe.add(CGPoint(x: 250, y: 25), at: 0.1)
        XCTAssertEqual(rightSwipe.keyOfEachLetter, [keys[0], right, keys[3]])
    }

    func testKeyOfEachLetter_nowhereNearer_isTheFirst() {
        let keys = [Self.key("g", x: 0), Self.key("g", x: 80)]
        var path = SwipePath(keys: keys)
        path.add(CGPoint(x: 60, y: 25), at: 0)

        XCTAssertEqual(path.keyOfEachLetter, [keys[0]])
    }
}
