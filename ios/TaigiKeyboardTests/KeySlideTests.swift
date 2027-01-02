import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// A finger that slides from Shift or a page key, and Shift held: what its lift types and what becomes of the keyboard,
/// by where the keys are.
final class KeySlideTests: XCTestCase {
    /// The two lowest rows of a keyboard 400 points wide, with the top of the page 100 points above them: `a` and `s`
    /// there, from left to right 40 wide, and the room beside them.
    private static let letters = KeyMap(keys: [
        key(.characterMargin("a"), x: 0, y: 0, width: 20),
        key(.character("a"), x: 20, y: 0, width: 40),
        key(.character("s"), x: 60, y: 0, width: 40),
        key(.shift(.uppercased), x: 0, y: 50, width: 60),
        key(.character("z"), x: 60, y: 50, width: 40),
        key(.character("x"), x: 100, y: 50, width: 40),
        key(.backspace, x: 340, y: 50, width: 60),
        key(.keyboardType(.numeric), x: 0, y: 100, width: 50),
        key(.keyboardType(.emojis), x: 50, y: 100, width: 50),
        key(.space, x: 100, y: 100, width: 200),
        key(.primary(.return), x: 300, y: 100, width: 100),
    ])

    /// The same places on the page that `123` opens.
    private static let marks = KeyMap(keys: [
        key(.character("-"), x: 0, y: 0, width: 40),
        key(.character("/"), x: 40, y: 0, width: 40),
        key(.keyboardType(.symbolic), x: 0, y: 50, width: 60),
        key(.character("."), x: 60, y: 50, width: 70),
        key(.character("?"), x: 130, y: 50, width: 70),
        key(.keyboardType(.alphabetic), x: 0, y: 100, width: 50),
        key(.keyboardType(.emojis), x: 50, y: 100, width: 50),
        key(.space, x: 100, y: 100, width: 200),
        key(.primary(.return), x: 300, y: 100, width: 100),
    ])

    private static func key(_ action: KeyboardAction, x: CGFloat, y: CGFloat, width: CGFloat) -> KeyMap.Key {
        KeyMap.Key(action: action, shape: KeyShape(CGRect(x: x, y: y, width: width, height: 50)))
    }

    private func start(_ action: KeyboardAction, on map: KeyMap) throws -> KeyMap.Key {
        try XCTUnwrap(map.keys.first { $0.action == action })
    }

    private func slide(
        on action: KeyboardAction,
        keyboardCase: Keyboard.KeyboardCase = .lowercased,
        page: Keyboard.KeyboardType = .alphabetic,
    ) throws -> KeySlide {
        try XCTUnwrap(KeySlide(on: action, keyboardCase: keyboardCase, page: page))
    }

    /// The end of a slide from Shift that goes through `points`.
    private func endOfSlideFromShift(through points: [CGPoint]) throws -> KeySlide.End {
        var slide = try slide(on: .shift(.lowercased))
        for point in points {
            try slide.move(to: point, from: start(.shift(.uppercased), on: Self.letters), on: Self.letters)
        }
        return end(of: &slide)
    }

    /// What the lift makes of it while no other finger types.
    private func end(of slide: inout KeySlide) -> KeySlide.End {
        XCTAssertTrue(slide.lift(isTextPending: false))
        return slide.end
    }

    /// The end of a slide from `123`, whose page opens before the first move.
    private func endOfSlideFromNumeric(through points: [CGPoint]) throws -> KeySlide.End {
        var slide = try slide(on: .keyboardType(.numeric))
        for point in points {
            try slide.move(to: point, from: start(.keyboardType(.numeric), on: Self.letters), on: Self.marks)
        }
        return end(of: &slide)
    }

    // MARK: - Where the finger lifts

