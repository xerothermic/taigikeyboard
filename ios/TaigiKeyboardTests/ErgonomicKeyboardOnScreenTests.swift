import CoreGraphics
import KeyboardKit
import SwiftUI
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Ergonomic layouts (iOS only, not for upstream) on the real keyboard in a window: that the keys are drawn where the
/// touches are read for them, and real fingers on them.
@MainActor
final class ErgonomicKeyboardOnScreenTests: KeyboardOnScreenTestCase {
    private static let choices: [ErgonomicShapeChoice] = [.smile, .fanSplit, .leftArc, .rightArc]

    override func setUp() async throws {
        // Each shape in turn, and the pictures of each.
        executionTimeAllowance = 300
        try await super.setUp()
    }

    private var session: ErgonomicShapeSession {
        controller.ergonomicShapeSession
    }

    /// Picks `choice` and waits until its keys stand.
    private func choose(_ choice: ErgonomicShapeChoice) {
        diary.begin("\(choice)")
        controller.selectErgonomicShape(choice)
        controller.syncSettings()
        wait {
            session.phase == .still
                && session.drawing.form == (controller.resolveErgonomicForm() ?? .straight)
                && !surface.keys.isEmpty
                && (choice == .normal ? surface.bend == nil : areAllLettersDrawn)
        }
        controller.state.keyboardContext.keyboardCase = .lowercased
        fingers.wait(0.1)
        proxy.reset()
    }

    /// The fan draws some letters twice.
    private var areAllLettersDrawn: Bool {
        Set(drawnLetters.map(\.letter)).count == 26
    }

    /// The letter keys where they are drawn, on the whole surface.
    private var drawnLetters: [(letter: String, key: BentKeys.Key)] {
        (surface.bend?.rows.joined().filter(\.isLetter) ?? []).compactMap { key in
            surface.keys.first { $0.frame == key.straight }.map { ($0.letter, key) }
        }
    }

    private func inWindow(_ point: CGPoint) -> CGPoint {
        surface.anchorView?.convert(point, to: window) ?? .zero
    }

    /// The point of the window that is `share` of the key's sides off its middle.
    private func place(_ share: CGPoint, of key: KeyShape) -> CGPoint {
        let (x, y) = (share.x * key.size.width, share.y * key.size.height)
        return inWindow(CGPoint(
            x: key.center.x + x * cos(key.angle) - y * sin(key.angle),
            y: key.center.y + x * sin(key.angle) + y * cos(key.angle),
        ))
    }

    private func place(_ share: CGPoint = .zero, of key: BentKeys.Key) -> CGPoint {
        place(share, of: KeyShape(center: key.center, size: key.size, angle: key.angle))
    }

    private func key(_ letter: String) throws -> BentKeys.Key {
        try XCTUnwrap(drawnLetters.first { $0.letter == letter }, letter).key
    }

    /// How high the key area with the toolbar above it is now.
    private func keyboardHeight() throws -> CGFloat {
        try XCTUnwrap(surface.anchorView).bounds.height
    }

    // MARK: - Where the keys are

    func testShapes_keysAreDrawnWhereTheTouchesAreReadForThem() throws {
        let anchor = try XCTUnwrap(surface.anchorView)
        let height = try keyboardHeight()
        // With the digits.
        let straightHeight = try XCTUnwrap(normalKeys["v"]).height * 5
        let insets = KeyboardLayoutConfiguration.standard(for: controller.state.keyboardContext).buttonInsets
        _ = try picture("normal")
        for choice in Self.choices {
            choose(choice)
            let picture = try picture("\(choice)")
            let growth = choice.shape == .oneHandArc
                ? ErgonomicRoom(
                    keyboardWidth: window.bounds.width,
                    screenSize: window.bounds.size,
                    straightHeight: straightHeight,
                    rowCount: 5,
                ).arcHeight - straightHeight
                : 0
            XCTAssertEqual(try keyboardHeight(), height + growth, accuracy: 0.5, "\(choice)")
            let straightKey = try XCTUnwrap(normalKeys["g"]).height
            XCTAssertGreaterThan(try key("g").size.height, straightKey * 0.8, "\(choice)")
            XCTAssertEqual(Set(drawnLetters.map(\.letter)).count, 26, "\(choice)")
            for (letter, key) in drawnLetters {
                // Near the corners of the cap, which are round.
                let cap = (1 - 2 * insets.leading / key.size.width, 1 - 2 * insets.top / key.size.height)
                for (x, y) in [(-0.35, -0.35), (0.35, -0.35), (-0.35, 0.35), (0.35, 0.35)] {
                    let point = place(CGPoint(x: x * cap.0, y: y * cap.1), of: key)
                    XCTAssertTrue(isOnKey(point, in: picture), "\(choice): \(letter) is not drawn at \(point)")
                    let touched = surface.touchedPlace(at: anchor.convert(point, from: window))
                    XCTAssertEqual(touched?.key.letter, letter, "\(choice): \(letter) at \(point)")
                }
            }
        }
    }

