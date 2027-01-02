import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// The search for an emoji ends while fingers are on its keys: with the cross under one thumb while the other one types or
/// swipes, or because the text goes to another field. What they still do is for the search, never for the text.
@MainActor
final class EmojiSearchEndTests: KeyGestureTestCase {
    private final class Finger: UITouch {
        var point = CGPoint.zero
        var time: TimeInterval = 0
        var currentPhase = UITouch.Phase.began

        override var timestamp: TimeInterval {
            time
        }

        override var phase: UITouch.Phase {
            currentPhase
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private final class Touches: UIEvent {
        var fingers: Set<UITouch> = []

        override var allTouches: Set<UITouch>? {
            fingers
        }
    }

    private var window: UIWindow!
    private var anchor: UIView!
    private var surface: KeyTouchSurface!
    private var swipes: KeyTouchController!
    private var recognizer: KeyTouchRecognizer!
    private let presence = TouchPresenceRecognizer(target: nil, action: nil)
    private let event = Touches()
    private var restoreSwipeTyping: () -> Void = {}

    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    override func setUp() async throws {
        try await super.setUp()
        let isSwipeTypingEnabled = SharedSettings.shared.isSwipeTypingEnabled
        restoreSwipeTyping = { SharedSettings.shared.isSwipeTypingEnabled = isSwipeTypingEnabled }
        SharedSettings.shared.isSwipeTypingEnabled = true
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        anchor = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 216))
        window.addSubview(anchor)
        surface = KeyTouchSurface()
        surface.anchorView = anchor
        surface.keys = DrawnSwipe.qwerty
        surface.map.keys = DrawnSwipe.qwerty.map {
            KeyMap.Key(action: .character($0.letter), shape: KeyShape($0.frame))
        }
        swipes = KeyTouchController(
            surface: surface,
            dependencies: KeyTouchController.Dependencies(
                // As `KeyboardViewController.isSwipeAllowedNow`.
                isSwipeAllowed: { [unowned self] in context.keyboardType == .alphabetic },
                isCalloutOpen: { false },
                actionHandler: { [weak self] in self?.handler },
                trailColor: { .black },
            ),
        )
        swipes.install(in: window)
        recognizer = try XCTUnwrap(window.gestureRecognizers?.compactMap { $0 as? KeyTouchRecognizer }.first)
        presence.controller = controller
        presence.surface = surface
        handler.emojiSearch = EmojiSearch { _, then in
            then([])
            return DispatchWorkItem {}
        }
        startEnglish(with: "see you ")
        context.keyboardType = .emojis
        handler.openEmojiSearch()
    }

    override func tearDown() async throws {
        swipes?.uninstall()
        recognizer = nil
        swipes = nil
        surface = nil
        anchor = nil
        window = nil
        context.keyboardType = .alphabetic
        try await super.tearDown()
        // The keyboard is gone: it would have the engine drop the network, under the next test.
        restoreSwipeTyping()
    }

    /// Both recognisers hear of the finger; KeyboardKit says nothing yet.
    private func touch(_ letter: Character) -> Finger {
        let finger = Finger()
        finger.point = DrawnSwipe.center(of: letter)
        finger.time = time
        event.fingers.insert(finger)
        presence.touchesBegan([finger], with: event)
        recognizer.touchesBegan([finger], with: event)
        return finger
    }

    private func leave(_ finger: Finger) {
        finger.currentPhase = .ended
        recognizer.touchesEnded([finger], with: event)
        presence.touchesEnded([finger], with: event)
        event.fingers.remove(finger)
    }

    private func draw(_ finger: Finger, over letters: String) {
        let start = finger.time
        for sample in DrawnSwipe.samples(letters, on: surface.keys).dropFirst() {
            finger.point = sample.point
            finger.time = start + sample.time
            time = finger.time
            recognizer.touchesMoved([finger], with: event)
        }
    }

