import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layout experiment (iOS only, not for upstream): swipe typing over the bent keys —
/// hit-testing a turned key, the decoder's frames, and merging the strokes of one word made
/// with two thumbs (`ErgonomicSwipe`).
final class ErgonomicSwipeTests: XCTestCase {
    private typealias Placement = ErgonomicLayout.Placement
    private typealias Stroke = ErgonomicSwipe.Stroke

    private static func placement(
        _ id: String,
        center: CGPoint,
        size: CGSize = CGSize(width: 40, height: 20),
        angle: CGFloat,
    ) -> Placement {
        Placement(id: id, keyID: id, row: 0, center: center, size: size, angle: angle)
    }

    // MARK: - Hit testing

    func testPlacement_findsAPointInATurnedKeyByItsTurnedFrame() {
        // A 40 × 20 key turned 45°: its long axis runs down-right from the centre.
        let key = Self.placement("a", center: CGPoint(x: 100, y: 100), angle: .pi / 4)
        // 18 pt along the turned long axis: inside the key, though outside the upright 20 pt tall frame.
        let alongAxis = CGPoint(x: 100 + 18 * cos(CGFloat.pi / 4), y: 100 + 18 * sin(CGFloat.pi / 4))
        XCTAssertEqual(ErgonomicSwipe.distance(from: alongAxis, to: key), 0, accuracy: 0.0001)
        XCTAssertEqual(ErgonomicSwipe.placement(at: alongAxis, in: [key], tolerance: 0)?.id, "a")
        // The upright frame's corner is outside the turned key.
        let uprightCorner = CGPoint(x: 119, y: 91)
        XCTAssertGreaterThan(ErgonomicSwipe.distance(from: uprightCorner, to: key), 0)
        XCTAssertNil(ErgonomicSwipe.placement(at: uprightCorner, in: [key], tolerance: 0))
    }

    func testPlacement_matchesTheCornersTheLayoutDraws() {
        let key = Self.placement("q", center: CGPoint(x: 60, y: 80), angle: 10 * .pi / 180)
        let corners = ErgonomicLayout.corners(of: key)
        let centre = key.center
        for corner in corners {
            // Just inside each drawn corner.
            let inside = CGPoint(x: corner.x + (centre.x - corner.x) * 0.05, y: corner.y + (centre.y - corner.y) * 0.05)
            XCTAssertEqual(ErgonomicSwipe.placement(at: inside, in: [key], tolerance: 0)?.id, "q")
            // Just outside it.
            let outside = CGPoint(x: corner.x - (centre.x - corner.x) * 0.05, y: corner.y - (centre.y - corner.y) * 0.05)
            XCTAssertNil(ErgonomicSwipe.placement(at: outside, in: [key], tolerance: 0))
        }
    }

    func testPlacement_takesTheNearestKeyWithinTheToleranceOnly() {
        let left = Self.placement("a", center: CGPoint(x: 20, y: 10), angle: 0)
        let right = Self.placement("s", center: CGPoint(x: 62, y: 10), angle: 0)
        // In the 2 pt gap, nearer the right key.
        XCTAssertEqual(ErgonomicSwipe.placement(at: CGPoint(x: 41.5, y: 10), in: [left, right])?.id, "s")
        XCTAssertNil(ErgonomicSwipe.placement(at: CGPoint(x: 41.5, y: 10), in: [left, right], tolerance: 0))
        // Far from both: no key.
        XCTAssertNil(ErgonomicSwipe.placement(at: CGPoint(x: 200, y: 10), in: [left, right]))
    }

    func testPlacement_hitsEveryFanKeyAtItsCentreAndNothingInTheGap() {
        func letters(_ keys: String) -> [ErgonomicLayout.Key] {
            keys.map { ErgonomicLayout.Key(id: String($0), width: .letters(1)) }
        }
        let rows = [letters("qwertyuiop"), letters("asdfghjkl"), letters("zxcvbnm")]
        let size = CGSize(width: 890, height: 300)
        let placements = ErgonomicLayout.layout(rows: rows, size: size, shape: .fanSplit).placements
        for placement in placements {
            XCTAssertEqual(ErgonomicSwipe.placement(at: placement.center, in: placements, tolerance: 0)?.id, placement.id)
        }
        XCTAssertNil(ErgonomicSwipe.placement(at: CGPoint(x: size.width / 2, y: size.height / 2), in: placements))
    }

