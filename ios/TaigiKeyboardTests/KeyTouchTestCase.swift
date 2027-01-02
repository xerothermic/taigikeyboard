import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Fingers on the keys, from the touch to the text: `KeyTouchRecognizer` with its controller and
/// `ActionHandler`, fed the way UIKit and KeyboardKit feed them. Which of the two hears of a finger
/// first is not documented, so what two fingers do is tested in both orders. English, with an empty document.
@MainActor
class KeyTouchTestCase: KeyGestureTestCase {
    final class Finger: UITouch {
        var point = CGPoint.zero
        var time: TimeInterval = 0

        override var timestamp: TimeInterval {
            time
        }

        override func location(in _: UIView?) -> CGPoint {
            point
        }
    }

    private(set) var window: UIWindow!
    private(set) var surface: KeyTouchSurface!
    private(set) var swipes: KeyTouchController!
    private(set) var recognizer: KeyTouchRecognizer!
    var isSwipeAllowed = true
    var isCalloutOpen = false
    /// Whether what a finger does takes a turn of the main thread to itself, as it does on a device.
    var hasTurns = false
    private var anchor: UIView!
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
        hasTurns = false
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

    enum Order: CaseIterable {
        /// The recogniser hears of a finger before KeyboardKit reports its key.
        case touchFirst
        case keyFirst
    }

    /// The middle of the key of `letter`, the left one of two.
    func center(of letter: Character) -> CGPoint {
        DrawnSwipe.center(of: letter, on: surface.keys)
    }

    /// Puts a finger down in the middle of `key`, which KeyboardKit reports.
    func down(on key: Character, order: Order = .touchFirst) -> Finger {
        down(at: center(of: key), on: .character(String(key)), order: order)
    }

    /// Puts a finger down at `point`, where KeyboardKit has the key `action`, or none.
    func down(at point: CGPoint, on action: KeyboardAction?, order: Order = .touchFirst) -> Finger {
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
        endTurn()
        return finger
    }

    /// The main thread does what this turn has left for the next one, and what that leaves for the one after it, before
    /// another touch comes.
    func endTurn() {
        guard hasTurns else { return }
        for _ in 0 ..< 2 {
            takeTurn()
        }
    }

    /// The main thread does what was left for its next turn until now.
    func takeTurn() {
        var isDone = false
        DispatchQueue.main.async { isDone = true }
        while !isDone {
            _ = RunLoop.main.run(mode: .default, before: Date())
        }
    }

    /// Draws `finger`, which is on the first key of `letters`, over the others.
    func draw(_ finger: Finger, over letters: String) {
        let start = finger.time
        for sample in DrawnSwipe.samples(letters, on: surface.keys).dropFirst() {
            move(finger, to: sample.point, at: start + sample.time)
        }
    }

    func move(_ finger: Finger, to point: CGPoint, at time: TimeInterval) {
        finger.point = point
        finger.time = time
        self.time = time
        recognizer.touchesMoved([finger], with: UIEvent())
        endTurn()
    }

    /// Lifts `finger`, which went down on `action`.
    func up(_ finger: Finger, from action: KeyboardAction?) {
        recognizer.touchesEnded([finger], with: UIEvent())
        if let action {
            lift(action)
        }
        endTurn()
    }

    func up(_ finger: Finger, from key: Character) {
        up(finger, from: .character(String(key)))
    }

    /// Lifts `finger` far from the key `action` it went down on, which KeyboardKit then does not release.
    func upFarAway(_ finger: Finger, from action: KeyboardAction) {
        recognizer.touchesEnded([finger], with: UIEvent())
        handler.handle(.end, on: action)
        endTurn()
    }

    /// The main thread does all there is to do. On a busy Mac one turn of it may take longer than the time here.
    func settle() {
        for _ in 0 ..< 4 {
            takeTurn()
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }

    func wait(until isReached: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 5)
        while !isReached(), Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertTrue(isReached())
    }
}