    /// On a keyboard as wide as that of a foldable's inner screen held sideways, an arc stays near its edge.
    func testArcs_onAWideKeyboard_stayWithinReach() throws {
        window.frame.size.width = 740
        wait { surface.anchorView?.bounds.width == 740 }
        for choice in [ErgonomicShapeChoice.leftArc, .rightArc] {
            choose(choice)
            _ = try picture("wide-\(choice)")
            XCTAssertEqual(drawnLetters.count, 26, "\(choice)")
            for (letter, key) in drawnLetters {
                let place = place(of: key)
                let distance = choice == .leftArc ? place.x : 740 - place.x
                XCTAssertLessThan(distance, ErgonomicLayout.thumbReach - key.size.width / 2 + 1, "\(choice): \(letter)")
            }
        }
    }

    /// Swipes and taps are read on the straight keyboard: the one that is there without a shape.
    func testShapes_goBackToTheNormalKeyboard() throws {
        for choice in Self.choices {
            choose(choice)
            for (letter, key) in drawnLetters {
                let normal = try XCTUnwrap(normalKeys[letter])
                for (place, expected) in [
                    (key.straight.minX, normal.minX), (key.straight.maxX, normal.maxX),
                    (key.straight.minY, normal.minY), (key.straight.maxY, normal.maxY),
                ] {
                    XCTAssertEqual(place, expected, accuracy: 1, "\(choice): \(letter) \(key.straight) \(normal)")
                }
            }
        }
    }

    func testShapes_spaceBarIsKnownToTheFlick() throws {
        let space = controller.spaceFlickSurface
        wait { space.spaceBarFrames.count == 1 }
        let normal = try XCTUnwrap(space.spaceBarFrames.first)
        let height = try keyboardHeight()
        for choice in Self.choices {
            choose(choice)
            // The fan has one for each hand.
            let count = choice == .fanSplit ? 16 : 8
            wait { space.spaceBarFrames.count == count }
            XCTAssertEqual(space.spaceBarFrames.count, count, "\(choice)")
            let lowest = try XCTUnwrap(space.spaceBarFrames.map(\.maxY).max())
            XCTAssertLessThan(lowest, try normal.maxY + keyboardHeight() - height + 1, "\(choice)")
            let letters = try (key("v").center.y, key("v").size.height)
            XCTAssertGreaterThan(lowest, letters.0 + letters.1, "\(choice): below the letters")
        }
    }

