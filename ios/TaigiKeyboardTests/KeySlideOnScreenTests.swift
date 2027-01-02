import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Real fingers that slide from Shift or a page key to another key, one that holds Shift, and the page that the keyboard
/// goes back to by itself. On turned keys: `ErgonomicKeyboardOnScreenTests`.
@MainActor
final class KeySlideOnScreenTests: KeyboardOnScreenTestCase {
    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    private func tap(_ keys: KeyboardAction...) throws {
        for key in keys {
            try fingers.tap(place(of: key))
        }
    }

    /// Comes down on `start`, goes from there to one of `keys` after the other, and lifts on the last.
    private func slide(from start: KeyboardAction, to keys: KeyboardAction...) throws {
        try fingers.down(at: place(of: start))
        for key in keys {
            try fingers.slide(to: place(of: key), in: 0.2)
        }
        try fingers.up()
    }

    /// KeyboardKit locks the capitals for the second of two taps on Shift within half a second.
    private func waitOutDoubleTap() {
        fingers.wait(0.6)
    }

    // MARK: - A slide

    /// `z` is next to Shift, where KeyboardKit still has the lift for one on Shift. `g` and `p` are far off.
    func testSlideFromShift_typesACapital() throws {
        for letter in ["z", "g", "p"] {
            try slide(from: .shift(.lowercased), to: .character(letter))
            try tap(.character(letter))
        }
        XCTAssertEqual(proxy.fullDocument, "ZzGgPp")
    }

    func testSlideFromPageKey_typesAMark_andTheLettersAreBack() throws {
        for mode in InputMode.allCases {
            write(in: mode)
            proxy.reset()
            try slide(from: .keyboardType(.numeric), to: .character("$"), .character("#"))
            XCTAssertEqual(context.keyboardType, .alphabetic, "\(mode)")
            try slide(from: .keyboardType(.numeric), to: .character("#"))
            XCTAssertEqual(proxy.fullDocument, "##", "\(mode)")
        }
    }

    func testSlideFromPageKey_goesBackToThePageItCameFrom() throws {
        try tap(.keyboardType(.numeric))
        try slide(from: .keyboardType(.symbolic), to: .character("€"))
        try tap(.character("#"))
        try slide(from: .keyboardType(.alphabetic), to: .character("g"))
        try tap(.character("#"))
        XCTAssertEqual(proxy.fullDocument, "€#g#")
        XCTAssertEqual(context.keyboardType, .numeric)
    }

    func testSlide_liftedWhereItBeganOrOffTheKeys_isATap() throws {
        let anchor = try XCTUnwrap(surface.anchorView)
        // On the strip over the keys.
        let strip = CGPoint(x: anchor.bounds.midX, y: 10)
        XCTAssertNil(surface.map.key(at: strip))
        for end in try [place(of: .keyboardType(.numeric)), anchor.convert(strip, to: window)] {
            try fingers.down(at: place(of: .keyboardType(.numeric)))
            try fingers.slide(to: place(of: .character("?")), in: 0.2)
            try fingers.slide(to: end, in: 0.2)
            try fingers.up()
            XCTAssertEqual(context.keyboardType, .numeric, "\(end)")
            try tap(.keyboardType(.alphabetic))
        }
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSlides_onAKeyboardForOneHand() throws {
        for hand in [OneHandedMode.left, .right] {
            let keys = surface.keys
            SharedSettings.shared.oneHandedMode = hand
            controller.syncSettings()
            context.notifyDisplayChange()
            wait { surface.keys.count == 26 && surface.keys != keys }
            XCTAssertNotEqual(surface.keys, keys, "\(hand)")
            fingers.wait(0.2)
            proxy.reset()
            try slide(from: .shift(.lowercased), to: .character("g"))
            try slide(from: .keyboardType(.numeric), to: .character("#"))
            try tap(.character("g"))
            XCTAssertEqual(proxy.fullDocument, "G#g", "\(hand)")
        }
    }

    // MARK: - What it looks like

    func testLetterUnderASlide_looksPressed() throws {
        try assertKeyLooksPressed(.character("g"), underASlideFrom: .shift(.lowercased))
    }

    func testMarkUnderASlide_looksPressed() throws {
        try assertKeyLooksPressed(.character("?"), underASlideFrom: .keyboardType(.numeric))
    }

    /// It has no pop-up, only its colour.
    func testSpaceBarUnderASlide_looksPressed() throws {
        try assertKeyLooksPressed(.space, underASlideFrom: .keyboardType(.numeric))
    }

    // MARK: - Shift

    func testShiftHeld_typesCapitals() throws {
        try fingers.down(1, at: place(of: .shift(.lowercased)))
        for letter in ["h", "i"] {
            try fingers.down(2, at: place(of: .character(letter)))
            try fingers.up(2)
        }
        try fingers.up(1)
        try tap(.character("j"))
        XCTAssertEqual(proxy.fullDocument, "HIj")
    }

    /// Capitals come when Shift goes down. What a tap and a double tap make of that is KeyboardKit's.
    func testShiftTapped_isForOneLetter_andTappedTwiceForAll() throws {
        let shift = try place(of: .shift(.lowercased))
        waitOutDoubleTap()
        try fingers.tap(shift)
        try tap(.character("a"), .character("b"))
        XCTAssertEqual(proxy.fullDocument, "Ab")

        waitOutDoubleTap()
        try fingers.tap(shift)
        try fingers.tap(shift)
        XCTAssertEqual(context.keyboardCase, .capsLocked)
        try tap(.character("c"), .character("d"))
        XCTAssertEqual(proxy.fullDocument, "AbCD")

        waitOutDoubleTap()
        try fingers.tap(shift)
        XCTAssertEqual(context.keyboardCase, .lowercased)
    }

    func testShiftTapped_behindTheMarks_isForTheNextLetter() throws {
        waitOutDoubleTap()
        try tap(.keyboardType(.numeric), .keyboardType(.alphabetic), .shift(.lowercased), .character("a"))
        XCTAssertEqual(proxy.fullDocument, "A")
    }

    // MARK: - Back to the letters

    func testSpaceBehindAMark_bringsTheLetters() throws {
        try tap(.keyboardType(.numeric), .character("?"), .space, .character("g"))
        XCTAssertEqual(proxy.fullDocument, "? g")
        XCTAssertEqual(context.keyboardType, .alphabetic)
    }

    func testApostrophe_bringsTheLetters() throws {
        try tap(.character("i"), .keyboardType(.numeric), .character("'"), .character("m"))
        XCTAssertEqual(proxy.fullDocument, "i'm")
    }
}