    func testSwipeUnderWay_asTheCrossLifts_writesNothing() {
        let finger = touch("h")
        press(.character("h"))
        draw(finger, over: "hel")
        handler.leaveEmojiSearch()
        draw(finger, over: "llo")
        leave(finger)
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    /// Only when the cross has lifted does the other finger go far enough for a swipe.
    func testFingerOnALetterAsTheCrossLifts_thatThenSwipes_writesNothing() {
        let finger = touch("h")
        press(.character("h"))
        handler.leaveEmojiSearch()
        draw(finger, over: "hello")
        leave(finger)
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    func testFingerOnALetterAsAnotherFieldComes_thatThenSwipes_writesNothing() {
        let finger = touch("h")
        press(.character("h"))
        handler.closeEmojiSearch()
        draw(finger, over: "hello")
        leave(finger)
        lift(.character("h"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    /// KeyboardKit reports a press some 30 ms behind the touch (`UnheardTaps`). The cross lifts in between.
    func testLetterTouchedInTheSearch_whosePressComesBehindTheCross_writesNothing() {
        let finger = touch("d")
        time += 0.01
        handler.leaveEmojiSearch()
        time += 0.02
        press(.character("d"))
        time += 0.06
        leave(finger)
        lift(.character("d"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    /// The keyboard hangs: the tap goes into the search without its press (`typeMissedTaps`), which comes behind the cross.
    func testTapTypedWithoutItsPress_whosePressComesBehindTheCross_writesNothing() {
        let finger = touch("d")
        time += 0.03
        leave(finger)
        time += 0.06
        handler.typeMissedTaps()
        XCTAssertEqual(handler.emojiSearch.query, "d")
        time += 0.1
        handler.leaveEmojiSearch()
        time += 0.05
        press(.character("d"))
        lift(.character("d"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    /// One thumb has slid from 123 to a digit and lifts, while the other one is on the cross, which then lifts too.
    func testCross_behindASlideFrom123_bringsTheEmojiKeyboardBack() {
        let page = KeyMap.Key(action: .keyboardType(.numeric), shape: KeyShape(CGRect(x: 0, y: 0, width: 40, height: 50)))
        let digits = KeyMap(keys: [
            KeyMap.Key(action: .character("1"), shape: KeyShape(CGRect(x: 200, y: 0, width: 40, height: 50))),
        ])
        handler.fingerWentDown()
        press(page.action)
        context.keyboardType = .numeric
        handler.followKeySlide(from: page, to: CGPoint(x: 220, y: 25), on: digits, isLifted: false)
        handler.followKeySlide(from: page, to: CGPoint(x: 220, y: 25), on: digits, isLifted: true)
        lift(page.action)
        XCTAssertEqual(handler.emojiSearch.query, "1")
        handler.leaveEmojiSearch()
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(context.keyboardType, .emojis)
        XCTAssertEqual(proxy.fullDocument, "see you ")
    }

    /// What it would write here ends up in a composition.
    func testFingerOnALetterAsTheCrossLifts_thatThenSwipes_writesNothing_inTaigi() {
        SharedSettings.shared.inputMode = .tl
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .tl)))
        let finger = touch("l")
        press(.character("l"))
        handler.leaveEmojiSearch()
        draw(finger, over: "lang")
        leave(finger)
        lift(.character("l"))
        XCTAssertEqual(proxy.fullDocument, "see you ")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Two thumbs type and swipe as fast as they can, KeyboardKit reports each key with a delay, sometimes a long one or
    /// not at all, and the search ends at any moment. The text stays as it is.
    func testThumbsWithLatePresses_neverReachTheText_howeverTheSearchEnds() {
        var random = SeededGenerator(state: 7)
        let letters = Array("dogheartplm")
        for round in 1 ... 400 {
            time += 2
            if !handler.emojiSearch.isOpen {
                context.keyboardType = .emojis
                handler.openEmojiSearch()
            }
            var events: [(at: TimeInterval, what: String, run: () -> Void)] = []
            var clock = time
            var free = letters
            let isSwiping = Int.random(in: 0 ..< 3, using: &random) == 0
            for _ in 1 ... Int.random(in: 1 ... 4, using: &random) {
                clock += .random(in: 0.01 ... 0.15, using: &random)
                // No two fingers on one key.
                let letter = free.remove(at: free.indices.randomElement(using: &random)!)
                let (downAt, length) = (clock, TimeInterval.random(in: 0.03 ... 0.2, using: &random))
                let delay: TimeInterval = switch isSwiping ? 2 : Int.random(in: 0 ..< 10, using: &random) {
                case 0: .random(in: 0.05 ... 0.3, using: &random)
                case 1: 99
                default: .random(in: 0 ... 0.03, using: &random)
                }
                var finger: Finger?
                let key = KeyboardAction.character(String(letter))
                events.append((downAt, "down \(letter)", { [unowned self] in finger = touch(letter) }))
                if isSwiping, Bool.random(using: &random) {
                    let way = String(letter) + "great"
                    for (index, sample) in DrawnSwipe.samples(way).dropFirst().enumerated() where sample.time < length {
                        events.append((downAt + sample.time, index == 0 ? "swipe" : "", { [unowned self] in
                            finger!.point = sample.point
                            finger!.time = time
                            recognizer.touchesMoved([finger!], with: event)
                        }))
                    }
                }
                events.append((downAt + length, "up \(letter)", { [unowned self] in
                    leave(finger!)
                    if event.fingers.isEmpty {
                        handler.lastFingerLeft(isCancelled: false)
                    }
                }))
                events.append((downAt + length + 0.06, "", { [unowned self] in handler.typeMissedTaps() }))
                if delay < 9 {
                    events.append((downAt + delay, "press \(letter)", { [unowned self] in press(key) }))
                    events.append((downAt + max(length, delay) + 0.001, "lift \(letter)", { [unowned self] in lift(key) }))
                }
            }
            let end = TimeInterval.random(in: 0 ... clock - time + 0.25, using: &random) + time
            let way = round % 2
            events.append((end, "CROSS \(way)", { [unowned self] in
                way == 0 ? handler.leaveEmojiSearch() : handler.closeEmojiSearch()
            }))
            events.sort { $0.at < $1.at }
            // A finger that comes down behind the end types into the text, as it should.
            guard let last = events.firstIndex(where: { $0.what.hasPrefix("CROSS") }) else { return }
            let late = events[last...].filter { $0.what.hasPrefix("down") }.count
            guard late == 0 else { continue }
            for event in events {
                time = max(time, event.at)
                event.run()
            }
            guard proxy.fullDocument == "see you " else {
                XCTFail("round \(round): “\(proxy.fullDocument)” by \(events.filter { !$0.what.isEmpty }.map { String(format: "%.3f ", $0.at - events[0].at) + $0.what })")
                return
            }
        }
    }
}
