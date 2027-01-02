import CoreGraphics
import Foundation
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Pins whether a touch is a tap, a swipe or a tap that brushed the next key
/// (`SwipeTypingTracker`), which keys are swipeable and where swiping is allowed
/// (`SwipeTypingKeys`), and which key releases a swipe swallows (`SwipeTypingReleaseGate`).
///
/// Keys in the fixtures are 40 pt wide: `a` at x 0–40, `s` at 40–80, `d` at 80–120, one row 0–50.
final class SwipeTypingTests: XCTestCase {
    private static let keyA = SwipePath.Key(letter: "a", frame: CGRect(x: 0, y: 0, width: 40, height: 50))

    private static func point(_ x: CGFloat) -> CGPoint {
        CGPoint(x: x, y: 25)
    }

    /// Puts a finger down in the middle of `a`.
    private func touchA(_ tracker: inout SwipeTypingTracker, at time: TimeInterval = 0) {
        tracker.begin(on: Self.keyA, at: Self.point(20), time: time)
    }

    /// Moves it to `x`, where the letter key `letter` is. Returns whether that made it a swipe.
    private func move(
        _ tracker: inout SwipeTypingTracker,
        to letter: String?,
        x: CGFloat,
        at time: TimeInterval,
        isCalloutOpen: Bool = false,
    ) -> Bool {
        tracker.move(to: letter, at: Self.point(x), time: time, isCalloutOpen: isCalloutOpen)
    }

    // MARK: - Tap or swipe

