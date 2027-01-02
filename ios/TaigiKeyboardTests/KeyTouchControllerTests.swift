import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Fingers on the keys, from the touch to the text: `KeyTouchRecognizer` with its controller and
/// `ActionHandler`, fed the way UIKit and KeyboardKit feed them. Which of the two hears of a finger
/// first is not documented, so what two fingers do is tested in both orders.
@MainActor
final class KeyTouchControllerTests: KeyGestureTestCase {
    private final class Finger: UITouch {
        var point = CGPoint.zero
        var time: TimeInterval = 0

        override var timestamp: TimeInterval {
            time
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private var window: UIWindow!
    private var anchor: UIView!
    private var surface: KeyTouchSurface!
    private var swipes: KeyTouchController!
    private var recognizer: KeyTouchRecognizer!
    private var isSwipeAllowed = true
    private var isCalloutOpen = false
    private var restoreSwipeTyping: () -> Void = {}

    override func setUp() async throws {
        try await super.setUp()
        // With swipe typing off, the keyboard has the engine do without the network.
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
        isSwipeAllowed = true
        isCalloutOpen = false
        swipes = KeyTouchController(
            surface: surface,
            dependencies: KeyTouchController.Dependencies(
                isSwipeAllowed: { [unowned self] in isSwipeAllowed },
                isCalloutOpen: { [unowned self] in isCalloutOpen },
                actionHandler: { [weak self] in self?.handler },
                trailColor: { .black },
            ),
        )
        swipes.install(in: window)
        recognizer = try XCTUnwrap(window.gestureRecognizers?.compactMap { $0 as? KeyTouchRecognizer }.first)
        startEnglish()
    }

    override func tearDown() async throws {
        swipes?.uninstall()
        recognizer = nil
        swipes = nil
        surface = nil
        anchor = nil
        window = nil
        try await super.tearDown()
        // The keyboard is gone: it would have the engine drop the network, under the next test.
        restoreSwipeTyping()
    }

    // MARK: - Fingers

    private enum Order: CaseIterable {
        /// The recogniser hears of a finger before KeyboardKit reports its key.
        case touchFirst
        case keyFirst
    }

    /// Puts a finger down in the middle of `key`, which KeyboardKit reports.
    private func down(on key: Character, order: Order = .touchFirst) -> Finger {
        down(at: DrawnSwipe.center(of: key), on: .character(String(key)), order: order)
    }

    /// Puts a finger down at `point`, where KeyboardKit has the key `action`, or none.
    private func down(at point: CGPoint, on action: KeyboardAction?, order: Order = .touchFirst) -> Finger {
        let finger = Finger()
        finger.point = point
        finger.time = time
        if order == .keyFirst, let action {
            press(action)
        }
        recognizer.touchesBegan([finger], with: UIEvent())
        if order == .touchFirst, let action {
            press(action)
        }
        return finger
    }

    /// Draws `finger`, which is on the first key of `letters`, over the others.
    private func draw(_ finger: Finger, over letters: String) {
        let start = finger.time
        for sample in DrawnSwipe.samples(letters, on: surface.keys).dropFirst() {
            finger.point = sample.point
            finger.time = start + sample.time
            time = finger.time
            recognizer.touchesMoved([finger], with: UIEvent())
        }
    }

    /// Lifts `finger`, which went down on `action`.
    private func up(_ finger: Finger, from action: KeyboardAction?) {
        recognizer.touchesEnded([finger], with: UIEvent())
        if let action {
            lift(action)
        }
    }

    private func up(_ finger: Finger, from key: Character) {
        up(finger, from: .character(String(key)))
    }

    /// Lifts `finger` far from the key `action` it went down on, which KeyboardKit then does not release.
    private func upFarAway(_ finger: Finger, from action: KeyboardAction) {
        recognizer.touchesEnded([finger], with: UIEvent())
        handler.handle(.end, on: action)
    }

    private func settle() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }

    private func wait(until isReached: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 5)
        while !isReached(), Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertTrue(isReached())
    }

    // MARK: - One finger