    func testNormalKeyboard_hasNoBentKeys() {
        choose(.smile)
        choose(.normal)
        XCTAssertNil(surface.bend)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: surface.keys.map { ($0.letter, $0.frame) }), normalKeys)
        XCTAssertEqual(session.drawing.form, .straight)
    }

    func testDigits_bendToo() throws {
        choose(.fanSplit)
        controller.state.keyboardContext.keyboardType = .numeric
        wait { surface.keys.isEmpty }
        XCTAssertTrue(surface.keys.isEmpty)
        _ = try picture("digits")
        XCTAssertNotNil(session.drawing.form)
    }

    // MARK: - Fingers on the keys

    func testTaps_onEveryTurnedKey_typeItsLetter() throws {
        for choice in Self.choices {
            choose(choice)
            let letters = drawnLetters
            for (index, (_, key)) in letters.enumerated() {
                // Near a corner, where the next key is close.
                let (x, y) = (index.isMultiple(of: 2) ? 0.35 : -0.35, index.isMultiple(of: 4) ? 0.35 : -0.35)
                try fingers.tap(place(CGPoint(x: x, y: y), of: key))
            }
            assertText(letters.map(\.letter).joined(), "\(choice)")
        }
    }

    /// The keys take the fingers in their new places as soon as the keyboard has its new height, while they are still
    /// drawn on their way.
    func testTaps_whileTheKeysAreOnTheirWay_typeTheirLetters() throws {
        for choice in Self.choices {
            choose(.normal)
            diary.begin("to \(choice)")
            controller.selectErgonomicShape(choice)
            controller.syncSettings()
            wait { surface.bend != nil && areAllLettersDrawn }
            fingers.wait(0.05)
            XCTAssertEqual(session.phase, .settling, "\(choice)")
            for letter in ["g", "p"] {
                diary.note("\(session.phase)")
                try fingers.tap(place(of: key(letter)))
            }
            assertText("gp", "\(choice)")
        }
    }

    func testFirstKeyOfAPage_isTyped() throws {
        for choice in Self.choices {
            choose(choice)
            try assertFirstKeyOfAPageIsTyped("\(choice)")
        }
    }

    /// The pop-up of a pressed key stands upright over it.
    func testPressedKey_hasItsPopUpOverIt() throws {
        for choice in Self.choices {
            choose(choice)
            for letter in ["w", "g", "l"] {
                let key = try key(letter)
                let middle = place(of: key)
                let callout = controller.state.calloutContext
                assertSoon(callout.inputAction, nil)
                fingers.wait(0.2)
                let before = try picture()
                try fingers.down(at: middle)
                wait { callout.inputAction != nil }
                fingers.wait(0.2)
                let after = try picture(letter == "g" ? "\(choice)-pressed" : nil)
                try fingers.up()
                let changes = try XCTUnwrap(after.changes(since: before), "\(choice): \(letter) has no pop-up")
                let scale = 1 / Self.pictureScale
                let popUp = changes.applying(CGAffineTransform(scaleX: scale, y: scale))
                let message = "\(choice): \(letter) at \(middle), changed \(popUp)"
                // At the edge of the screen it gives way to the side.
                if popUp.minX > 1, popUp.maxX < window.bounds.width - 1 {
                    XCTAssertEqual(popUp.midX, middle.x, accuracy: 4, message)
                }
                XCTAssertTrue((popUp.minX ... popUp.maxX).contains(middle.x), message)
                XCTAssertLessThan(popUp.minY, middle.y - key.size.height, message)
                XCTAssertEqual(popUp.maxY, middle.y + key.size.height / 2, accuracy: 8, message)
            }
        }
    }

    func testSwipe_acrossTurnedKeys_writesTheWord() throws {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        for choice in Self.choices {
            choose(choice)
            let word = try "world".map { try place(of: key(String($0))) }
            try fingers.down(at: word[0])
            for point in word.dropFirst() {
                try fingers.slide(to: point, in: 0.16)
            }
            try fingers.up()
            assertText("world ", "\(choice)")
        }
    }

    // MARK: - Both thumbs

    /// The fan with the words of English.
    private func chooseTheFan() {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        choose(.fanSplit)
    }

    func testBothThumbs_writeOneWord() throws {
        chooseTheFan()
        var text = ""
        for (drawn, word) in [
            ("wOrK", "work"), ("sOMetHINg", "something"), ("aNd", "and"), ("Hat", "hat"), ("frOM", "from"),
        ] {
            try drawWithBothThumbs(drawn)
            text += "\(word) "
            assertText(text, drawn)
            // The next one is a word of its own.
            fingers.wait(0.4)
        }
    }

    func testBothThumbs_writeOneWordInTaigi() throws {
        write(in: .tl)
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .tl)))
        choose(.fanSplit)
        try drawWithBothThumbs("gUa")
        assertSoon(controller.actionHandler?.composingManager.rawInput, "gua")
    }

    /// The keyboard hears of both thumbs in one go, once they are through.
    func testBothThumbs_whileTheKeyboardHangs_writeOneWord() throws {
        chooseTheFan()
        for (drawn, text) in [("wOrK", "work "), ("Hat", "work hat ")] {
            try fingers.whileTheKeyboardIsBusy {
                try drawWithBothThumbs(drawn)
            }
            assertText(text, drawn)
            fingers.wait(0.4)
        }
    }

    /// A line follows each thumb, the strip has the word of both, and the document waits for them to lift.
    func testBothThumbsUnderWay_haveTheirLinesAndOneWordOnTheStrip() throws {
        chooseTheFan()
        let preview = try XCTUnwrap(controller.actionHandler).swipeReader.preview
        // Between two keys on the way of each thumb.
        let ways: [(from: Character, to: Character, isRight: Bool)] = [("e", "r", false), ("o", "k", true)]
        let gaps = try ways.map { way in
            let start = try place(of: way.from, isRight: way.isRight)
            let end = try place(of: way.to, isRight: way.isRight)
            return CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        }
        func colors(in picture: RenderedPixels) -> [[UInt8]] {
            gaps.map { gap in
                let (red, green, blue) = picture.rgb(x: Int(gap.x * Self.pictureScale), y: Int(gap.y * Self.pictureScale))
                return [red, green, blue]
            }
        }
        let before = try colors(in: picture())
        try drawWithBothThumbs("wOrK", lifts: false)
        assertSoon(preview.cells.first, "work")
        let underWay = try colors(in: picture("both-thumbs-under-way"))
        XCTAssertNotEqual(underWay[0], before[0], "the line of the left thumb")
        XCTAssertNotEqual(underWay[1], before[1], "the line of the right thumb")
        XCTAssertEqual(proxy.fullDocument, "")
        try fingers.up(1)
        try fingers.up(2)
        assertText("work ")
        assertSoon(preview.cells, [], "the strip has its own words again")
    }

    /// Whoever taps with both thumbs has the next one down before the last one has lifted, and slides a little.
    func testBothThumbs_tappingFast_typeLetterByLetter() throws {
        chooseTheFan()
        let letters = "tHeNwItHrUsH"
        var last: (finger: Int, place: CGPoint)?
        func lift() throws {
            guard let (finger, place) = last else { return }
            try fingers.move(finger, to: CGPoint(x: place.x + 8, y: place.y - 4), then: 0.01)
            try fingers.up(finger, then: 0.03)
        }
        for letter in letters {
            let isRight = letter.isUppercase
            let place = try place(of: Character(letter.lowercased()), isRight: isRight)
            let finger = isRight ? 2 : 1
            try fingers.down(finger, at: place, then: 0.02)
            try lift()
            last = (finger, place)
        }
        try lift()
        assertText(letters.lowercased())
    }

    func testLongPress_onATurnedKey_writesAnAccent() throws {
        write(in: .tl)
        for choice in Self.choices {
            choose(choice)
            try longPress(place(of: key("e")), "\(choice)")
            _ = try picture("\(choice)-accents")
            try liftFromCallout("\(choice)")
            assertSoon(controller.actionHandler?.composingManager.isComposing, true, "\(choice)")
            controller.actionHandler?.composingManager.reset()
        }
    }

    /// The accents stand in an upright row, whichever way the key is turned.
    func testLongPress_onATurnedKey_highlightsTheAccentAboveTheFinger() throws {
        for choice in Self.choices {
            choose(choice)
            for letter in ["a", "e", "o"] {
                let start = try place(of: key(letter))
                try longPress(start, "\(choice): \(letter)")
                try assertCellsFollowTheFinger(at: start.y, "\(choice): \(letter)")
                _ = try picture("\(choice)-last-accent-\(letter)")
                try liftFromCallout("\(choice): \(letter)")
            }
            assertSoon(proxy.fullDocument.count, 3, "\(choice)")
        }
    }

    /// A word for every 22 points across the screen, as on the normal keyboard.
    func testSlideFromTheTurnedBackspace_takesWords() throws {
        for choice in Self.choices {
            choose(choice)
            proxy.insertText("hello you there")
            // At the end of the row of `m`.
            let m = try key("m")
            let row = try XCTUnwrap(surface.bend?.rows.first { $0.contains(m) })
            let start = try place(of: XCTUnwrap(row.last))
            try fingers.down(at: start)
            try fingers.slide(to: CGPoint(x: start.x - 60, y: start.y), in: 0.25)
            assertText("hello ", "\(choice)")
            try fingers.slide(to: CGPoint(x: start.x - 35, y: start.y), in: 0.15)
            assertText("hello you ", "\(choice)")
            try fingers.up()
        }
    }

    /// The fan has a space bar for each hand.
    func testFingerHeldOnEitherSpaceBar_movesTheCaret() throws {
        choose(.fanSplit)
        let space = controller.spaceFlickSurface
        wait { space.spaceBarFrames.count == 16 }
        let bars = try XCTUnwrap(surface.bend?.rows.last).filter { key in
            space.spaceBarFrames.contains { $0.contains(key.center) }
        }
        XCTAssertEqual(bars.count, 2)
        for bar in bars {
            proxy.reset()
            for letter in ["h", "e", "l", "l", "o"] {
                try fingers.tap(place(of: key(letter)))
            }
            assertText("hello")
            try takeHoldOfTheCaret(at: place(of: bar))
            let end = inWindow(CGPoint(x: bar.center.x - 60, y: bar.center.y))
            try fingers.slide(to: end, in: 0.4)
            try fingers.up()
            XCTAssertEqual(proxy.fullDocument, "hello")
            XCTAssertFalse((proxy.documentContextAfterInput ?? "").isEmpty, "the caret went back")
        }
    }

    // MARK: - Beside the split keyboard and one-handed mode

    /// A shape takes the place of a split: none is offered beside it.
    func testSplit_isNotOfferedBesideAShape() throws {
        func isOffered() -> Bool {
            controller.resolveSplitKeyboardState().canOfferSplit
        }
        try XCTSkipUnless(isOffered(), "the screen is too narrow for a split")
        for choice in Self.choices + [.auto] {
            choose(choice)
            XCTAssertFalse(isOffered(), "\(choice)")
        }
        choose(.normal)
        XCTAssertTrue(isOffered())
    }

    /// Where the panel beside the keys of an arc has its button, in the window: the arrow above its middle, and below it
    /// the one for the whole width.
    private func panelButton(isArrow: Bool) throws -> CGPoint {
        let keys = try XCTUnwrap(surface.bend?.rows).joined().map(\.straight).reduce(CGRect.null) { $0.union($1) }
        let width = try XCTUnwrap(surface.anchorView).bounds.width
        return inWindow(CGPoint(
            x: width * (SharedSettings.shared.oneHandedMode == .left ? 0.9 : 0.1),
            y: keys.midY + (isArrow ? -36 : 36),
        ))
    }

    /// The button of the toolbar goes on hiding the keyboard, where it did.
    func testArrowBesideAnArc_takesTheArcToTheOtherHand() throws {
        let settings = SharedSettings.shared
        settings.keyboardToolbarAction = .dismiss
        for (choice, hand) in [(ErgonomicShapeChoice.rightArc, OneHandedMode.left), (.leftArc, .right)] {
            choose(choice)
            try fingers.tap(panelButton(isArrow: true))
            wait { settings.oneHandedMode == hand }
            XCTAssertEqual(settings.oneHandedMode, hand)
            XCTAssertEqual(settings.ergonomicLayoutMode, .oneHandArc)
            XCTAssertEqual(settings.keyboardToolbarAction, .dismiss)
        }
    }

    /// The GoodTaigi grid does not bend, but docks to the arc's hand.
    func testWholeWidth_overTheGoodTaigiGridToo_endsTheArc() throws {
        let settings = SharedSettings.shared
        for isGrid in [false, true] {
            for choice in [ErgonomicShapeChoice.leftArc, .rightArc] {
                write(in: .english)
                choose(choice)
                let button = try panelButton(isArrow: false)
                if isGrid {
                    let height = try keyboardHeight()
                    settings.selectGoodTaigi(.tl)
                    write(in: .tl)
                    wait { surface.keys.isEmpty }
                    XCTAssertTrue(surface.keys.isEmpty, "the grid is there")
                    XCTAssertEqual(try keyboardHeight(), height, accuracy: 0.5, "the grid is as high as the arc")
                }
                _ = try picture("\(choice)-panel\(isGrid ? "-grid" : "")")
                try fingers.tap(button)
                wait { settings.oneHandedMode == .off }
                XCTAssertEqual(settings.ergonomicLayoutMode, .off, "\(choice)")
                XCTAssertEqual(settings.oneHandedMode, .off, "\(choice)")
            }
        }
    }

    // MARK: - Slides from Shift and the page keys

    /// From Shift to a letter, from `123` to a mark, and Shift held for two letters.
    func testSlides_overTurnedKeys_typeWhatTheyEndOn() throws {
        for choice in Self.choices {
            choose(choice)
            try fingers.down(at: place(of: .shift(.lowercased)))
            try fingers.slide(to: place(of: key("g")), in: 0.25)
            try fingers.up()
            try fingers.down(at: place(of: .keyboardType(.numeric)))
            try fingers.slide(to: place(of: .character("#")), in: 0.25)
            try fingers.up()

            try fingers.down(1, at: place(of: .shift(.lowercased)))
            for letter in ["h", "i"] {
                try fingers.down(2, at: place(of: key(letter)))
                try fingers.up(2)
            }
            try fingers.up(1)
            try fingers.tap(place(of: key("g")))
            assertText("G#HIg", "\(choice)")
        }
    }

    /// A slide looks its key up where `KeyTouchSurface.map` has the keys. A finger that comes down there is on the same key.
    func testKeys_areWhereASlideLooksForThem() throws {
        for choice in [ErgonomicShapeChoice.normal] + Self.choices {
            choose(choice)
            try turn(to: .symbolic, with: "€")
            var marks = ""
            for (index, key) in surface.map.keys.enumerated() {
                guard case let .character(mark) = key.action else { continue }
                marks += mark
                // Near one of its four corners, where the next key is close.
                let (x, y) = (index.isMultiple(of: 2) ? 0.35 : -0.35, (index / 2).isMultiple(of: 2) ? 0.35 : -0.35)
                try fingers.tap(place(CGPoint(x: x, y: y), of: key.shape))
            }
            assertText(marks, "\(choice)")
            controller.state.keyboardContext.keyboardType = .alphabetic
        }
    }

    func testKeyUnderASlide_looksPressed() throws {
        for choice in Self.choices {
            choose(choice)
            try assertKeyLooksPressed(.character("g"), underASlideFrom: .shift(.lowercased))
        }
    }

    // MARK: - Two fingers that shape the keys

    /// The middles of the keys of the normal keyboard that type `letters`.
    private func places(of letters: String = "dj") throws -> [CGPoint] {
        try letters.map { letter in
            let frame = try XCTUnwrap(surface.keys.first { $0.letter == String(letter) }).frame
            return inWindow(CGPoint(x: frame.midX, y: frame.midY))
        }
    }

    /// Two fingers come down on the first two of `places` and stay until they have the keys.
    private func takeHoldOfTheKeys(at places: [CGPoint]) throws {
        try fingers.down(1, at: places[0])
        try fingers.down(2, at: places[1], then: 0.01)
        assertSoon(session.phase, .held)
    }

    func testTwoFingers_bowTheNormalKeyboard() throws {
        let places = try places()
        try takeHoldOfTheKeys(at: places)
        XCTAssertEqual(session.drawing.badge, "Normal")

        for step in 1 ... 10 {
            for (finger, place) in zip([1, 2], places) {
                try fingers.move(finger, to: CGPoint(x: place.x, y: place.y - 8 * CGFloat(step)))
            }
        }
        assertSoon(session.drawing.badge, "Smile")
        XCTAssertTrue(surface.isPanelOpen, "nobody swipes meanwhile")
        _ = try picture("held")

        try fingers.up(1)
        try fingers.up(2)
        assertSoon(SharedSettings.shared.ergonomicLayoutMode, .smile)
        XCTAssertGreaterThan(SharedSettings.shared.ergonomicSmileCurvature, 0)
        wait { session.phase == .still && surface.bend != nil }
        XCTAssertEqual(session.phase, .still)
        XCTAssertEqual(session.drawing.form, controller.resolveErgonomicForm())
        XCTAssertEqual(surface.bend?.rows.isEmpty, false)
        XCTAssertFalse(surface.isPanelOpen)
        XCTAssertEqual(proxy.fullDocument, "", "neither letter is typed")
    }

    /// However slow this Mac is, the fingers are not (`ShapingPair.slowTypingLimit`).
    private func stopTheClock() throws {
        let handler = try XCTUnwrap(controller.actionHandler)
        let time = handler.uptime()
        handler.uptime = { time }
    }

    /// Whoever types slowly has both fingers down for long enough to take hold of the keys.
    func testTwoFingers_slowOnTheirLetters_typeThem() throws {
        try stopTheClock()
        try takeHoldOfTheKeys(at: places())
        try fingers.up(1)
        assertText("dj")
        try fingers.up(2, then: 0.2)
        XCTAssertEqual(proxy.fullDocument, "dj")
        XCTAssertEqual(SharedSettings.shared.ergonomicLayoutMode, .off)
    }

    func testTwoFingers_slowWithAThirdOneAfterThem_typeAllThree() throws {
        try stopTheClock()
        let places = try places(of: "djk")
        try takeHoldOfTheKeys(at: places)
        try fingers.down(3, at: places[2])
        for finger in 1 ... 3 {
            try fingers.up(finger)
        }
        assertText("djk")
        XCTAssertEqual(SharedSettings.shared.ergonomicLayoutMode, .off)
    }

    /// Both thumbs are on D and J in fast typing too, one after the other.
    func testTwoFingers_thatOnlyOverlap_typeTheirLetters() throws {
        let places = try places()
        for _ in 0 ..< 3 {
            try fingers.down(1, at: places[0])
            try fingers.down(2, at: places[1])
            try fingers.up(1)
            try fingers.up(2)
        }
        assertText("djdjdj")
        XCTAssertEqual(session.phase, .still)
        XCTAssertEqual(SharedSettings.shared.ergonomicLayoutMode, .off)
    }
}
