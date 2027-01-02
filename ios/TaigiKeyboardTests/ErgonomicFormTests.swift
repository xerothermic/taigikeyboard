import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts: how the keys stand, at rest and while two fingers have them.
final class ErgonomicFormTests: XCTestCase {
    private typealias Layout = ErgonomicLayout
    private typealias Key = ErgonomicLayout.Key

    private let size = CGSize(width: 466, height: 260)
    private let rows: [[Key]] = {
        func letters(_ keys: String) -> [Key] {
            keys.map { Key(id: String($0), width: .letters(1)) }
        }
        return [
            letters("qwertyuiop"),
            [Key(id: "before a", width: .room)] + letters("asdfghjkl") + [Key(id: "after l", width: .room)],
            [Key(id: "shift", width: .fraction(0.13))] + letters("zxcvbnm") + [Key(id: "backspace", width: .fraction(0.13))],
            [Key(id: "123", width: .fraction(0.13)), Key(id: "space", width: .flexible), Key(id: "return", width: .fraction(0.15))],
        ]
    }()

    private let forms: [ErgonomicForm] = [
        .straight,
        .at(.smile, side: .right, curvature: 1),
        .at(.smile, side: .right, curvature: 2.5),
        .at(.fanSplit, side: .right, curvature: 1),
        .at(.oneHandArc, side: .left, curvature: 1),
        .at(.oneHandArc, side: .right, curvature: 1),
    ]

    // MARK: - At rest

    func testForm_whatAShapeDoesNotGoByMakesNoOtherForm() {
        XCTAssertEqual(ErgonomicForm.at(.flat, side: .left, curvature: 2), .straight)
        XCTAssertEqual(ErgonomicForm.at(.smile, side: .left, curvature: 2), .at(.smile, side: .right, curvature: 2))
        XCTAssertEqual(ErgonomicForm.at(.oneHandArc, side: .left, curvature: 2), .at(.oneHandArc, side: .left, curvature: 1))
        XCTAssertNotEqual(ErgonomicForm.at(.smile, side: .right, curvature: 2), .at(.smile, side: .right, curvature: 1))
        XCTAssertNotEqual(ErgonomicForm.at(.oneHandArc, side: .left, curvature: 1), .at(.oneHandArc, side: .right, curvature: 1))
    }

    func testForm_onlyAnArcHasAHand() {
        XCTAssertEqual(forms.map(\.arcSide), [nil, nil, nil, nil, .left, .right])
        XCTAssertEqual(forms.map(\.shape), [.flat, .smile, .smile, .fanSplit, .oneHandArc, .oneHandArc])
    }

    func testForm_atRest_keysStandInTheShape() {
        XCTAssertEqual(
            ErgonomicForm.at(.smile, side: .right, curvature: 2).placements(of: rows, in: size),
            Layout.layout(rows: rows, size: size, shape: .smile, smileCurvature: 2).placements,
        )
        XCTAssertEqual(
            ErgonomicForm.at(.oneHandArc, side: .left, curvature: 1).placements(of: rows, in: size),
            Layout.layout(rows: rows, size: size, shape: .oneHandArc, dockSide: .left).placements,
        )
    }

    func testForm_onlyAnArcMakesTheKeyboardHigher() {
        let room = ErgonomicRoom(straightHeight: 188, arcHeight: 246, arcReach: .infinity)
        XCTAssertEqual(forms.map { $0.height(in: room) }, [188, 188, 188, 188, 246, 246])
        // While two fingers hold the keys, the keyboard stays as high as it was.
        let held = forms.map { ErgonomicForm.shaping(from: $0.source, ErgonomicShapeGesture.start($0.source)) }
        XCTAssertEqual(held.map { $0.height(in: room) }, [188, 188, 188, 188, 246, 246])
    }

    /// An arc within a thumb's reach is there in every form that comes from it or leads to it.
    func testForm_keepsAnArcWithinReach() {
        let size = CGSize(width: 740, height: 235)
        for side in [ErgonomicLayout.DockSide.left, .right] {
            let arc = ErgonomicForm.at(.oneHandArc, side: side, curvature: 0)
            let held = ErgonomicForm.shaping(from: arc.source, ErgonomicShapeGesture.start(arc.source))
            let brought = ErgonomicForm.shaping(
                from: ErgonomicForm.straight.source,
                ErgonomicShapeGesture.Preview(curve: 0, fan: 0, arc: side, arcFraction: 1),
            )
            for form in [arc, held, brought] {
                let keys = Layout.boundingBox(of: form.placements(of: rows, in: size, arcReach: 245))
                XCTAssertLessThanOrEqual(keys.width, 245, "\(form)")
            }
        }
    }

    // MARK: - Held

    /// Two fingers that take hold of the keys and have not moved yet: every key stays where it is.
    func testForm_takenHoldOf_noKeyMoves() throws {
        for form in forms {
            let held = ErgonomicForm.shaping(from: form.source, ErgonomicShapeGesture.start(form.source))
            XCTAssertNil(held.shape)
            XCTAssertNil(held.arcSide)
            XCTAssertEqual(held.source, form.source)
            let atRest = Dictionary(uniqueKeysWithValues: form.placements(of: rows, in: size).map { ($0.id, $0) })
            for key in held.placements(of: rows, in: size) {
                let before = try XCTUnwrap(atRest[key.id], "\(form): \(key.id)")
                XCTAssertEqual(key.center.x, before.center.x, accuracy: 0.01, "\(form): \(key.id)")
                XCTAssertEqual(key.center.y, before.center.y, accuracy: 0.01, "\(form): \(key.id)")
                XCTAssertEqual(key.angle, before.angle, accuracy: 0.001, "\(form): \(key.id)")
                XCTAssertEqual(key.size.width, before.size.width, accuracy: 0.01, "\(form): \(key.id)")
                XCTAssertEqual(key.size.height, before.size.height, accuracy: 0.01, "\(form): \(key.id)")
            }
        }
    }

    // MARK: - The space bar's slices

    func testSlices_coverTheTurnedKeyAndLittleElse() throws {
        for form in forms {
            for key in form.placements(of: rows, in: size) where key.keyID == "space" {
                let slices = Layout.slices(of: key)
                let (cosine, sine) = (cos(key.angle), sin(key.angle))
                for xShare in stride(from: -0.5, through: 0.5, by: 0.05) {
                    for yShare in stride(from: -0.5, through: 0.5, by: 0.25) {
                        // A hair inside: a rectangle does not contain its far edges.
                        let (x, y) = (xShare * key.size.width * 0.999, yShare * key.size.height * 0.999)
                        let point = CGPoint(
                            x: key.center.x + x * cosine - y * sine,
                            y: key.center.y + x * sine + y * cosine,
                        )
                        XCTAssertTrue(slices.contains { $0.contains(point) }, "\(form): \(point)")
                    }
                }
                // How far the corners of the slices are off the key.
                let farthest = slices.flatMap { slice in
                    [slice.minX, slice.maxX].flatMap { x in [slice.minY, slice.maxY].map { CGPoint(x: x, y: $0) } }
                }.map { corner -> CGFloat in
                    let (dx, dy) = (corner.x - key.center.x, corner.y - key.center.y)
                    let (x, y) = (dx * cosine + dy * sine, dy * cosine - dx * sine)
                    return max(abs(x) - key.size.width / 2, abs(y) - key.size.height / 2)
                }.max()
                XCTAssertLessThan(try XCTUnwrap(farthest), key.size.height / 4, "\(form)")
            }
        }
    }
}