    func testLeftHandArc_hitsEachKeyAtItsCentreAndTheDecoderReadsRowsLeftToRight() {
        func letters(_ keys: String) -> [ErgonomicLayout.Key] {
            keys.map { ErgonomicLayout.Key(id: String($0), width: .letters(1)) }
        }
        let rows = [letters("qwertyuiop"), letters("asdfghjkl"), letters("zxcvbnm")]
        let size = CGSize(width: 626, height: 300)
        let placements = ErgonomicLayout.layout(rows: rows, size: size, shape: .oneHandArc, dockSide: .left).placements
        for placement in placements {
            XCTAssertEqual(ErgonomicSwipe.placement(at: placement.center, in: placements, tolerance: 0)?.id, placement.id)
        }
        let ids = rows.flatMap { $0.map(\.id) }
        let frames = ErgonomicSwipe.decoderFrames(
            of: placements,
            letters: Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) }),
        )
        for row in rows {
            let midXs = row.map { frames[$0.id]!.midX }
            XCTAssertEqual(midXs, midXs.sorted(), "\(row.map(\.id).joined())")
        }
    }

    func testDecoderFrames_centreEachLetterOnItsTurnedKeyAndKeepTheLeftCopyOfARepeat() {
        let placements = [
            Self.placement("k1", center: CGPoint(x: 30, y: 40), angle: 0.2),
            Placement(id: "k2", keyID: "k2", row: 0, center: CGPoint(x: 100, y: 50), size: CGSize(width: 30, height: 20), angle: 0.2),
            Placement(id: "k2#r", keyID: "k2", row: 0, center: CGPoint(x: 400, y: 50), size: CGSize(width: 30, height: 20), angle: -0.2),
            Self.placement("shift", center: CGPoint(x: 5, y: 5), angle: 0),
        ]
        let frames = ErgonomicSwipe.decoderFrames(of: placements, letters: ["k1": "a", "k2": "g"])
        XCTAssertEqual(Set(frames.keys), ["a", "g"])
        XCTAssertEqual(frames["a"]?.midX ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(frames["a"]?.midY ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(frames["a"]?.width ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(frames["g"]?.midX ?? 0, 100, accuracy: 0.001)
    }

    // MARK: - Merging strokes

    private static func stroke(_ entries: [(String, TimeInterval, CGFloat)]) -> Stroke {
        var stroke = Stroke()
        for (key, time, x) in entries {
            let point = CGPoint(x: x, y: 0)
            stroke.add(point, time: time)
            stroke.enter(key, at: point, time: time)
        }
        return stroke
    }

    func testMergedKeys_ordersBothThumbsKeysByTime() {
        // Left thumb: t … h; right thumb at the same time: i … n (as in "thin").
        let left = Self.stroke([("t", 0.00, 10), ("h", 0.20, 20)])
        let right = Self.stroke([("i", 0.10, 300), ("n", 0.30, 310)])
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([left, right]), ["t", "i", "h", "n"])
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([right, left]), ["t", "i", "h", "n"])
    }

    func testMergedKeys_countsAKeyRepeatedAcrossThumbsOnce() {
        // The fan repeats a centre key in both halves: both thumbs on "g" one after the other.
        let left = Self.stroke([("a", 0.00, 10), ("g", 0.10, 20)])
        let right = Self.stroke([("g", 0.15, 300), ("o", 0.25, 310)])
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([left, right]), ["a", "g", "o"])
        // A key left and entered again within one stroke is no repeat.
        let back = Self.stroke([("a", 0.0, 10), ("s", 0.1, 20), ("a", 0.2, 10)])
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([back]), ["a", "s", "a"])
    }

    func testStrokeEnter_ignoresTheKeyItIsStillOn() {
        var stroke = Stroke()
        stroke.enter("a", at: .zero, time: 0)
        stroke.enter("a", at: CGPoint(x: 1, y: 0), time: 0.01)
        stroke.enter("s", at: CGPoint(x: 2, y: 0), time: 0.02)
        XCTAssertEqual(stroke.entries.map(\.key), ["a", "s"])
    }

    func testMergedEntries_keepStrokeOrderForTheSameMoment() {
        let left = Self.stroke([("a", 0.1, 10)])
        let right = Self.stroke([("b", 0.1, 300)])
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([left, right]), ["a", "b"])
    }

    // MARK: - The decoded path

    func testCombinedPath_isTheOneStrokesOwnPoints() {
        var stroke = Self.stroke([("a", 0.0, 10), ("s", 0.1, 50)])
        stroke.add(CGPoint(x: 60, y: 0), time: 0.2)
        XCTAssertEqual(ErgonomicSwipe.combinedPath([stroke]).map(\.x), [10, 50, 60])
    }

    func testCombinedPath_joinsThumbsThatTakeTurnsEndToEnd() {
        let left = Self.stroke([("a", 0.0, 10), ("s", 0.1, 50)])
        let right = Self.stroke([("o", 0.2, 300), ("p", 0.3, 340)])
        XCTAssertTrue(ErgonomicSwipe.isSequential([left, right]))
        // Given in either order, the earlier thumb comes first.
        XCTAssertEqual(ErgonomicSwipe.combinedPath([right, left]).map(\.x), [10, 50, 300, 340])
    }

    func testCombinedPath_followsTheMergedKeyEntriesForThumbsAtTheSameTime() {
        var left = Self.stroke([("t", 0.00, 10), ("h", 0.20, 20)])
        left.add(CGPoint(x: 22, y: 0), time: 0.25)
        var right = Self.stroke([("i", 0.10, 300), ("n", 0.30, 310)])
        right.add(CGPoint(x: 312, y: 0), time: 0.35)
        XCTAssertFalse(ErgonomicSwipe.isSequential([left, right]))
        // The entries in time order, then the lift of the thumb that lifted last.
        XCTAssertEqual(ErgonomicSwipe.combinedPath([left, right]).map(\.x), [10, 300, 20, 310, 312])
    }

    func testTwoThumbStrokes_startAndEndWhereOneFingersPathWould() {
        // A three-key row "a s d" on the left and "j k l" on the right, 40 pt keys.
        var frames: [String: CGRect] = [:]
        for (index, letter) in ["a", "s", "d"].enumerated() {
            frames[letter] = CGRect(x: CGFloat(index) * 40, y: 0, width: 40, height: 40)
        }
        for (index, letter) in ["j", "k", "l"].enumerated() {
            frames[letter] = CGRect(x: 300 + CGFloat(index) * 40, y: 0, width: 40, height: 40)
        }
        func centre(_ letter: String) -> CGFloat {
            frames[letter]!.midX
        }
        // "dk" swiped with both thumbs at once and with the two thumbs one after the other ends
        // up on the same keys in the same order as with one finger.
        var left = Stroke()
        left.add(CGPoint(x: centre("d"), y: 20), time: 0)
        left.enter("d", at: CGPoint(x: centre("d"), y: 20), time: 0)
        var right = Stroke()
        right.add(CGPoint(x: centre("j"), y: 20), time: 0.05)
        right.enter("j", at: CGPoint(x: centre("j"), y: 20), time: 0.05)
        right.add(CGPoint(x: centre("k"), y: 20), time: 0.10)
        right.enter("k", at: CGPoint(x: centre("k"), y: 20), time: 0.10)
        XCTAssertEqual(ErgonomicSwipe.mergedKeys([left, right]), ["d", "j", "k"])
        let path = ErgonomicSwipe.combinedPath([left, right])
        XCTAssertEqual(path.first?.x ?? 0, centre("d"), accuracy: 0.001)
        XCTAssertEqual(path.last?.x ?? 0, centre("k"), accuracy: 0.001)
    }
}
