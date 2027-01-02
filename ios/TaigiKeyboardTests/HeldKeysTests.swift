import Foundation
@testable import TaigiKeyboard
import XCTest

/// Pins the order two or three overlapping fingers type in (`HeldKeys`): the order the keys went
/// down, whatever the order of the lifts, each key once. That the handler runs it on KeyboardKit's
/// gestures is in `ActionHandlerHeldKeysTests`.
final class HeldKeysTests: XCTestCase {
    private typealias Keys = HeldKeys<Character, Int>

    /// What KeyboardKit reports of a finger. One that the system cancels reports nothing any more.
    private enum Event: Equatable {
        case press(Character)
        /// It lifts on or near its key.
        case release(Character)
        /// It lifts far away from its key.
        case end(Character)
    }

    /// How a touch is over.
    private enum Finish: CaseIterable {
        case released
        case liftedAway
        case cancelled
    }

    /// What a keyboard types that runs its keys through `HeldKeys`, one event every 10 ms.
    private func typed(_ events: [Event], hasTwins: Bool = false) -> String {
        var keys = Keys()
        var text = ""
        for (index, event) in events.enumerated() {
            let time = Double(index) * 0.01
            switch event {
            case let .press(key):
                text += keys.press(key, isText: true, hasTwin: hasTwins, on: 0, at: time)
            case let .release(key):
                switch keys.release(key, isText: true, on: 0, at: time) {
                case let .types(key): text.append(key)
                case .nothing: break
                case .unclaimed: text.append(key)
                }
                keys.end(key)
            case let .end(key):
                keys.end(key)
            }
        }
        return text
    }

    /// Every order in which the events of some touches can come, each touch's own in their order.
    private func interleavings(of touches: [[Event]]) -> [[Event]] {
        let open = touches.indices.filter { !touches[$0].isEmpty }
        guard !open.isEmpty else { return [[]] }
        return open.flatMap { index in
            var rest = touches
            let first = rest[index].removeFirst()
            return interleavings(of: rest).map { [first] + $0 }
        }
    }

    /// The touches of `keys`, one on each, for every way each of them can be over.
    private func touches(on keys: String) -> [[[Event]]] {
        keys.reduce([[]]) { lists, key in
            lists.flatMap { list in
                Finish.allCases.map { finish in
                    switch finish {
                    case .released: list + [[.press(key), .release(key)]]
                    case .liftedAway: list + [[.press(key), .end(key)]]
                    case .cancelled: list + [[.press(key)]]
                    }
                }
            }
        }
    }

    /// The rule spelled out: the keys in the order they went down, without those that lifted away
    /// before any other key went down. A cancelled touch looks like one that is still down.
    private func expectedText(_ events: [Event]) -> String {
        var text = ""
        for (index, event) in events.enumerated() {
            guard case let .press(key) = event else { continue }
            let later = events[(index + 1)...]
            let isTyped = later.first { event in
                switch event {
                case .press: true
                case let .release(released): released == key
                case let .end(ended): ended == key
                }
            }.map { $0 != .end(key) }
            if isTyped ?? false {
                text.append(key)
            }
        }
        return text
    }

    private func taps(on keys: String) -> [[Event]] {
        keys.map { [.press($0), .release($0)] }
    }

    /// The keys in the order they went down.
    private func pressedKeys(_ events: [Event]) -> String {
        String(events.compactMap { event -> Character? in
            guard case let .press(key) = event else { return nil }
            return key
        })
    }

    // MARK: - Order

    func testHeldKeys_secondKeyDownFirst_typesTheHeldOneBeforeIt() {
        XCTAssertEqual(typed([.press("a"), .press("b"), .release("b"), .release("a")]), "ab")
        XCTAssertEqual(typed([.press("a"), .press("b"), .release("a"), .release("b")]), "ab")
        XCTAssertEqual(typed([.press("a"), .release("a"), .press("b"), .release("b")]), "ab")
        XCTAssertEqual(typed([.press("a"), .press(" "), .release(" "), .release("a")]), "a ")
        XCTAssertEqual(typed([.press(" "), .press("a"), .release("a"), .release(" ")]), " a")
    }