    func testTracker_liftedOnTheStartKey_isNoSwipe() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertEqual(tracker.phase, .pending)
        XCTAssertFalse(move(&tracker, to: "a", x: 25, at: 0.05))
        XCTAssertEqual(tracker.end(at: 0.1), .notSwiped)
        XCTAssertEqual(tracker.phase, .idle)
    }

    func testTracker_farEnoughOnAnotherKey_isASwipe() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertFalse(move(&tracker, to: "s", x: 45, at: 0.05), "25 pt are not yet three quarters of a key")
        XCTAssertTrue(move(&tracker, to: "s", x: 50, at: 0.08))
        XCTAssertEqual(tracker.phase, .swiping)
        XCTAssertFalse(move(&tracker, to: "d", x: 100, at: 0.2), "it became one already")
        XCTAssertFalse(move(&tracker, to: nil, x: 140, at: 0.3))
        XCTAssertEqual(tracker.end(at: 0.4), .swiped)
        XCTAssertEqual(tracker.phase, .idle)
    }

    /// Down near the right edge of `a` and lifted just inside `s`: a finger that rolled.
    func testTracker_rollingOverTheKeyEdge_isNoSwipe() {
        var tracker = SwipeTypingTracker()
        tracker.begin(on: Self.keyA, at: Self.point(37), time: 0)
        XCTAssertFalse(move(&tracker, to: "s", x: 43, at: 0.05))
        XCTAssertEqual(tracker.end(at: 0.06), .notSwiped)
    }

    /// One recorded swipe in forty takes half a second over the first half key.
    func testTracker_startingSlowly_isASwipeAllTheSame() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertFalse(move(&tracker, to: "a", x: 30, at: 0.9))
        XCTAssertTrue(move(&tracker, to: "s", x: 55, at: 2))
    }

    func testTracker_offTheLetterKeys_waitsForTheNextOne() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertFalse(move(&tracker, to: nil, x: 60, at: 0.05))
        XCTAssertEqual(tracker.phase, .pending)
        XCTAssertTrue(move(&tracker, to: "d", x: 100, at: 0.1))
    }

    /// The finger aims at `a` and comes down on the digit above it: the swipe is the one from `a`.
    func testTracker_fromAKeyBesideTheLetters_beginsAtTheFirstLetter() {
        var tracker = SwipeTypingTracker()
        let one = SwipePath.Key(letter: "1", frame: CGRect(x: 0, y: -50, width: 40, height: 50))
        tracker.begin(on: one, at: CGPoint(x: 20, y: -25), time: 0)
        XCTAssertFalse(move(&tracker, to: nil, x: 20, at: 0.05))
        XCTAssertFalse(move(&tracker, to: "a", x: 20, at: 0.1), "a slide to one letter is no swipe")
        XCTAssertFalse(move(&tracker, to: "a", x: 35, at: 0.15))
        XCTAssertTrue(move(&tracker, to: "s", x: 45, at: 0.2))
        XCTAssertEqual(tracker.end(at: 0.3), .swiped)
    }

    /// Space, Shift, the split gap, a page or panel without swipes.
    func testTracker_touchNoSwipeStartsFrom_isNotTracked() {
        var tracker = SwipeTypingTracker()
        tracker.begin(on: nil, at: Self.point(20), time: 0)
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertFalse(move(&tracker, to: "s", x: 100, at: 0.05))
        XCTAssertEqual(tracker.end(at: 0.1), .notSwiped)
    }

    // MARK: - Long-press callout

    func testTracker_calloutOpen_theFingerPicksInIt() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertFalse(move(&tracker, to: "s", x: 60, at: 0.6, isCalloutOpen: true))
        XCTAssertEqual(tracker.phase, .idle)
        XCTAssertFalse(move(&tracker, to: "d", x: 100, at: 0.7), "the touch stays the callout's")
        XCTAssertEqual(tracker.end(at: 0.8), .notSwiped)
    }

    // MARK: - Fast typing

    /// A finger slides in fast typing: right after a letter the same way is not yet a swipe.
    func testTracker_rightAfterALetter_takesMoreTravel() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertEqual(tracker.end(at: 1), .notSwiped)

        touchA(&tracker, at: 1)
        XCTAssertFalse(move(&tracker, to: "s", x: 60, at: 1.02), "one key, where nearly two are asked for")
        XCTAssertTrue(move(&tracker, to: "d", x: 100, at: 1.04), "two keys are a swipe at any time")
        XCTAssertEqual(tracker.end(at: 1.3), .swiped)
    }

    func testTracker_aWhileAfterALetter_takesTheUsualTravel() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertEqual(tracker.end(at: 1), .notSwiped)

        touchA(&tracker, at: 1.1)
        XCTAssertFalse(move(&tracker, to: "s", x: 60, at: 1.2), "half the time: 1.375 keys")
        XCTAssertTrue(move(&tracker, to: "s", x: 60, at: 1.4), "0.4 s later: three quarters of one")
    }

    /// A short stroke next to a letter that the other thumb taps: `her`.
    func testTracker_inHalves_takesTheUsualTravelSooner() {
        for letterTime in [0.0, 0.1] {
            var tracker = SwipeTypingTracker()
            tracker.letterTyped(at: letterTime)
            tracker.begin(on: Self.keyA, at: Self.point(20), time: 0, isInHalves: true)
            tracker.letterTyped(at: letterTime)
            XCTAssertFalse(move(&tracker, to: "s", x: 60, at: letterTime + 0.05), "a quarter of the time: 1.69 keys")
            XCTAssertFalse(move(&tracker, to: "s", x: 74, at: letterTime + 0.1), "half the time: 1.375 keys")
            XCTAssertTrue(move(&tracker, to: "s", x: 60, at: letterTime + 0.2), "0.2 s later: three quarters of one")
        }
    }

    /// Nobody swipes two keys in a twentieth of a second and lifts: the finger brushed the second.
    func testTracker_brushingTheNextKey_isATapOfTheFirst() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertTrue(move(&tracker, to: "s", x: 55, at: 0.05))
        XCTAssertEqual(tracker.end(at: 0.06), .brushed(character: "a"))

        touchA(&tracker, at: 0.1)
        XCTAssertFalse(move(&tracker, to: "s", x: 60, at: 0.12), "it typed a letter")
    }

    func testTracker_fastButFar_isASwipe() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertTrue(move(&tracker, to: "d", x: 90, at: 0.05))
        XCTAssertFalse(move(&tracker, to: "s", x: 60, at: 0.06), "the farthest it went counts, not where it lifts")
        XCTAssertEqual(tracker.end(at: 0.06), .swiped)
    }

    func testTracker_shortButSlowerThanABrush_isASwipe() {
        var tracker = SwipeTypingTracker()
        touchA(&tracker)
        XCTAssertTrue(move(&tracker, to: "s", x: 60, at: 0.05))
        XCTAssertEqual(tracker.end(at: 0.08), .swiped)
    }

    // MARK: - Keys

    func testKeys_letter() {
        XCTAssertEqual(SwipeTypingKeys.letter(forCharacter: "a"), "a")
        XCTAssertEqual(SwipeTypingKeys.letter(forCharacter: "z"), "z")
        XCTAssertEqual(SwipeTypingKeys.letter(forCharacter: "N"), "n", "a shifted key is the same key")
        XCTAssertEqual(SwipeTypingKeys.letter(forCharacter: "o\u{0358}"), "o\u{0358}", "the o͘ key of Pe̍h-ōe-jī")
        XCTAssertEqual(SwipeTypingKeys.letter(forCharacter: "O\u{0358}"), "o\u{0358}")
        for other in ["1", "-", ",", "?", "", "nn", "á", "a\u{0301}", "ⁿ", "ㄅ", "ˋ", "，"] {
            XCTAssertNil(SwipeTypingKeys.letter(forCharacter: other), "'\(other)' is no swipe key")
        }
    }

    /// A swipe that begins on a key of several letters would be read without them.
    func testKeyFrames_swipesBeginOnLettersDigitsAndMarks_notOnKeysOfSeveralLetters() {
        let frame = CGRect(x: 1, y: 2, width: 3, height: 4)
        func frames(of character: String) -> TouchedKeyFrames.Value {
            TouchedKey.frames(of: .character(character), in: frame)
        }
        XCTAssertEqual(frames(of: "G"), .init(letters: [SwipePath.Key(letter: "g", frame: frame)]))
        XCTAssertEqual(frames(of: "o\u{0358}"), .init(letters: [SwipePath.Key(letter: "o\u{0358}", frame: frame)]))
        for other in ["0", "-", "，"] {
            XCTAssertEqual(frames(of: other), .init(others: [SwipePath.Key(letter: other, frame: frame)]))
        }
        for several in ["ph", "tsh", "nn", "ⁿ", "oo"] {
            XCTAssertEqual(frames(of: several), .init(), several)
        }
        XCTAssertEqual(
            TouchedKey.frames(of: .characterMargin("a"), in: frame),
            .init(others: [SwipePath.Key(letter: "a", frame: frame)]),
        )
    }

    func testKeys_isAllowed_onlyOnALatinLetterPage() {
        XCTAssertTrue(SwipeTypingKeys.isAllowed(inputMode: .tl, isAlphabeticPage: true, isPanelOpen: false))
        XCTAssertTrue(SwipeTypingKeys.isAllowed(inputMode: .poj, isAlphabeticPage: true, isPanelOpen: false))
        XCTAssertTrue(SwipeTypingKeys.isAllowed(inputMode: .english, isAlphabeticPage: true, isPanelOpen: false))
        XCTAssertFalse(SwipeTypingKeys.isAllowed(inputMode: .tps, isAlphabeticPage: true, isPanelOpen: false))
        XCTAssertFalse(SwipeTypingKeys.isAllowed(inputMode: .tl, isAlphabeticPage: false, isPanelOpen: false))
        XCTAssertFalse(SwipeTypingKeys.isAllowed(inputMode: .tl, isAlphabeticPage: true, isPanelOpen: true))
    }

    // MARK: - SwipeTypingReleaseGate

    func testReleaseGate_idle_swallowsNothing() {
        var gate = SwipeTypingReleaseGate()

        XCTAssertFalse(gate.swallowsRelease(at: 10))
    }

    /// The start key's release arrives while the finger is still swiping, or a callout
    /// character with it: every character release of the swipe is swallowed.
    func testReleaseGate_duringASwipe_swallowsEveryRelease() {
        var gate = SwipeTypingReleaseGate()
        gate.begin()

        XCTAssertTrue(gate.swallowsRelease(at: 10))
        XCTAssertTrue(gate.swallowsRelease(at: 10.1))
    }

    /// The release was swallowed before the swipe ended: the next one is a key of its own.
    func testReleaseGate_afterASwallowedRelease_theNextReleasePasses() {
        var gate = SwipeTypingReleaseGate()
        gate.begin()
        XCTAssertTrue(gate.swallowsRelease(at: 10))
        gate.end(at: 10.2)

        XCTAssertFalse(gate.swallowsRelease(at: 10.25))
    }

    /// KeyboardKit saw the touch-up after the recogniser did: one late release is swallowed,
    /// within the window only.
    func testReleaseGate_lateRelease_isSwallowedOnceWithinTheWindow() {
        var gate = SwipeTypingReleaseGate()
        gate.begin()
        gate.end(at: 10)

        XCTAssertTrue(gate.swallowsRelease(at: 10 + SwipeTypingReleaseGate.lateReleaseWindow))
        XCTAssertFalse(gate.swallowsRelease(at: 10.01))
    }

    func testReleaseGate_lateRelease_passesAfterTheWindow() {
        var gate = SwipeTypingReleaseGate()
        gate.begin()
        gate.end(at: 10)

        XCTAssertFalse(gate.swallowsRelease(at: 10 + SwipeTypingReleaseGate.lateReleaseWindow + 0.01))
    }

    /// A new touch went down before the late release came: that release is the new touch's.
    func testReleaseGate_clearLateRelease_letsTheNextReleasePass() {
        var gate = SwipeTypingReleaseGate()
        gate.begin()
        gate.end(at: 10)
        gate.clearLateRelease()

        XCTAssertFalse(gate.swallowsRelease(at: 10.01))
    }

    /// An end with no swipe open (the controller is torn down twice) arms nothing.
    func testReleaseGate_endWithoutBegin_armsNothing() {
        var gate = SwipeTypingReleaseGate()
        gate.end(at: 10)

        XCTAssertFalse(gate.swallowsRelease(at: 10.01))
    }
}