    func testSwipe_writesItsWordAndNotItsStartKey() {
        let finger = down(on: "h")
        draw(finger, over: "hello")
        XCTAssertEqual(proxy.fullDocument, "", "the word goes in when the finger lifts")
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "hello ")
    }

    /// The digits are drawn above the letters, and a finger that aims at the top row often comes down on one.
    private func downOnZero() -> Finger {
        surface.otherKeys = [SwipePath.Key(
            letter: "0",
            frame: CGRect(x: 9 * DrawnSwipe.keySize.width, y: -54, width: DrawnSwipe.keySize.width, height: 54),
        )]
        let middle = CGPoint(x: DrawnSwipe.center(of: "p").x, y: -27)
        return down(at: middle, on: .character("0"))
    }

    func testSwipe_fromADigitAboveTheLetters_writesItsWord() {
        let finger = downOnZero()
        draw(finger, over: "people")
        up(finger, from: .character("0"))
        XCTAssertEqual(proxy.fullDocument, "people ")
    }

    func testDigit_isTypedWhereTheFingerReachesOneLetterAtMost() {
        let finger = downOnZero()
        finger.point = DrawnSwipe.center(of: "p")
        recognizer.touchesMoved([finger], with: UIEvent())
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
        up(finger, from: .character("0"))
        XCTAssertEqual(proxy.fullDocument, "0")
    }

    /// A tap there types `a`, and a swipe begins at `a`.
    func testSwipe_fromTheRoomBesideAShortRow_beginsAtItsLetter() {
        let size = CGSize(width: DrawnSwipe.keySize.width / 2, height: DrawnSwipe.keySize.height)
        surface.otherKeys = [SwipePath.Key(letter: "a", frame: CGRect(origin: CGPoint(x: 0, y: 54), size: size))]
        let finger = down(at: CGPoint(x: size.width / 2, y: 54 + size.height / 2), on: .characterMargin("a"))
        finger.point = CGPoint(x: DrawnSwipe.center(of: "a").x + size.width / 2, y: DrawnSwipe.center(of: "a").y)
        recognizer.touchesMoved([finger], with: UIEvent())
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive, "still on A, one key from where it came down")
        finger.point = DrawnSwipe.center(of: "s")
        recognizer.touchesMoved([finger], with: UIEvent())
        XCTAssertTrue(TaigiCallouts.isSwipeTypingActive)
    }

    func testTap_isTheKeyboards() {
        let finger = down(on: "h")
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "h")
    }

    func testBrushedKey_isTypedOnce() {
        let finger = down(on: "h")
        finger.point.x += DrawnSwipe.keySize.width
        finger.time += 0.05
        recognizer.touchesMoved([finger], with: UIEvent())
        finger.time += 0.01
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "h")
    }

    func testSwipe_offTheLetterPageOrBehindAPanel_isNone() {
        for reason in ["page", "panel"] {
            isSwipeAllowed = reason != "page"
            surface.isPanelOpen = reason == "panel"
            let finger = down(on: "h")
            draw(finger, over: "hello")
            upFarAway(finger, from: .character("h"))
            XCTAssertEqual(proxy.fullDocument, "", reason)
        }
    }

    func testCalloutOpen_theFingerPicksInIt() {
        let finger = down(on: "h")
        isCalloutOpen = true
        draw(finger, over: "hello")
        upFarAway(finger, from: .character("h"))
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
    }

    func testSwipe_cancelledByTheSystem_writesNothing() {
        let finger = down(on: "h")
        draw(finger, over: "hello")
        XCTAssertTrue(TaigiCallouts.isSwipeTypingActive)
        recognizer.touchesCancelled([finger], with: UIEvent())
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
    }

    func testUninstall_duringASwipe_writesNothing() {
        let finger = down(on: "h")
        draw(finger, over: "hello")
        swipes.uninstall()
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
    }

    // MARK: - Two fingers

    func testSecondFingerOnAKey_wordGoesInFirst() {
        for order in Order.allCases {
            startEnglish()
            let first = down(on: "h")
            draw(first, over: "hello")
            let second = down(on: "x", order: order)
            XCTAssertEqual(proxy.fullDocument, "hello ", "\(order)")
            up(first, from: "h")
            up(second, from: "x")
            settle()
            XCTAssertEqual(proxy.fullDocument, "hello x", "\(order)")
        }
    }

    /// Two thumbs in turns: the second starts its word before the first has lifted.
    func testSecondFingerSwipes_bothWordsInOrder() {
        for order in Order.allCases {
            startEnglish()
            let first = down(on: "h")
            draw(first, over: "hello")
            let second = down(on: "h", order: order)
            recognizer.touchesEnded([first], with: UIEvent())
            draw(second, over: "hello")
            up(second, from: "h")
            settle()
            XCTAssertEqual(proxy.fullDocument, "hello hello ", "\(order)")
        }
    }

    func testBackspaceDuringASwipe_writesNothingAndDeletesNothing() {
        for order in Order.allCases {
            startEnglish(with: "say ")
            let first = down(on: "h")
            draw(first, over: "hello")
            let second = down(at: CGPoint(x: 380, y: 135), on: .backspace, order: order)
            up(second, from: .backspace)
            up(first, from: "h")
            settle()
            XCTAssertEqual(proxy.fullDocument, "say ", "\(order)")
        }
    }

    /// The toolbar, the gap of the split keyboard: no key reports that finger, and the word is not lost.
    func testSecondFingerOnNoKey_wordGoesInByItself() {
        for isLiftedAtOnce in [false, true] {
            startEnglish()
            let first = down(on: "h")
            draw(first, over: "hello")
            let second = down(at: CGPoint(x: 200, y: -20), on: nil)
            XCTAssertEqual(proxy.fullDocument, "")
            if isLiftedAtOnce {
                up(second, from: nil)
            } else {
                settle()
            }
            XCTAssertEqual(proxy.fullDocument, "hello ", "lifted at once: \(isLiftedAtOnce)")
            up(first, from: "h")
            settle()
            XCTAssertEqual(proxy.fullDocument, "hello ", "lifted at once: \(isLiftedAtOnce)")
        }
    }

    // MARK: - The strip while the finger is on its way

    /// The words of the swipe under way, in the cells of the strip.
    private var stripWords: [String?] {
        handler.swipeReader.preview.cells
    }

    func testSwipeUnderWay_showsItsWordAndWritesNothing() {
        let finger = down(on: "h")
        draw(finger, over: "hel")
        wait { !stripWords.isEmpty }
        let halfway = stripWords
        finger.point = DrawnSwipe.center(of: "l")
        draw(finger, over: "lo")
        wait { stripWords.first == "hello" }
        XCTAssertNotEqual(halfway, stripWords)
        XCTAssertEqual(proxy.fullDocument, "")
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "hello ")
    }

    func testSwipeUnderWay_inTaigi_leavesTheCompositionAlone() {
        SharedSettings.shared.inputMode = .tl
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .tl)))
        type("gua")
        let finger = down(on: "t")
        draw(finger, over: "taigi")
        wait { stripWords.first == "taigi" }
        XCTAssertEqual(handler.composingManager.rawInput, "gua")
        XCTAssertEqual(proxy.fullDocument, "gua")
        up(finger, from: "t")
        XCTAssertEqual(handler.composingManager.rawInput, "gua taigi")
    }

    /// As the pre-edit will have it: with the case of Shift and the marks of Pe̍h-ōe-jī.
    func testSwipeUnderWay_showsTheWordAsItWillBeWritten() {
        let isDoubleTapOOEnabled = SharedSettings.shared.isDoubleTapOOEnabled
        defer { SharedSettings.shared.isDoubleTapOOEnabled = isDoubleTapOOEnabled }
        SharedSettings.shared.isDoubleTapOOEnabled = true
        SharedSettings.shared.inputMode = .poj
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .poj)))
        surface.keys = DrawnSwipe.qwertyPOJ
        // The keyboard hears of new settings in a later turn, and has small letters then.
        settle()
        tap(.shift(.lowercased))
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .uppercased)
        let finger = down(on: "h")
        draw(finger, over: "ho\u{0358}")
        wait { stripWords.first == "Ho\u{0358}" }
        up(finger, from: "h")
        XCTAssertEqual(handler.composingManager.composingText, "Ho\u{0358}")
    }

    func testSwipeThatWritesNothing_givesTheStripItsOwnWordsBack() {
        let ends: [(name: String, end: (Finger) -> Void)] = [
            ("the system takes the finger", { [unowned self] in recognizer.touchesCancelled([$0], with: UIEvent()) }),
            ("the keys are shaped", { [unowned self] _ in swipes.forgetTouch() }),
            ("Backspace", { [unowned self] _ in tap(.backspace) }),
            ("the keyboard goes away", { [unowned self] _ in swipes.uninstall() }),
        ]
        for (name, end) in ends {
            let finger = down(on: "h")
            draw(finger, over: "hello")
            wait { !stripWords.isEmpty }
            end(finger)
            XCTAssertEqual(stripWords, [], name)
            settle()
            XCTAssertEqual(stripWords, [], name)
        }
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSwipe_offTheLetterPage_isNotRead() {
        isSwipeAllowed = false
        let finger = down(on: "h")
        draw(finger, over: "hello")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(stripWords, [])
        upFarAway(finger, from: .character("h"))
    }

    /// Has every read for the strip answered with `zebra`, which no swipe over `hello` means. Returns what
    /// was asked last.
    private func answerZebraForTheStrip() -> () -> SwipePath? {
        var path: SwipePath?
        handler.swipeReader = SwipeReader(
            questionAbout: { [unowned self] in handler.swipeQuestion(about: $0) },
            shownText: { $0 },
            uptime: { [unowned self] in time },
            readInBackground: { question, then in
                path = question.path
                let work = DispatchWorkItem { then([RustEngineBridge.TouchReading(word: "zebra", probability: 1)]) }
                DispatchQueue.main.async(execute: work)
                return work
            },
        )
        return { path }
    }

    /// The one finger stays on its key, the other brushes the next one.
    func testTap_isNotRead() {
        let lastPath = answerZebraForTheStrip()
        for (travel, duration) in [(0.3, 0.2), (1, 0.05)] {
            time += 1
            let finger = down(on: "h")
            finger.point.x += travel * DrawnSwipe.keySize.width
            finger.time += duration
            time = finger.time
            recognizer.touchesMoved([finger], with: UIEvent())
            up(finger, from: "h")
            time += 0.1
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertNil(lastPath(), "\(travel) keys in \(duration) s")
        }
        XCTAssertEqual(proxy.fullDocument, "hh")
    }

    /// The word before counts, and in Taigi the engine takes it from the composition.
    func testQuestion_hasWhatTheWordBeforeIsTakenFrom() {
        let path = SwipePath(keys: surface.keys)
        startEnglish(with: "thank ")
        XCTAssertEqual(handler.swipeQuestion(about: path).previousWord, "thank")
        startEnglish()
        SharedSettings.shared.inputMode = .tl
        type("gua")
        XCTAssertEqual(handler.swipeQuestion(about: path).composition, "gua")
    }

    /// A finger that lifts on its way has come a bit farther since the strip's last read.
    func testLift_isReadAnew() {
        let lastPath = answerZebraForTheStrip()
        let finger = down(on: "h")
        draw(finger, over: "hello")
        wait { lastPath()?.samples.last?.point == DrawnSwipe.center(of: "o") && stripWords.first == "zebra" }
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "hello ")
    }

    /// A finger that has rested writes the word the strip highlights.
    func testLift_afterARest_isNotReadAnew() {
        let lastPath = answerZebraForTheStrip()
        let finger = down(on: "h")
        draw(finger, over: "hello")
        wait { lastPath()?.samples.last?.point == DrawnSwipe.center(of: "o") && stripWords.first == "zebra" }
        time += 0.4
        finger.time = time
        up(finger, from: "h")
        XCTAssertEqual(proxy.fullDocument, "zebra ")
    }

    /// Another finger ends the swipe where the strip's last read found it.
    func testSamePath_isNotReadTwice() {
        let lastPath = answerZebraForTheStrip()
        let first = down(on: "h")
        draw(first, over: "hello")
        wait { lastPath()?.samples.last?.point == DrawnSwipe.center(of: "o") && stripWords.first == "zebra" }
        let second = down(on: "x")
        XCTAssertEqual(proxy.fullDocument, "zebra ")
        up(first, from: "h")
        up(second, from: "x")
        XCTAssertEqual(proxy.fullDocument, "zebra x")
    }

    // MARK: - Recogniser

    private final class Observer: KeyTouchObserver {
        var events: [String] = []
        private var names: [ObjectIdentifier: String] = [:]

        func name(_ touch: UITouch, _ name: String) {
            names[ObjectIdentifier(touch)] = name
        }

        func keyTouchBegan(_ touch: UITouch) {
            events.append("began \(names[ObjectIdentifier(touch)] ?? "?")")
        }

        func keyTouchMoved(_ touches: [UITouch]) {
            events.append("moved \(names[ObjectIdentifier(touches[0])] ?? "?")")
        }

        func keyTouchFinished(_ touch: UITouch, cancelled: Bool) {
            events.append("\(cancelled ? "cancelled" : "ended") \(names[ObjectIdentifier(touch)] ?? "?")")
        }
    }

    /// The newest finger is the one that may swipe; an older one is heard of no more.
    func testRecognizer_followsTheNewestFinger() {
        let recognizer = KeyTouchRecognizer(target: nil, action: nil)
        let observer = Observer()
        recognizer.observer = observer
        let (first, second, third) = (Finger(), Finger(), Finger())
        for (finger, name) in [(first, "1"), (second, "2"), (third, "3")] {
            observer.name(finger, name)
        }
        (first.time, second.time, third.time) = (1, 2, 3)
        let event = UIEvent()

        recognizer.touchesBegan([first], with: event)
        recognizer.touchesMoved([first], with: event)
        // Both in one event: in the order they went down.
        recognizer.touchesBegan([third, second], with: event)
        recognizer.touchesMoved([first, second], with: event)
        recognizer.touchesMoved([third], with: event)
        recognizer.touchesEnded([first, second], with: event)
        recognizer.touchesCancelled([third], with: event)
        recognizer.touchesEnded([first], with: event)

        XCTAssertEqual(observer.events, [
            "began 1", "moved 1", "began 2", "began 3", "moved 3", "cancelled 3",
        ])
    }
}