    func testShift_toALetter_typesIt() throws {
        XCTAssertEqual(
            try endOfSlideFromShift(through: [CGPoint(x: 70, y: 75), CGPoint(x: 80, y: 75)]),
            .back(typing: .character("z")),
        )
        XCTAssertEqual(
            try endOfSlideFromShift(through: [CGPoint(x: 35, y: 30)]),
            .back(typing: .character("a")),
        )
        XCTAssertEqual(
            try endOfSlideFromShift(through: [CGPoint(x: 80, y: 75), CGPoint(x: 120, y: 75)]),
            .back(typing: .character("x")),
            "only the last key counts",
        )
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 150, y: 125)]), .back(typing: .space))
    }

    func testShift_liftedWhereNothingIsTyped_isATap() throws {
        let letter = CGPoint(x: 80, y: 75)
        for (place, point) in [
            ("on Shift again", CGPoint(x: 30, y: 75)),
            ("on Backspace", CGPoint(x: 370, y: 75)),
            ("on 123", CGPoint(x: 25, y: 125)),
            ("on Return", CGPoint(x: 350, y: 125)),
            ("in a gap of the row", CGPoint(x: 240, y: 75)),
            ("above the keys", CGPoint(x: 80, y: -40)),
            ("below the keys", CGPoint(x: 150, y: 190)),
        ] {
            XCTAssertEqual(try endOfSlideFromShift(through: [point]), .tap, place)
            XCTAssertEqual(try endOfSlideFromShift(through: [letter, point]), .tap, "\(place), by way of z")
        }
        XCTAssertEqual(try endOfSlideFromShift(through: []), .tap)
    }

    /// The last key of a row goes on for 12 points, as do the keys at the edges.
    func testShift_liftedJustBesideAKey_typesIt() throws {
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 151, y: 75)]), .back(typing: .character("x")))
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 153, y: 75)]), .tap)
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 80, y: -11)]), .back(typing: .character("s")))
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 80, y: -13)]), .tap)
    }

    func testShift_inTheRoomBesideAShortRow_typesTheLetterNextToIt() throws {
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 8, y: 25)]), .back(typing: .character("a")))
    }

    /// A thumb that taps Shift rolls over its edge at 60. What the finger is on counts once it has gone farther.
    func testShift_fingerThatOnlyWanders_isATap() throws {
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 69, y: 75)]), .tap)
        XCTAssertEqual(try endOfSlideFromShift(through: [CGPoint(x: 71, y: 75)]), .back(typing: .character("z")))
        XCTAssertEqual(
            try endOfSlideFromShift(through: [CGPoint(x: 90, y: 75), CGPoint(x: 65, y: 75)]),
            .back(typing: .character("z")),
            "it has left Shift, and lifts on z",
        )
    }

    // MARK: - The page that opens

    func testNumeric_toAMark_typesItAndKnowsThePageBefore() throws {
        XCTAssertEqual(
            try endOfSlideFromNumeric(through: [CGPoint(x: 30, y: 75), CGPoint(x: 160, y: 75)]),
            .back(typing: .character("?")),
        )
        XCTAssertEqual(try slide(on: .keyboardType(.numeric)).before, .page(.alphabetic))
        XCTAssertEqual(try slide(on: .keyboardType(.alphabetic), page: .symbolic).before, .page(.symbolic))
        XCTAssertEqual(
            try slide(on: .shift(.lowercased), keyboardCase: .capsLocked).before,
            .keyboardCase(.capsLocked),
        )
    }

    func testNumeric_liftedWhereNothingIsTyped_isATap() throws {
        for point in [CGPoint(x: 20, y: 120), CGPoint(x: 75, y: 125), CGPoint(x: 30, y: 75), CGPoint(x: 240, y: 60)] {
            XCTAssertEqual(try endOfSlideFromNumeric(through: [point]), .tap, "\(point)")
            XCTAssertEqual(
                try endOfSlideFromNumeric(through: [CGPoint(x: 160, y: 75), point]), .tap, "\(point), by way of ?",
            )
        }
    }

    /// The keys of the letters are still there when the finger moves for the first time: it types none of them.
    func testNumeric_beforeItsPageIsThere_isOnNoKey() throws {
        let numeric = try start(.keyboardType(.numeric), on: Self.letters)
        var slide = try slide(on: .keyboardType(.numeric))
        slide.move(to: CGPoint(x: 80, y: 75), from: numeric, on: Self.letters)
        XCTAssertNil(slide.target)
        slide.move(to: CGPoint(x: 80, y: 75), from: numeric, on: Self.marks)
        XCTAssertEqual(slide.target?.action, .character("."))
        XCTAssertEqual(end(of: &slide), .back(typing: .character(".")))
    }

    func testOtherKeys_startNoSlide() {
        for action in [
            KeyboardAction.character("a"), .characterMargin("a"), .space, .backspace, .primary(.return),
            .keyboardType(.emojis), .goodTaigi, .goodTaigiEnglish, .custom(named: "translate"),
        ] {
            XCTAssertFalse(KeySlide.starts(on: action), "\(action)")
        }
        for action in [
            KeyboardAction.shift(.lowercased), .shift(.uppercased), .shift(.capsLocked),
            .keyboardType(.numeric), .keyboardType(.symbolic), .keyboardType(.alphabetic),
        ] {
            XCTAssertTrue(KeySlide.starts(on: action), "\(action)")
        }
    }

    // MARK: - Another finger

    func testShift_somethingTypedMeanwhile_goesOffWithTheLift() throws {
        for action in [KeyboardAction.character("h"), .character("1"), .space] {
            var slide = try slide(on: .shift(.lowercased))
            XCTAssertFalse(slide.press(action))
            slide.noteText()
            XCTAssertEqual(end(of: &slide), .back(typing: nil), "\(action)")
        }
    }

    /// Shift, then a letter that is down before Shift is up: for a fast typist that is a tap on both.
    func testShift_letterDownButNotTyped_staysATap() throws {
        var slide = try slide(on: .shift(.lowercased))
        XCTAssertFalse(slide.press(.character("h")))
        XCTAssertTrue(slide.lift(isTextPending: true))
        XCTAssertEqual(slide.end, .tap)
    }

    /// The thumb that holds Shift may move: it types nothing.
    func testShift_held_slidesNoMore() throws {
        var slide = try slide(on: .shift(.lowercased))
        XCTAssertFalse(slide.press(.character("h")))
        try slide.move(to: CGPoint(x: 80, y: 75), from: start(.shift(.uppercased), on: Self.letters), on: Self.letters)
        XCTAssertNil(slide.target)
        XCTAssertEqual(end(of: &slide), .tap)
    }

    /// `h`, `i` with Shift held, which lifts before `i` does: that one is a capital too, the next letter is not.
    func testShift_heldAndLiftedBeforeALetter_waitsForIt() throws {
        var slide = try slide(on: .shift(.lowercased))
        XCTAssertFalse(slide.press(.character("h")))
        XCTAssertFalse(slide.press(.character("i")))
        slide.noteText()
        XCTAssertFalse(slide.lift(isTextPending: true))
        XCTAssertTrue(slide.isLifted)

        var another = slide
        XCTAssertTrue(another.press(.character("j")))
        XCTAssertEqual(another.end, .back(typing: nil))

        slide.noteText()
        XCTAssertEqual(end(of: &slide), .back(typing: nil))
    }

    /// Return, Backspace and 文/A type no letter.
    func testShift_anotherFingerOnAKeyThatTypesNothing_mayStillSlide() throws {
        for action in [KeyboardAction.primary(.return), .backspace, .custom(named: "translate"), .keyboardType(.emojis)] {
            var slide = try slide(on: .shift(.lowercased))
            XCTAssertFalse(slide.press(action))
            try slide.move(to: CGPoint(x: 80, y: 75), from: start(.shift(.uppercased), on: Self.letters), on: Self.letters)
            XCTAssertEqual(end(of: &slide), .back(typing: .character("z")), "\(action)")
        }
    }

    func testSlide_anotherFinger_typesTheKeyItIsOnFirst() throws {
        var slide = try slide(on: .shift(.lowercased))
        try slide.move(to: CGPoint(x: 80, y: 75), from: start(.shift(.uppercased), on: Self.letters), on: Self.letters)
        XCTAssertTrue(slide.press(.character("h")))
        XCTAssertEqual(slide.end, .back(typing: .character("z")))

        slide = try self.slide(on: .keyboardType(.numeric))
        try slide.move(to: CGPoint(x: 80, y: 75), from: start(.keyboardType(.numeric), on: Self.letters), on: Self.marks)
        XCTAssertTrue(slide.press(.primary(.return)))
        XCTAssertEqual(slide.end, .back(typing: .character(".")))
    }

    /// `123` held while another finger types marks: the page stays open, as after a tap.
    func testNumeric_anotherFingerTypes_staysATap() throws {
        var slide = try slide(on: .keyboardType(.numeric))
        XCTAssertFalse(slide.press(.character("?")))
        slide.noteText()
        XCTAssertTrue(slide.lift(isTextPending: true))
        XCTAssertEqual(slide.end, .tap)
    }

    /// One finger slides at a time: the key it went down on is done with, as if it had lifted.
    func testSlide_anotherKeyThatSlidesStartOn_endsIt() throws {
        var slide = try slide(on: .shift(.lowercased))
        XCTAssertTrue(slide.press(.keyboardType(.numeric)))
        XCTAssertEqual(slide.end, .tap)
        XCTAssertFalse(slide.press(.character("h")))
        slide.noteText()
        XCTAssertTrue(slide.press(.keyboardType(.numeric)))
        XCTAssertEqual(slide.end, .back(typing: nil))
    }

    // MARK: - Turned keys

    /// The corner of a fan: keys turned more and more, and one of them drawn twice.
    func testTurnedKeys_eachIsFoundAtItsOwnPlace() {
        let names = ["q", "w", "e", "r", "r"]
        let map = KeyMap(keys: names.enumerated().map { index, name in
            let shape = KeyShape(
                center: CGPoint(x: 40 + 70 * CGFloat(index), y: 200 - 30 * CGFloat(index)),
                size: CGSize(width: 36, height: 46),
                angle: 0.15 * CGFloat(index + 1),
            )
            return KeyMap.Key(action: .character(name), shape: shape)
        })
        for key in map.keys {
            let (cosine, sine) = (cos(key.shape.angle), sin(key.shape.angle))
            /// The point that is `across` and `down` from the middle of the key, along its own sides.
            func point(_ across: CGFloat, _ down: CGFloat) -> CGPoint {
                CGPoint(
                    x: key.shape.center.x + across * cosine - down * sine,
                    y: key.shape.center.y + across * sine + down * cosine,
                )
            }
            for (across, down) in [(0, 0), (17, 22), (-17, 22), (17, -22), (-17, -22), (29, 0), (0, -34)] {
                XCTAssertEqual(map.key(at: point(CGFloat(across), CGFloat(down))), key, "\(across) \(down)")
            }
            for (across, down) in [(31, 0), (0, -36), (0, 36)] {
                XCTAssertNil(map.key(at: point(CGFloat(across), CGFloat(down))), "\(key.action) \(across) \(down)")
            }
        }
    }
}
