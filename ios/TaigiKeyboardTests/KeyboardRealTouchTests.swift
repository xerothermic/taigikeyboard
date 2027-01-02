import CoreGraphics
import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Real fingers on the normal keyboard in a window: what reaches the document through KeyboardKit's own gestures.
@MainActor
final class KeyboardRealTouchTests: KeyboardOnScreenTestCase {
    /// The middle of the key of `letter`, or of the mark that has its place.
    private func place(_ letter: Character) throws -> CGPoint {
        let keys = surface.keys + SwipeTypingKeys.letters(missingFrom: surface.keys, marks: surface.otherKeys)
        let frame = try XCTUnwrap(keys.first { $0.letter == String(letter) }, "no key for \(letter)").frame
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

    /// Tâi-lô with Hanji first and English words read among it; Space picks the first candidate.
    private func readTaigiAndEnglish() {
        let settings = SharedSettings.shared
        settings.keyboardLayoutType = .phahTaigi
        settings.isSpacePickEnabled = true
        settings.isEnglishInTaigiEnabled = true
        settings.storedIsHanjiFirst = true
        settings.candidateDisplayMode = .sideBySide
        write(in: .tl)
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        // The page of PhahTaigi has no Q, W, X and Z.
        wait { surface.keys.count == 22 }
    }

    private func spaceBar() throws -> CGPoint {
        let space = controller.spaceFlickSurface
        wait { space.spaceBarFrames.count == 1 }
        let frame = try XCTUnwrap(space.spaceBarFrames.first)
        return try XCTUnwrap(space.anchorView).convert(CGPoint(x: frame.midX, y: frame.midY), to: window)
    }

    /// Shift stands at the beginning of the row of `z`.
    private func shift() throws -> CGPoint {
        try CGPoint(x: 37, y: place("z").y)
    }

    /// `123`, and `ABC` on the page that it opens, at the beginning of the row of the space bar.
    private func pageKey() throws -> CGPoint {
        try CGPoint(x: 28, y: spaceBar().y)
    }

    func testTaps_typeTheirLettersAndSpace() throws {
        try type("hello you")
        assertText("hello you")
    }

    /// The keyboard hangs again and again while a finger is down. That one lifts and the next one comes down meanwhile:
    /// every letter is typed, in order.
    func testTaps_whileTheKeyboardHangs_areAllTyped() throws {
        for pause in [0.1, 0.4, 0.8] {
            proxy.reset()
            let letters = try "quicknoise".map(place)
            try fingers.down(at: letters[0])
            for letter in letters.dropFirst() {
                try fingers.whileTheKeyboardIsBusy {
                    fingers.wait(pause / 2)
                    try fingers.up(then: pause / 2)
                    try fingers.down(at: letter)
                }
                fingers.wait(0.02)
            }
            try fingers.up()
            assertText("quicknoise", "hangs for \(pause) s")
        }
    }

    /// A whole line while the keyboard does not answer at all.
    func testLine_whileTheKeyboardHangs_isTyped() throws {
        let line = try "hello you".map { try $0 == " " ? spaceBar() : place($0) }
        try fingers.whileTheKeyboardIsBusy {
            for key in line {
                try fingers.tap(key)
            }
        }
        assertText("hello you")
    }

    func testFirstKeyOfAPage_isTyped() throws {
        try assertFirstKeyOfAPageIsTyped()
    }

    /// Without auto-capitals Shift alone makes one, for one letter.
    func testShift_makesOneCapital() throws {
        let context = controller.state.keyboardContext
        try fingers.tap(shift())
        assertSoon(context.keyboardCase, .uppercased)
        try type("hi")
        assertText("Hi")
    }

    /// Also as the first key once the letters are back from another page.
    func testShift_afterAnotherPage_makesACapital() throws {
        let context = controller.state.keyboardContext
        try type("a")
        let pageKey = try pageKey()
        try fingers.tap(pageKey)
        assertSoon(context.keyboardType, .numeric)
        fingers.wait(0.3)
        try fingers.tap(pageKey)
        assertSoon(context.keyboardType, .alphabetic)
        fingers.wait(0.3)
        XCTAssertEqual(context.keyboardCase, .lowercased)
        try fingers.tap(shift())
        assertSoon(context.keyboardCase, .uppercased)
        try type("hi")
        assertText("aHi")
    }

    /// The first letters of a word, where the fingers landed, and the word before are enough for Space.
    func testFirstLetters_andSpace_writeTheWholeWord() throws {
        SharedSettings.shared.isSpacePickEnabled = true
        readEnglish()
        try type("see you tomor")
        let strip = controller.state.autocompleteContext
        wait { strip.suggestions.contains { $0.text == "tomorrow" } }
        _ = try picture("first-letters")
        try type(" ")
        assertText("see you tomorrow ")
    }

    func testWordOfTheStrip_isWrittenByATap() throws {
        readEnglish()
        try type("tomor")
        let strip = controller.state.autocompleteContext
        wait { strip.suggestions.contains { $0.text == "tomorrow" } }
        let words = strip.suggestions.map(\.text)
        let index = try XCTUnwrap(words.firstIndex(of: "tomorrow"), "\(words)")
        // Three cells of equal width behind the button at the left.
        let (start, end) = (CGFloat(36), window.bounds.width)
        let top = try XCTUnwrap(surface.anchorView).convert(CGPoint.zero, to: window).y
        try fingers.tap(CGPoint(x: start + (end - start) * (CGFloat(index) + 0.5) / 3, y: top + 30))
        assertText("tomorrow ")
    }

    // INVARIANT_ENGLISH_IN_TAIGI (behavioral-invariants.md §70)
    func testSpace_writesTheEnglishWordsAmongTaigi() throws {
        readTaigiAndEnglish()
        try type("taigi  typing in english ")
        assertText("台語 typing in English ")
    }

    /// trace: 牲醴 takes in all of `single`, so the English word stands behind it; no Taigi word takes in `hello`.
    /// A finger that comes down on R close to T, which is beside it on the page of PhahTaigi as well.
    // INVARIANT_KEYS_HIT_BESIDE (behavioral-invariants.md §71)
    func testSpace_writesTheTaigiWordWhoseKeyWasHitBeside() throws {
        let settings = SharedSettings.shared
        settings.isTaigiAutocorrectEnabled = true
        readTaigiAndEnglish()
        let (r, t) = try (place("r"), place("t"))
        try fingers.tap(CGPoint(x: r.x + 0.44 * (t.x - r.x), y: r.y))
        try type("aigi")
        XCTAssertEqual(controller.actionHandler?.composingManager.rawInput, "raigi")
        assertSoon(controller.state.autocompleteContext.suggestions.first?.additionalInfo["hanji"], "台語")
        _ = try picture("taigi-word-hit-beside")
        try type(" ")
        assertText("台語")
        try type("raigi")
        XCTAssertNil(controller.actionHandler?.composingManager.fetchContinuousCandidates().first?.pendingRaw)
    }

    func testEnglishWordAmongTaigi_isWrittenByATapOnTheStrip() throws {
        readTaigiAndEnglish()
        let strip = controller.state.autocompleteContext
        func placeOfTheEnglishWord() -> Int? {
            strip.suggestions.firstIndex { CandidateCellScript.marker(for: $0) == CandidateCellScript.english }
        }
        try type("single")
        assertSoon(placeOfTheEnglishWord(), 1, "single")
        _ = try picture("english-word-behind-a-taigi-one")
        controller.actionHandler?.composingManager.reset()
        proxy.reset()
        try type("hello")
        assertSoon(placeOfTheEnglishWord(), 0, "hello")
        _ = try picture("english-word-first")
        // The first cell begins behind the button at the left.
        let top = try XCTUnwrap(surface.anchorView).convert(CGPoint.zero, to: window).y
        try fingers.tap(CGPoint(x: 66, y: top + 30))
        assertText("hello ")
    }

    /// `w` is on the question mark of PhahTaigi's page. trace: no Taigi syllable has an `f` or a `d`.
    func testSwipe_amongTaigi_writesAnEnglishWord() throws {
        readTaigiAndEnglish()
        for (word, text) in [("friend", "friend "), ("with", "friend with "), ("new", "friend with new ")] {
            let way = try word.map(place)
            try fingers.down(at: way[0])
            for point in way.dropFirst() {
                try fingers.slide(to: point, in: 0.16)
            }
            try fingers.up()
            assertSoon(controller.actionHandler?.composingManager.rawInput, word)
            try type(" ")
            assertText(text)
            fingers.wait(0.4)
        }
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
        assertText("the o")
    }

    func testSwipe_writesItsWord() throws {
        readEnglish()
        for (word, text) in [("hello", "hello "), ("world", "hello world ")] {
            let way = try word.map(place)
            try fingers.down(at: way[0])
            for point in way.dropFirst() {
                try fingers.slide(to: point, in: 0.16)
            }
            try fingers.up()
            assertText(text)
        }
    }

    /// The halves of the split keyboard are for a thumb each.
    func testBothThumbs_onTheSplitKeyboard_writeOneWord() throws {
        try XCTSkipUnless(
            controller.resolveSplitKeyboardState().canOfferSplit, "the screen is too narrow for a split",
        )
        readEnglish()
        controller.toggleSplitKeyboard()
        defer { controller.toggleSplitKeyboard() }
        // `g` is on both halves.
        assertSoon(surface.keys.count { $0.letter == "g" }, 2)
        fingers.wait(0.1)
        for (drawn, text) in [("wOrK", "work "), ("sOMetHINg", "work something ")] {
            try drawWithBothThumbs(drawn)
            assertText(text, drawn)
            fingers.wait(0.4)
        }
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
        try fingers.up()
        assertText("hello ")
        assertSoon(controller.state.autocompleteContext.suggestions.first?.text, "hello")
        assertSoon(preview.cells, [], "the strip has its own words again")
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
        try longPress(place("e"))
        try liftFromCallout()
        assertSoon(controller.actionHandler?.composingManager.isComposing, true)
    }

    /// The letter itself is first in its list: a finger that only rested on the key types it. The accents lie beside
    /// it, away from the screen's nearer edge.
    func testLongPress_inEnglish_offersTheAccentsOfALetter() throws {
        for letter: Character in ["e", "o"] {
            proxy.reset()
            try longPress(place(letter), "\(letter)")
            _ = try picture("english-accents-\(letter)")
            try liftFromCallout("\(letter)")
            assertText(String(letter))
        }
    }

    /// The accents stand in a row above the key, each as wide as the key's cap. `e` has them to its right, `o` to its
    /// left.
    func testLongPress_picksTheAccentAboveTheFinger() throws {
        let inset = KeyboardLayoutConfiguration.standard(for: controller.state.keyboardContext).buttonInsets.leading
        XCTAssertGreaterThan(inset, 0)
        for (letter, way) in [("e", 1), ("o", -1)] as [(Character, CGFloat)] {
            let start = try place(letter)
            let cell = try XCTUnwrap(normalKeys[String(letter)]).width - 2 * inset
            let accents = try XCTUnwrap(TaigiCallouts.EnglishCallouts.calloutChars(for: String(letter)))
            for index in 1 ... accents.count {
                proxy.reset()
                try longPress(start, "\(letter)")
                try fingers.slide(to: CGPoint(x: start.x + way * cell * CGFloat(index), y: start.y), in: 0.16)
                try liftFromCallout("\(letter)")
                // Past the last one it stays with the last one.
                assertText(accents[min(index, accents.count - 1)], "\(letter), cell \(index)")
            }
            // And back again.
            proxy.reset()
            try longPress(start, "\(letter)")
            try fingers.slide(to: CGPoint(x: start.x + way * cell * 3, y: start.y), in: 0.16)
            try fingers.slide(to: CGPoint(x: start.x - way * cell / 4, y: start.y), in: 0.16)
            try liftFromCallout("\(letter)")
            assertText(String(letter), "back on the key")
        }
    }

    func testLongPress_highlightsTheAccentAboveTheFinger() throws {
        for letter: Character in ["e", "o"] {
            let start = try place(letter)
            try longPress(start, "\(letter)")
            try assertCellsFollowTheFinger(at: start.y, "\(letter)")
            _ = try picture("last-accent-\(letter)")
            try liftFromCallout("\(letter)")
        }
    }

    func testLongPress_inTaigi_highlightsTheToneAboveTheFinger() throws {
        write(in: .tl)
        for letter: Character in ["a", "i", "o"] {
            let start = try place(letter)
            try longPress(start, "\(letter)")
            try assertCellsFollowTheFinger(at: start.y, "\(letter)")
            try liftFromCallout("\(letter)")
            controller.actionHandler?.composingManager.reset()
        }
    }

    /// A finger that came down near the edge of its key is above the next cell already, or nearly so.
    func testLongPress_ofAFingerThatRests_writesTheLetterItself() throws {
        let start = try place("e")
        let width = try XCTUnwrap(normalKeys["e"]).width
        for side in [-0.45, 0.45] as [CGFloat] {
            proxy.reset()
            let point = CGPoint(x: start.x + width * side, y: start.y)
            try longPress(point)
            try fingers.slide(to: CGPoint(x: point.x + 4, y: point.y), in: 0.05)
            try fingers.slide(to: CGPoint(x: point.x - 4, y: point.y), in: 0.05)
            try fingers.slide(to: CGPoint(x: point.x + 3, y: point.y), in: 0.05)
            try liftFromCallout()
            assertText("e", "\(side) of a key beside the middle")
        }
    }

    /// The first repeat comes after half a second, then ten a second.
    func testBackspaceHeld_deletesOnAndOn() throws {
        try type("hello you")
        assertText("hello you")
        try fingers.down(at: backspace())
        wait { proxy.fullDocument.count <= 4 }
        try fingers.up()
        let count = proxy.fullDocument.count
        XCTAssertLessThanOrEqual(count, 4, proxy.fullDocument)
        fingers.wait(0.4)
        XCTAssertEqual(proxy.fullDocument.count, count, "nothing goes once the finger is up")
    }

    /// A word for every 22 points, back again with the finger.
    func testSlideFromBackspace_takesWords() throws {
        try type("hello you there")
        assertText("hello you there")
        let start = try backspace()
        try fingers.down(at: start)
        try fingers.slide(to: CGPoint(x: start.x - 60, y: start.y), in: 0.25)
        assertText("hello ")
        try fingers.slide(to: CGPoint(x: start.x - 35, y: start.y), in: 0.15)
        assertText("hello you ")
        try fingers.up(then: 0.2)
        XCTAssertEqual(proxy.fullDocument, "hello you ")
    }

    func testFingerHeldOnSpace_movesTheCaret() throws {
        try type("hello")
        assertText("hello")
        let space = try spaceBar()
        try takeHoldOfTheCaret(at: space)
        try fingers.slide(to: CGPoint(x: space.x - 60, y: space.y), in: 0.4)
        try fingers.up()
        XCTAssertEqual(proxy.fullDocument, "hello")
        XCTAssertFalse((proxy.documentContextAfterInput ?? "").isEmpty, "the caret went back")
    }
}