    /// The second key is typed on its own release: lifted away from it, it types nothing.
    func testHeldKeys_secondKeyLiftedAway_typesOnlyTheFirst() {
        XCTAssertEqual(typed([.press("a"), .press("b"), .end("b"), .release("a")]), "a")
        XCTAssertEqual(typed([.press("a"), .press("b"), .end("a"), .release("b")]), "ab")
    }

    func testHeldKeys_everyOrderOfTwoFingers_typesInTouchDownOrderOnce() {
        var count = 0
        for touches in touches(on: "ab") {
            for events in interleavings(of: touches) {
                XCTAssertEqual(typed(events), expectedText(events), "\(events)")
                count += 1
            }
        }
        XCTAssertEqual(count, 38)
    }

    func testHeldKeys_everyOrderOfThreeFingers_typesInTouchDownOrderOnce() {
        for touches in touches(on: "ab ") {
            for events in interleavings(of: touches) {
                XCTAssertEqual(typed(events), expectedText(events), "\(events)")
            }
        }
    }

    /// Nothing is lost when every finger lifts on its key: three keys, three characters.
    func testHeldKeys_everyOrderOfThreeTaps_typesAllThree() {
        let orders = interleavings(of: taps(on: "abc"))
        XCTAssertEqual(orders.count, 90)
        for events in orders {
            XCTAssertEqual(typed(events), pressedKeys(events), "\(events)")
        }
    }

    /// Two thumbs on `a` and `b` in turn, each down again as soon as it is up.
    func testHeldKeys_sameKeyAgain_typesAgain() {
        XCTAssertEqual(
            typed([
                .press("a"), .press("b"), .release("a"), .press("a"), .release("b"), .press("b"), .release("b"),
                .release("a"),
            ]),
            "abab",
        )
        XCTAssertEqual(typed([.press("l"), .release("l"), .press("l"), .release("l")]), "ll")
    }

    /// The system cancelled the first touch on `a`; its new one is the one that counts.
    func testHeldKeys_sameKeyAfterACancelledTouch_typesOnce() {
        XCTAssertEqual(typed([.press("a"), .press("a"), .release("a")]), "a")
    }

    // MARK: - Twin keys

    /// The split keyboard has its center keys and its space bar in both halves: two thumbs on `g` are two
    /// touches with one name, and nothing says which of them lifts.
    func testHeldKeys_twinKeys_everyOrderTypesEachTouchOnce() {
        for keys in ["gg", "ggh", "gggh", "gghh", "gg a"] {
            for events in interleavings(of: taps(on: keys)) {
                XCTAssertEqual(typed(events, hasTwins: true), pressedKeys(events), "\(events)")
            }
        }
        XCTAssertEqual(typed([.press("g"), .press("g"), .release("g")], hasTwins: true), "gg", "not on the last lift")
    }

    /// A finger that leaves one of the twins without a release takes nothing from the other.
    func testHeldKeys_twinKeyLiftedAway_leavesTheOtherTouch() {
        XCTAssertEqual(typed([.press("g"), .press("g"), .end("g"), .release("g")], hasTwins: true), "gg")
        XCTAssertEqual(typed([.press("g"), .end("g"), .press("g"), .release("g")], hasTwins: true), "g")
    }

    /// A move on either of them keeps both from falling silent.
    func testHeldKeys_twinKeys_areHeardTogether() {
        var keys = Keys()
        _ = keys.press("g", isText: true, hasTwin: true, on: 0, at: 0)
        XCTAssertEqual(keys.press("g", isText: true, hasTwin: true, on: 0, at: 0.5), ["g"])
        keys.hear("g", at: 1)
        XCTAssertEqual(keys.press("h", isText: true, on: 0, at: 1.5), ["g"])
    }

    // MARK: - Keys that are not typed for another one

