import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Real fingers on the normal keyboard in a window: what reaches the document through KeyboardKit's own gestures.
@MainActor
final class KeyboardRealTouchTests: KeyboardOnScreenTestCase {
    private func place(_ letter: Character) throws -> CGPoint {
        let frame = try XCTUnwrap(surface.keys.first { $0.letter == String(letter) }, "no key for \(letter)").frame
        return try XCTUnwrap(surface.anchorView).convert(CGPoint(x: frame.midX, y: frame.midY), to: window)
    }

    private func type(_ text: String) throws {
        for character in text {
            try fingers.tap(character == " " ? spaceBar() : place(character))
        }
    }

    /// Beside `M`, at the end of its row.
    private func backspace() throws -> CGPoint {
        try CGPoint(x: window.bounds.width - 40, y: place("m").y)
    }

    private func readEnglish() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        controller.syncSettings()
        fingers.wait(0.1)
    }

    private func spaceBar() throws -> CGPoint {
        let space = controller.spaceFlickSurface
        wait { space.spaceBarFrames.count == 1 }
        let frame = try XCTUnwrap(space.spaceBarFrames.first)
        return try XCTUnwrap(space.anchorView).convert(CGPoint(x: frame.midX, y: frame.midY), to: window)
    }

    func testTaps_typeTheirLettersAndSpace() throws {
        try type("hello you")
        XCTAssertEqual(proxy.fullDocument, "hello you")
    }

    /// The first letters of a word, where the fingers landed, and the word before are enough for Space.
    func testFirstLetters_andSpace_writeTheWholeWord() throws {
        SharedSettings.shared.isSpacePickEnabled = true
        readEnglish()
        try type("see you tomor")
        _ = try picture("first-letters")
        try type(" ")
        XCTAssertEqual(proxy.fullDocument, "see you tomorrow ")
    }

    func testWordOfTheStrip_isWrittenByATap() throws {
        readEnglish()
        try type("tomor")
        let words = controller.state.autocompleteContext.suggestions.map(\.text)
        let index = try XCTUnwrap(words.firstIndex(of: "tomorrow"), "\(words)")
        // Three cells of equal width behind the button at the left.
        let (start, end) = (CGFloat(36), window.bounds.width)
        let top = try XCTUnwrap(surface.anchorView).convert(CGPoint.zero, to: window).y
        try fingers.tap(CGPoint(x: start + (end - start) * (CGFloat(index) + 0.5) / 3, y: top + 30))
        XCTAssertEqual(proxy.fullDocument, "tomorrow ")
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
        readEnglish()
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

    /// The strip follows the finger, and the document waits for it to lift.
    func testSwipeUnderWay_hasItsWordsOnTheStrip() throws {
        readEnglish()
        let way = try "hello".map(place)
        let preview = try XCTUnwrap(controller.actionHandler).swipeReader.preview
        let before = try picture()
        try fingers.down(at: way[0])
        for point in way[1 ... 2] {
            try fingers.slide(to: point, in: 0.4)
        }
        wait { !preview.cells.isEmpty }
        XCTAssertFalse(preview.cells.isEmpty)
        XCTAssertTrue(try isStripChanged(in: picture("swipe-under-way"), since: before))
        XCTAssertEqual(proxy.fullDocument, "")
        for point in way[3...] {
            try fingers.slide(to: point, in: 0.4)
        }
        try fingers.up(then: 0.1)
        XCTAssertEqual(proxy.fullDocument, "hello ")
        let strip = controller.state.autocompleteContext
        wait { strip.suggestions.first?.text == "hello" }
        XCTAssertEqual(strip.suggestions.first?.text, "hello")
        XCTAssertEqual(preview.cells, [], "the strip has its own words again")
    }

    /// Whether the strip, behind the button at its left, looks different from `before`.
    private func isStripChanged(in picture: RenderedPixels, since before: RenderedPixels) throws -> Bool {
        let top = try XCTUnwrap(surface.anchorView).convert(CGPoint.zero, to: window).y
        let rows = Int((top + 10) * Self.pictureScale) ..< Int((top + 45) * Self.pictureScale)
        let columns = Int(40 * Self.pictureScale) ..< picture.width
        return rows.contains { y in
            columns.contains { x in picture.rgb(x: x, y: y) != before.rgb(x: x, y: y) }
        }
    }

    func testLongPress_writesAnAccent() throws {
        write(in: .tl)
        try fingers.down(at: place("e"), then: 0.8)
        XCTAssertTrue(isCalloutOpen)
        try fingers.up()
        XCTAssertFalse(isCalloutOpen)
        XCTAssertEqual(controller.actionHandler?.composingManager.isComposing, true)
    }

    /// The letter itself is first in its list: a finger that only rested on the key types it. The accents lie beside
    /// it, away from the screen's nearer edge.
    func testLongPress_inEnglish_offersTheAccentsOfALetter() throws {
        for letter: Character in ["e", "o"] {
            proxy.reset()
            try fingers.down(at: place(letter), then: 0.8)
            XCTAssertTrue(isCalloutOpen, "\(letter)")
            _ = try picture("english-accents-\(letter)")
            try fingers.up()
            XCTAssertFalse(isCalloutOpen, "\(letter)")
            XCTAssertEqual(proxy.fullDocument, String(letter))
        }
        proxy.reset()
        let start = try place("e")
        let width = try XCTUnwrap(normalKeys["e"]).width
        try fingers.down(at: start, then: 0.8)
        try fingers.slide(to: CGPoint(x: start.x + width, y: start.y), in: 0.2)
        try fingers.up()
        let accents = try XCTUnwrap(TaigiCallouts.EnglishCallouts.accents["e"])
        XCTAssertTrue(accents.contains(proxy.fullDocument), proxy.fullDocument)
    }

    /// The first repeat comes after half a second, then ten a second.
    func testBackspaceHeld_deletesOnAndOn() throws {
        try type("hello you")
        try fingers.down(at: backspace(), then: 1.2)
        try fingers.up()
        let count = proxy.fullDocument.count
        XCTAssertTrue((0 ... 4).contains(count), proxy.fullDocument)
        fingers.wait(0.4)
        XCTAssertEqual(proxy.fullDocument.count, count, "nothing goes once the finger is up")
    }

    /// A word for every 22 points, back again with the finger.
    func testSlideFromBackspace_takesWords() throws {
        try type("hello you there")
        let start = try backspace()
        try fingers.down(at: start)
        try fingers.slide(to: CGPoint(x: start.x - 60, y: start.y), in: 0.25)
        XCTAssertEqual(proxy.fullDocument, "hello ")
        try fingers.slide(to: CGPoint(x: start.x - 35, y: start.y), in: 0.15)
        XCTAssertEqual(proxy.fullDocument, "hello you ")
        try fingers.up()
        XCTAssertEqual(proxy.fullDocument, "hello you ")
    }

    func testFingerHeldOnSpace_movesTheCaret() throws {
        try type("hello")
        let space = try spaceBar()
        try fingers.down(at: space, then: 0.8)
        try fingers.slide(to: CGPoint(x: space.x - 60, y: space.y), in: 0.4)
        try fingers.up()
        XCTAssertEqual(proxy.fullDocument, "hello")
        XCTAssertFalse((proxy.documentContextAfterInput ?? "").isEmpty, "the caret went back")
    }
}
