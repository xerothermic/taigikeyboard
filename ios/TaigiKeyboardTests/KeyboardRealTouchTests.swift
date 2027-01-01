import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Real fingers on the normal keyboard in a window: what reaches the document through KeyboardKit's own gestures.
@MainActor
final class KeyboardRealTouchTests: KeyboardOnScreenTestCase {
    private func place(_ letter: Character) throws -> CGPoint {
        let frame = try XCTUnwrap(normalKeys[String(letter)], "no key for \(letter)")
        return try XCTUnwrap(surface.anchorView).convert(CGPoint(x: frame.midX, y: frame.midY), to: window)
    }

    private func spaceBar() throws -> CGPoint {
        let space = controller.spaceFlickSurface
        wait { space.spaceBarFrames.count == 1 }
        let frame = try XCTUnwrap(space.spaceBarFrames.first)
        return try XCTUnwrap(space.anchorView).convert(CGPoint(x: frame.midX, y: frame.midY), to: window)
    }

    func testTaps_typeTheirLettersAndSpace() throws {
        for letter in "hello" {
            try fingers.tap(place(letter))
        }
        try fingers.tap(spaceBar())
        for letter in "you" {
            try fingers.tap(place(letter))
        }
        XCTAssertEqual(proxy.fullDocument, "hello you")
    }

    /// In fast typing the next finger is down before the last one has lifted, and may lift first.
    func testFingersThatOverlap_typeInTheOrderTheyCameDown() throws {
        try fingers.down(1, at: place("t"))
        try fingers.down(2, at: place("h"))
        try fingers.up(2)
        try fingers.up(1)
        try fingers.down(1, at: place("e"))
        try fingers.down(2, at: spaceBar())
        try fingers.up(1)
        try fingers.up(2)
        try fingers.tap(place("o"))
        XCTAssertEqual(proxy.fullDocument, "the o")
    }

    func testSwipe_writesItsWord() throws {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        for word in ["hello", "world"] {
            let way = try word.map(place)
            try fingers.down(at: way[0])
            for point in way.dropFirst() {
                try fingers.slide(to: point, in: 0.16)
            }
            try fingers.up(then: 0.1)
        }
        XCTAssertEqual(proxy.fullDocument, "hello world ")
    }

    func testLongPress_offersAccents() throws {
        try fingers.down(at: place("e"), then: 0.8)
        XCTAssertFalse(controller.state.calloutContext.secondaryActions.isEmpty)
        try fingers.up()
    }

    func testFingerHeldOnSpace_movesTheCaret() throws {
        for letter in "hello" {
            try fingers.tap(place(letter))
        }
        let space = try spaceBar()
        try fingers.down(at: space, then: 0.8)
        try fingers.slide(to: CGPoint(x: space.x - 60, y: space.y), in: 0.4)
        try fingers.up()
        XCTAssertEqual(proxy.fullDocument, "hello")
        XCTAssertFalse((proxy.documentContextAfterInput ?? "").isEmpty, "the caret went back")
    }
}