    func testHeldKeys_systemKeys_haveTheHeldLetterTypedAndActByThemselves() {
        var keys = Keys()
        XCTAssertEqual(keys.press("a", isText: true, on: 0, at: 0), [])
        XCTAssertEqual(keys.press("⇧", isText: false, on: 0, at: 0.1), ["a"])
        XCTAssertEqual(keys.press("b", isText: true, on: 0, at: 0.2), [], "⇧ is not typed for b")
        XCTAssertEqual(keys.release("⇧", isText: false, on: 0, at: 0.3), .types("⇧"))
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0.4), .nothing)
        XCTAssertEqual(keys.release("b", isText: true, on: 0, at: 0.5), .types("b"))
    }

    /// An open callout: what the key types is picked on its lift.
    func testHeldKeys_unsettledKey_waitsForItsRelease() {
        var keys = Keys()
        _ = keys.press("a", isText: true, on: 0, at: 0)
        XCTAssertEqual(keys.press("b", isText: true, on: 0, at: 0.6, leaving: ["a"]), [])
        XCTAssertEqual(keys.press("c", isText: true, on: 0, at: 0.65, leaving: ["a"]), ["b"])
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0.7), .types("a"))
    }

    /// What `a` types was picked from its callout, by whichever finger.
    func testHeldKeys_settledKey_typesNothingMore() {
        var keys = Keys()
        _ = keys.press("a", isText: true, on: 0, at: 0)
        keys.settle("a")
        XCTAssertFalse(keys.isWaiting("a"))
        XCTAssertEqual(keys.typedKeys, ["a"])
        XCTAssertEqual(keys.press("b", isText: true, on: 0, at: 0.6), [])
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0.7), .nothing)
    }

    /// A touch the system cancelled reports nothing any more: its letter does not turn up in front
    /// of a key pressed long after it.
    func testHeldKeys_silentKey_isNotTypedForAnother() {
        var keys = Keys()
        _ = keys.press("a", isText: true, on: 0, at: 0)
        XCTAssertEqual(keys.press("b", isText: true, on: 0, at: 0.8), [])

        keys = Keys()
        _ = keys.press("a", isText: true, on: 0, at: 0)
        keys.hear("a", at: 0.5)
        keys.hear("a", at: 0.6)
        XCTAssertEqual(keys.press("b", isText: true, on: 0, at: 1.2), ["a"], "held, and still heard of")
    }

    func testHeldKeys_releaseWithoutTouchDown_isUnclaimed() {
        var keys = Keys()
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0), .unclaimed)
        _ = keys.press("a", isText: true, on: 0, at: 0)
        XCTAssertEqual(keys.release("á", isText: true, on: 0, at: 0.9), .unclaimed, "a pick from the callout of a")
        keys.end("a")
        XCTAssertEqual(keys, Keys())
    }

    // MARK: - Pages

    /// `o`, then `123` before it lifts: the numbers are under the finger when it does, and the
    /// release comes for the one that took the place of `o`.
    func testHeldKeys_pageTurnedUnderAFinger_typesTheKeyThatWentDown() {
        var keys = Keys()
        _ = keys.press("o", isText: true, on: 0, at: 0)
        XCTAssertEqual(keys.press("#", isText: false, on: 0, at: 0.1), ["o"])
        XCTAssertEqual(keys.release("9", isText: true, on: 1, at: 0.15), .nothing, "the finger of o")
        XCTAssertEqual(keys.release("@", isText: false, on: 1, at: 0.2), .nothing, "the finger of 123")
        _ = keys.press("9", isText: true, on: 1, at: 0.3)
        XCTAssertEqual(keys.release("9", isText: true, on: 1, at: 0.4), .types("9"))
    }

    /// `-` and `ABC` are still held when the letters come. The lift of `ABC`, which is `123` by then, is not
    /// taken for the one of `-`: back on its own page `-` is known again.
    func testHeldKeys_pageTurnedUnderTwoFingers_eachLiftIsOfItsOwnKind() {
        var keys = Keys()
        _ = keys.press("-", isText: true, on: 1, at: 0)
        XCTAssertEqual(keys.press("@", isText: false, on: 1, at: 0.1), ["-"])
        XCTAssertEqual(keys.release("#", isText: false, on: 0, at: 0.2), .nothing, "the finger of ABC")
        _ = keys.press("o", isText: true, on: 0, at: 0.3)
        XCTAssertEqual(keys.press("#", isText: false, on: 0, at: 0.4), ["o"])
        XCTAssertEqual(keys.release("9", isText: true, on: 1, at: 0.5), .nothing, "the finger of o")
        XCTAssertEqual(keys.release("-", isText: true, on: 1, at: 0.5), .nothing, "typed before the page turned")
        XCTAssertEqual(keys.release("@", isText: false, on: 1, at: 0.6), .nothing, "the finger of 123")
        XCTAssertEqual(keys.release("a", isText: true, on: 1, at: 0.6), .unclaimed, "no finger is left")
    }

    /// Where the turned page cuts a touch off, nothing stays behind that swallows a later release.
    func testHeldKeys_pageTurned_leavesLaterReleasesAlone() {
        var keys = Keys()
        _ = keys.press("o", isText: true, on: 0, at: 0)
        _ = keys.press("#", isText: false, on: 0, at: 0.1)
        _ = keys.press("-", isText: true, on: 1, at: 0.3)
        XCTAssertEqual(keys.release("–", isText: true, on: 1, at: 0.9), .unclaimed, "a pick from the callout of -")
    }

    // MARK: - Swipe typing

    func testHeldKeys_swipe_startKeyTypesNothing() {
        var keys = Keys()
        _ = keys.press("h", isText: true, on: 0, at: 0)
        keys.beginSwipe()
        XCTAssertEqual(keys.press("x", isText: true, on: 0, at: 0.3), [], "h is a swipe, not a letter")
        XCTAssertEqual(keys.release("x", isText: true, on: 0, at: 0.4), .types("x"), "another finger's key types")
        keys.endSwipe()
        XCTAssertEqual(keys.release("h", isText: true, on: 0, at: 2), .nothing, "however late")
        keys.end("h")
        XCTAssertEqual(keys, Keys())
    }

    /// The last key of two fast thumbs becomes the swipe; the one before it was typed.
    func testHeldKeys_swipeRightAfterATap_isTheNewestTouch() {
        var keys = Keys()
        _ = keys.press("a", isText: true, on: 0, at: 0)
        XCTAssertEqual(keys.press("h", isText: true, on: 0, at: 0.1), ["a"])
        keys.beginSwipe()
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0.2), .nothing)
        XCTAssertEqual(keys.release("h", isText: true, on: 0, at: 0.5), .nothing)
    }

    /// The start key is not reported yet, and the tap before it is still to be released.
    func testHeldKeys_swipe_leavesTheKeyOfATap() {
        var keys = Keys()
        _ = keys.press("h", isText: true, on: 0, at: 0)
        keys.beginSwipe(leaving: ["h"])
        XCTAssertEqual(keys.release("h", isText: true, on: 0, at: 0.2), .types("h"))
        _ = keys.press("a", isText: true, on: 0, at: 0.3)
        XCTAssertEqual(keys.release("a", isText: true, on: 0, at: 0.4), .nothing)
    }

    /// KeyboardKit may report the start key only after the swipe was recognised.
    func testHeldKeys_swipe_startKeyReportedLate_typesNothing() {
        var keys = Keys()
        keys.beginSwipe()
        _ = keys.press("h", isText: true, on: 0, at: 0.2)
        _ = keys.press("x", isText: true, on: 0, at: 0.3)
        XCTAssertEqual(keys.release("h", isText: true, on: 0, at: 0.5), .nothing)
        XCTAssertEqual(keys.release("x", isText: true, on: 0, at: 0.6), .types("x"))

        keys.beginSwipe()
        keys.endSwipe()
        _ = keys.press("h", isText: true, on: 0, at: 1)
        XCTAssertEqual(keys.release("h", isText: true, on: 0, at: 1.1), .types("h"), "the swipe is over")
    }
}
