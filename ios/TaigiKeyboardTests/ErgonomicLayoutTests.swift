import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layout experiment (iOS only, not for upstream): the geometry of `ErgonomicLayout` on
/// a Tâi-lô-like letter page at the widths of a small iPhone (375 pt), the outer (466 pt) and
/// inner (626 pt) screens of a book-style foldable in portrait and the inner screen in landscape
/// (890 pt): every key inside the key area, no two keys overlapping, the arc's rows on their
/// circles, the smile's edges above its centre, the fan's halves mirrored and gently bowed. Plus the
/// D + J shaping gesture and the Auto rule.
final class ErgonomicLayoutTests: XCTestCase {
    private typealias Layout = ErgonomicLayout
    private typealias Key = ErgonomicLayout.Key

    private static let sizes = [
        CGSize(width: 375, height: 216),
        CGSize(width: 466, height: 260),
        CGSize(width: 626, height: 300),
        CGSize(width: 890, height: 320),
    ]
    private static let sidewaysPhones = [568, 667, 852, 956].map { CGSize(width: $0, height: 174) }
    private static let shapes: [Layout.Shape] = [.flat, .smile, .fanSplit, .oneHandArc]

    /// Digits, three letter rows (Shift and Backspace 13% of a row) and a bottom row with a space bar.
    private static let page: [[Key]] = {
        func letters(_ keys: String) -> [Key] {
            keys.map { Key(id: String($0), width: .letters(1)) }
        }
        return [
            letters("1234567890"),
            letters("qwertyuiop"),
            letters("asdfghjkl"),
            [Key(id: "shift", width: .fraction(0.13))] + letters("zxcvbnm")
                + [Key(id: "backspace", width: .fraction(0.13))],
            [
                Key(id: "123", width: .fraction(0.13)),
                Key(id: "globe", width: .fraction(0.13)),
                Key(id: "space", width: .flexible),
                Key(id: "return", width: .fraction(0.15)),
            ],
        ]
    }()

    // MARK: - Every shape

    func testEveryShape_keepsEveryKeyInsideTheKeyArea() {
        for size in Self.sizes + Self.sidewaysPhones {
            for shape in Self.shapes {
                for dockSide in [Layout.DockSide.left, .right] {
                    let result = Layout.layout(rows: Self.page, size: size, shape: shape, dockSide: dockSide)
                    let bounds = Layout.boundingBox(of: result.placements)
                    let area = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01)
                    XCTAssertTrue(area.contains(bounds), "\(shape) \(dockSide) at \(size): \(bounds)")
                }
            }
        }
    }

    func testEveryShape_placesEveryKeyOnceAndTheFanRepeatsOnlyItsCentreKeys() {
        let ids = Self.page.flatMap { $0.map(\.id) }
        for size in Self.sizes {
            for shape in Self.shapes {
                let result = Layout.layout(rows: Self.page, size: size, shape: shape)
                let placementIDs = result.placements.map(\.id)
                XCTAssertEqual(Set(placementIDs).count, placementIDs.count, "\(shape): ids are unique")
                XCTAssertEqual(Set(result.placements.map(\.keyID)), Set(ids), "\(shape): every key is drawn")
                let repeated = result.placements.filter { $0.id != $0.keyID }.map(\.keyID)
                if shape == .fanSplit {
                    // The 9-key rows repeat their centre key, the bottom row its space bar.
                    XCTAssertEqual(Set(repeated), ["g", "v", "space"])
                } else {
                    XCTAssertTrue(repeated.isEmpty)
                }
            }
        }
    }

    func testEveryShape_keysDoNotOverlap() {
        for size in Self.sizes + Self.sidewaysPhones {
            for shape in Self.shapes {
                let placements = Layout.layout(rows: Self.page, size: size, shape: shape).placements
                for (index, first) in placements.enumerated() {
                    for second in placements[(index + 1)...] {
                        XCTAssertFalse(
                            Self.overlaps(first, second),
                            "\(shape) at \(size): \(first.id) overlaps \(second.id)",
                        )
                    }
                }
            }
        }
    }

    func testEveryShape_keepsUsableKeys() {
        for size in Self.sizes {
            for shape in Self.shapes {
                for placement in Layout.layout(rows: Self.page, size: size, shape: shape).placements {
                    XCTAssertGreaterThan(placement.size.width, 12, "\(shape) at \(size): \(placement.id)")
                    XCTAssertGreaterThan(placement.size.height, 12, "\(shape) at \(size): \(placement.id)")
                }
            }
        }
    }

    // MARK: - Smile

    func testSmile_raisesEachRowsEdgesAboveItsCentre() {
        for size in Self.sizes {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .smile).placements
            for row in 0 ..< Self.page.count {
                let keys = placements.filter { $0.row == row }.sorted { $0.center.x < $1.center.x }
                guard let first = keys.first, let last = keys.last else {
                    return XCTFail("row \(row) is empty")
                }
                let middle = keys.min { abs($0.center.x - size.width / 2) < abs($1.center.x - size.width / 2) }!
                // y grows downward: raised edges have a smaller y.
                XCTAssertLessThan(first.center.y, middle.center.y - 3, "row \(row) at \(size)")
                XCTAssertLessThan(last.center.y, middle.center.y - 3, "row \(row) at \(size)")
                // Turned to the curve: the left edge down to the right, the right edge up.
                XCTAssertGreaterThan(first.angle, 0)
                XCTAssertLessThan(last.angle, 0)
                XCTAssertLessThan(abs(first.angle), 8 * .pi / 180)
            }
        }
    }

    func testSmile_liftsTheTopRowsEdgesSixToTenPoints() {
        for size in Self.sizes {
            let lift = min(10, max(6, size.width * 0.02))
            XCTAssertGreaterThanOrEqual(lift, Layout.smileMinimumLift)
            XCTAssertLessThanOrEqual(lift, Layout.smileMaximumLift)
            let top = Layout.layout(rows: Self.page, size: size, shape: .smile).placements.filter { $0.row == 0 }
            let ys = top.map(\.center.y)
            let rise = ys.max()! - ys.min()!
            // The edge keys' centres sit a little inside the edges, so a little under the lift.
            XCTAssertGreaterThan(rise, lift * 0.6, "at \(size)")
            XCTAssertLessThanOrEqual(rise, lift + 0.01, "at \(size)")
        }
    }

    func testFlat_isUnturnedAndRowsAreLevel() {
        let placements = Layout.layout(rows: Self.page, size: Self.sizes[1], shape: .flat).placements
        for placement in placements {
            XCTAssertEqual(placement.angle, 0)
        }
        for row in 0 ..< Self.page.count {
            let ys = Set(placements.filter { $0.row == row }.map(\.center.y))
            XCTAssertEqual(ys.count, 1, "row \(row)")
        }
    }

    // MARK: - Fan split

    func testFanSplit_halvesAreMirrorImages() {
        // A symmetric page: every key of the right half mirrors one of the left half.
        let rows: [[Key]] = [
            "qwertyuiop", "asdfhjklzx", "cvbnm,.;:'",
        ].map { $0.map { Key(id: String($0), width: .letters(1)) } }
        for size in Self.sizes {
            let placements = Layout.layout(rows: rows, size: size, shape: .fanSplit).placements
            let byID = Dictionary(uniqueKeysWithValues: placements.map { ($0.id, $0) })
            for row in rows {
                for index in 0 ..< row.count / 2 {
                    let left = byID[row[index].id]!
                    let right = byID[row[row.count - 1 - index].id]!
                    XCTAssertEqual(left.center.x, size.width - right.center.x, accuracy: 0.001, "\(left.id) at \(size)")
                    XCTAssertEqual(left.center.y, right.center.y, accuracy: 0.001, "\(left.id) at \(size)")
                    XCTAssertEqual(left.angle, -right.angle, accuracy: 0.0001)
                    XCTAssertEqual(left.size.width, right.size.width, accuracy: 0.001)
                }
            }
        }
    }

    func testFanSplit_turnsEachHalfTowardItsThumbAndLeavesTheMiddleEmpty() {
        XCTAssertGreaterThanOrEqual(Layout.fanAngle, 8 * .pi / 180)
        XCTAssertLessThanOrEqual(Layout.fanAngle, 12 * .pi / 180)
        for size in Self.sizes {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements
            let left = placements.filter { $0.angle > 0 }
            let right = placements.filter { $0.angle < 0 }
            XCTAssertEqual(left.count + right.count, placements.count)
            // Turned by the fan's angle, give or take the gentle curve along each half.
            for placement in left {
                XCTAssertEqual(placement.angle, Layout.fanAngle, accuracy: 4 * .pi / 180, "\(placement.id) at \(size)")
            }
            // Flat rows (curvature 0): exactly the fan's angle.
            let uncurved = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: 0).placements
            for placement in uncurved {
                XCTAssertEqual(abs(placement.angle), Layout.fanAngle, accuracy: 0.0001, "\(placement.id) at \(size)")
            }
            // The halves sit in the bottom corners with a narrow gap between them.
            let leftBounds = Layout.boundingBox(of: left)
            let rightBounds = Layout.boundingBox(of: right)
            XCTAssertLessThan(leftBounds.minX, 3)
            XCTAssertGreaterThan(rightBounds.maxX, size.width - 3)
            XCTAssertGreaterThanOrEqual(rightBounds.minX - leftBounds.maxX, Layout.fanInnerGap - 0.5, "at \(size)")
            XCTAssertGreaterThan(leftBounds.maxY, size.height - 6)
        }
    }

    func testFanSplit_bowsEachHalfGentlyByTheSmileCurvature() {
        for size in Self.sizes {
            func angles(_ curvature: CGFloat) -> (outer: CGFloat, inner: CGFloat) {
                // The left half's QWERTY row: Q its outer edge, T its inner one.
                let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: curvature).placements
                let q = placements.first { $0.id == "q" }!
                let t = placements.first { $0.id == "t" }!
                return (q.angle, t.angle)
            }
            let gentle = angles(1)
            // The half's edges are raised: its outer keys turn further, its inner ones less.
            XCTAssertGreaterThan(gentle.outer, Layout.fanAngle + 0.3 * .pi / 180, "at \(size)")
            XCTAssertLessThan(gentle.inner, Layout.fanAngle - 0.3 * .pi / 180, "at \(size)")
            // Much gentler than the smile: under 3° either way at the default curvature.
            XCTAssertLessThan(gentle.outer - Layout.fanAngle, 3 * .pi / 180, "at \(size)")
            // A deeper smile bows the fan more, up to fanMaximumCurvature.
            XCTAssertGreaterThan(angles(2).outer, gentle.outer + 0.2 * .pi / 180, "at \(size)")
            XCTAssertEqual(angles(Layout.fanMaximumCurvature).outer, angles(ErgonomicShaping.maximumCurvature).outer, accuracy: 0.0001)
        }
    }

    func testFanSplit_everyCurvatureStaysInBoundsWithoutOverlapInTwoHalves() {
        for size in Self.sizes {
            for curvature: CGFloat in [0, 1, 2, 3] {
                let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: curvature).placements
                let bounds = Layout.boundingBox(of: placements)
                XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(bounds), "\(curvature) at \(size)")
                XCTAssertEqual(placements.filter { $0.angle > 0 }.count + placements.filter { $0.angle < 0 }.count, placements.count)
                for row in 0 ..< Self.page.count {
                    let keys = placements.filter { $0.row == row }
                    XCTAssertTrue(keys.contains { $0.angle > 0 } && keys.contains { $0.angle < 0 }, "row \(row), \(curvature) at \(size)")
                }
                for (index, first) in placements.enumerated() {
                    for second in placements[(index + 1)...] {
                        XCTAssertFalse(Self.overlaps(first, second), "\(curvature) at \(size): \(first.id) overlaps \(second.id)")
                    }
                }
            }
        }
    }

    func testFanSplit_keysAreMuchWiderThanBeforeAndKeepMostOfTheirHeight() {
        // Q's width at each of `sizes` (default curvature) when each half was turned whole and
        // kept the split keyboard's gap (at least 64 pt): the halves now reach in to the middle.
        let oldWidths: [CGFloat] = [25.8, 28.4, 42.8, 60.7]
        for (size, oldWidth) in zip(Self.sizes, oldWidths) {
            let fan = Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements
            let flat = Layout.layout(rows: Self.page, size: size, shape: .flat).placements
            let fanQ = fan.first { $0.id == "q" }!
            let flatQ = flat.first { $0.id == "q" }!
            XCTAssertGreaterThanOrEqual(fanQ.size.width, oldWidth * 1.15, "at \(size)")
            // Never wider than the normal keys (a half holds ~5 of a row's 10).
            XCTAssertLessThanOrEqual(fanQ.size.width, flatQ.size.width, "at \(size)")
            // The turned rows cost some height: at least 70% of the normal keys'.
            XCTAssertGreaterThan(fanQ.size.height, flatQ.size.height * 0.7, "at \(size)")
        }
    }

    /// The halves are long there, and the key area is low: the turn by itself would take half of the height.
    func testFanSplit_onAPhoneHeldSideways_keepsMostOfTheHeight() {
        for size in Self.sidewaysPhones {
            func height(_ shape: Layout.Shape) -> CGFloat {
                Layout.layout(rows: Self.page, size: size, shape: shape).placements.first { $0.id == "q" }!.size.height
            }
            XCTAssertGreaterThan(height(.fanSplit), height(.flat) * 0.7, "at \(size)")
        }
    }

    private static func fraction(_ id: String, _ share: CGFloat) -> Key {
        Key(id: id, width: .fraction(share))
    }

    private static func letters(_ keys: String) -> [Key] {
        keys.map { Key(id: String($0), width: .letters(1)) }
    }

    /// As many keys as a bottom row ever has.
    private static let fullBottomRow: [Key] = [fraction("123", 0.13), fraction("globe", 0.13), fraction("emoji", 0.13)]
        + letters(",") + [Key(id: "space", width: .flexible)] + letters("-")
        + [Key(id: "translate", width: .letters(1.3)), fraction("return", 0.15)]

    /// The function keys of a full half give way, as on the split keyboard, and not the letters of the page.
    func testFanSplit_aFullHalfOfTheBottomRow_leavesTheLettersTheirWidth() {
        for size in Self.sizes {
            func q(_ rows: [[Key]]) -> CGFloat {
                Layout.layout(rows: rows, size: size, shape: .fanSplit).placements.first { $0.id == "q" }!.size.width
            }
            XCTAssertEqual(q(Self.page.dropLast() + [Self.fullBottomRow]), q(Self.page), accuracy: 0.5, "at \(size)")
        }
    }

    /// A full bottom row leaves its space bar little more than a letter, and a row with a wide key its letters less.
    func testFlat_lettersAreAsWideAsOnTheNormalKeyboard() {
        let size = CGSize(width: 393, height: 235)
        func q(_ rows: [[Key]]) -> CGFloat {
            Layout.layout(rows: rows, size: size, shape: .flat).placements.first { $0.id == "q" }!.size.width
        }
        let top = Self.letters("qwertyuiop")
        XCTAssertEqual(q([top, Self.fullBottomRow]), 39.3 - Layout.keyGap, accuracy: 0.01)
        // Ten keys share the 87% that Backspace leaves.
        let withBackspace = Self.letters("asdfghjkl;") + [Self.fraction("backspace", 0.13)]
        XCTAssertEqual(q([top, withBackspace]), 34.191 - Layout.keyGap, accuracy: 0.01)
    }

    func testFanSplit_splitsRowsByTheSplitKeyboardRule() {
        let placements = Layout.layout(rows: Self.page, size: Self.sizes[2], shape: .fanSplit).placements
        let leftIDs = Set(placements.filter { $0.angle > 0 }.map(\.keyID))
        let rightIDs = Set(placements.filter { $0.angle < 0 }.map(\.keyID))
        XCTAssertTrue(leftIDs.isSuperset(of: ["q", "t", "a", "g", "shift", "v", "123", "space"]))
        XCTAssertTrue(rightIDs.isSuperset(of: ["y", "p", "g", "l", "v", "backspace", "space", "return"]))
        XCTAssertFalse(leftIDs.contains("y"))
        XCTAssertFalse(rightIDs.contains("t"))
    }

    func testFanSplit_everyRowReachesInToTheNarrowMiddleGap() {
        XCTAssertGreaterThanOrEqual(Layout.fanInnerGap, 6)
        XCTAssertLessThanOrEqual(Layout.fanInnerGap, 12)
        for size in Self.sizes {
            for curvature: CGFloat in [0, 1, 2, 3] {
                let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: curvature).placements
                let leftKeys = placements.filter { $0.angle > 0 }
                let rightKeys = placements.filter { $0.angle < 0 }
                let left = Layout.boundingBox(of: leftKeys)
                let right = Layout.boundingBox(of: rightKeys)
                // Apart by the inner gap and no more; each half out to its edge, on screen.
                let gap: CGFloat = right.minX - left.maxX
                XCTAssertGreaterThanOrEqual(gap, Layout.fanInnerGap - 0.5, "\(curvature) at \(size)")
                XCTAssertLessThanOrEqual(gap, Layout.fanInnerGap + 1, "\(curvature) at \(size)")
                XCTAssertLessThan(left.minX, 3, "\(curvature) at \(size)")
                XCTAssertGreaterThan(right.maxX, size.width - 3, "\(curvature) at \(size)")
                XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(left.union(right)))
                // The rows stack straight down: every row's inner key ends within half a letter
                // key of the gap, the bottom one as well as the top one.
                let letterWidth: CGFloat = placements.first { $0.id == "q" }!.size.width
                for row in 0 ..< Self.page.count {
                    let rowLeft = Layout.boundingBox(of: leftKeys.filter { $0.row == row })
                    let rowRight = Layout.boundingBox(of: rightKeys.filter { $0.row == row })
                    XCTAssertGreaterThan(rowLeft.maxX, left.maxX - letterWidth / 2, "row \(row), \(curvature) at \(size)")
                    XCTAssertLessThan(rowRight.minX, right.minX + letterWidth / 2, "row \(row), \(curvature) at \(size)")
                }
            }
        }
    }

    // MARK: - D + J shaping: the two axes

    func testShaping_triggerKeysAreDAndJ() {
        XCTAssertEqual(ErgonomicShaping.triggerKeys.left, "d")
        XCTAssertEqual(ErgonomicShaping.triggerKeys.right, "j")
        XCTAssertEqual(ErgonomicShaping.keys, ["d", "j"])
    }

    func testShaping_mapsCurvatureAndCurveProgressBothWays() {
        typealias Shaping = ErgonomicShaping
        XCTAssertEqual(Shaping.curvature(forCurveProgress: 0), 0)
        XCTAssertEqual(Shaping.curvature(forCurveProgress: 1), Shaping.maximumCurvature)
        XCTAssertEqual(Shaping.curvature(forCurveProgress: 2), Shaping.maximumCurvature)
        XCTAssertEqual(Shaping.curvature(forCurveProgress: -1), 0)
        let curvatures: [CGFloat] = [0, 0.5, 1, 2, 3]
        for curvature in curvatures {
            XCTAssertEqual(Shaping.curvature(forCurveProgress: Shaping.curveProgress(forCurvature: curvature)), curvature, accuracy: 0.0001)
        }
        XCTAssertEqual(Shaping.curveProgress(forCurvature: 1), 1.0 / 3, accuracy: 0.0001)
    }

    func testShaping_upDeepensTheCurveDownFlattensItClamped() {
        typealias Shaping = ErgonomicShaping
        let dead = Shaping.deadZone
        // Within the dead zone: nothing.
        XCTAssertEqual(Shaping.curveProgress(start: 0, rise: dead), 0)
        XCTAssertEqual(Shaping.curveProgress(start: 0.5, rise: -dead), 0.5)
        // 40 pt up past the dead zone: the default smile from flat.
        XCTAssertEqual(Shaping.curveProgress(start: 0, rise: dead + 40), 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(Shaping.curvature(forCurveProgress: Shaping.curveProgress(start: 0, rise: dead + 40)), 1, accuracy: 0.0001)
        // Up more: deeper, at most the deepest; down: flatter, at least flat.
        XCTAssertGreaterThan(Shaping.curveProgress(start: 1.0 / 3, rise: dead + 10), 1.0 / 3)
        XCTAssertLessThan(Shaping.curveProgress(start: 1.0 / 3, rise: -(dead + 10)), 1.0 / 3)
        XCTAssertEqual(Shaping.curveProgress(start: 0, rise: 1000), 1)
        XCTAssertEqual(Shaping.curveProgress(start: 1, rise: -1000), 0)
    }

    func testShaping_spreadMorphsIntoTheFanAndPinchIntoTheFlatKeyboard() {
        typealias Shaping = ErgonomicShaping
        let width: CGFloat = 626
        let dead = Shaping.deadZone
        let span = width * Shaping.fullFanSpreadFraction
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: dead, width: width), 0)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: -dead, width: width), 0)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: dead + span / 2, width: width), 0.5, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: dead + span, width: width), 1, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: 2 * width, width: width), 1)
        // Pinching in: ~30 pt reaches halfway to the flat keyboard, a lift there keeps Normal.
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: -(dead + 20), width: width), -0.5, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: -(dead + Shaping.fullPinch), width: width), -1, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 0, spread: -width, width: width), -1)
        // From the fan: pinching first passes back through the shape, then on to flat.
        XCTAssertEqual(Shaping.fanProgress(start: 1, spread: -(dead + span), width: width), 0, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 1, spread: -(dead + span / 2), width: width), 0.5, accuracy: 0.0001)
        XCTAssertEqual(Shaping.fanProgress(start: 1, spread: -(dead + span + Shaping.fullPinch), width: width), -1, accuracy: 0.0001)
    }

    func testShaping_keysAreTheSmileAtTheCurveMorphedIntoTheFanOrTheFlatKeyboard() {
        typealias Preview = ErgonomicShapeGesture.Preview
        for size in Self.sizes {
            let curves: [CGFloat] = [0, 1.0 / 3, 1]
            for curve in curves {
                let curvature = ErgonomicShaping.curvature(forCurveProgress: curve)
                let source = ErgonomicShapeGesture.Source.shaped(curve: curve, fan: 0)
                let smile = Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: curvature)
                let atStart = Layout.shaped(rows: Self.page, size: size, source: source, preview: Preview(curve: curve, fan: 0))
                assertSamePlacements(atStart.placements, smile.placements, "smile \(curve) at \(size)")
                // The fan's end: the fan split bowed by the same curvature.
                let fan = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: curvature).placements
                let end = Layout.shaped(rows: Self.page, size: size, source: source, preview: Preview(curve: curve, fan: 1)).placements
                XCTAssertEqual(end.map(\.id), fan.map(\.id))
                assertSamePlacements(end, fan, "fan \(curve) at \(size)")
                // Half way: every key between where the smile and the fan draw it.
                let bySmileID = Dictionary(uniqueKeysWithValues: smile.placements.map { ($0.id, $0) })
                let half = Layout.shaped(rows: Self.page, size: size, source: source, preview: Preview(curve: curve, fan: 0.5)).placements
                for (morphed, target) in zip(half, fan) {
                    let from = bySmileID[target.keyID]!
                    XCTAssertEqual(morphed.center.x, (from.center.x + target.center.x) / 2, accuracy: 0.001)
                    XCTAssertEqual(morphed.angle, (from.angle + target.angle) / 2, accuracy: 0.0001)
                }
                // Pinched all the way: the flat keyboard.
                let flat = Layout.layout(rows: Self.page, size: size, shape: .flat).placements
                let pinched = Layout.shaped(rows: Self.page, size: size, source: source, preview: Preview(curve: curve, fan: -1))
                assertSamePlacements(pinched.placements, flat, "pinched \(curve) at \(size)")
            }
            // The default curvature is the smile as designed.
            XCTAssertEqual(
                Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: 1),
                Layout.layout(rows: Self.page, size: size, shape: .smile),
            )
        }
    }

    func testShaping_deeperSmileRaisesTheEdgesMore() {
        let size = Self.sizes[2]
        func rise(_ curvature: CGFloat) -> CGFloat {
            let top = Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: curvature)
                .placements.filter { $0.row == 0 }.map(\.center.y)
            return top.max()! - top.min()!
        }
        XCTAssertLessThan(rise(0), 0.01)
        XCTAssertGreaterThan(rise(2), rise(1) + 3)
        XCTAssertGreaterThan(rise(3), rise(2) + 3)
        let curvatures: [CGFloat] = [0, 3]
        for curvature in curvatures {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: curvature).placements
            let bounds = Layout.boundingBox(of: placements)
            XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(bounds))
        }
    }

    // MARK: - Shape choices

    func testShapeChoice_namesMatchTheModesAndTheBadge() {
        typealias Gesture = ErgonomicShapeGesture
        typealias Preview = Gesture.Preview
        XCTAssertEqual(ErgonomicShapeChoice.allCases.map(\.name), ["Normal", "Smile", "Fan split", "Left arc", "Right arc", "Auto"])
        XCTAssertEqual(ErgonomicShapeChoice.keyboardChoices, [.normal, .smile, .fanSplit, .leftArc, .rightArc])
        for choice in ErgonomicShapeChoice.allCases {
            XCTAssertEqual(ErgonomicShapeChoice.current(mode: choice.mode, oneHandedMode: choice.side), choice)
        }
        let flat = Gesture.Source.shaped(curve: 0, fan: 0)
        XCTAssertEqual(ErgonomicShapeChoice.normal.name, Gesture.badge(source: flat, preview: Preview(curve: 0, fan: 0)))
        XCTAssertEqual(ErgonomicShapeChoice.smile.name, Gesture.badge(source: flat, preview: Preview(curve: 0.5, fan: 0)))
        XCTAssertEqual(ErgonomicShapeChoice.fanSplit.name, Gesture.badge(source: flat, preview: Preview(curve: 0, fan: 1)))
        XCTAssertEqual(ErgonomicShapeChoice.leftArc.side, .left)
        XCTAssertEqual(ErgonomicShapeChoice.fanSplit.side, .off)
    }

    // MARK: - D + J gesture: kinds, arcs and every source

    private static func move(_ dx: CGFloat, _ dy: CGFloat) -> CGVector {
        CGVector(dx: dx, dy: dy)
    }

    func testShapeGesture_classifiesVerticalSpreadAndOneFingerDrags() {
        typealias Gesture = ErgonomicShapeGesture
        let still = Self.move(0, 0)
        // Before a finger moved lockDistance: undecided.
        XCTAssertEqual(Gesture.classify(dMove: still, jMove: still), .still)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-19, 0), jMove: still), .still)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-8, -8), jMove: Self.move(8, -8)), .still)
        // One finger's drag with the other's small jitter waits for that finger to reach lockDistance.
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-19, 0), jMove: Self.move(1, 0)), .still)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-20, 0), jMove: Self.move(1, 0)), .leftArc)
        // Both fingers apart or together by lockDistance between them: symmetric before either
        // finger went that far, and never an arc though each finger alone stayed under stillFinger.
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-10, 0), jMove: Self.move(10, 0)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-10, -10), jMove: Self.move(10, -10)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(16, 0), jMove: Self.move(-16, 0)), .symmetric)
        // Both fingers up or down together: symmetric (the curve).
        XCTAssertEqual(Gesture.classify(dMove: Self.move(0, -30), jMove: Self.move(0, -30)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(2, 30), jMove: Self.move(-3, 30)), .symmetric)
        // Both fingers apart or together: symmetric (the fan, or Normal).
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-30, 0), jMove: Self.move(30, 0)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(30, 0), jMove: Self.move(-30, 0)), .symmetric)
        // D alone outward (left), J still: the left arc; J alone outward (right): the right arc.
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-20, 0), jMove: still), .leftArc)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-40, 8), jMove: Self.move(5, -5)), .leftArc)
        XCTAssertEqual(Gesture.classify(dMove: still, jMove: Self.move(20, 0)), .rightArc)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-6, 6), jMove: Self.move(40, -8)), .rightArc)
        // The other finger moving too, or the one finger going inward or mostly up: symmetric.
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-40, 0), jMove: Self.move(12, 0)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-12, 0), jMove: Self.move(40, 0)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(30, 0), jMove: still), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: still, jMove: Self.move(-30, 0)), .symmetric)
        XCTAssertEqual(Gesture.classify(dMove: Self.move(-20, -30), jMove: still), .symmetric)
    }

    func testShapeGesture_arcFollowsTheMovingFingerAndReverses() {
        typealias Gesture = ErgonomicShapeGesture
        typealias Preview = Gesture.Preview
        let width: CGFloat = 466
        let span = width * Gesture.arcFullDragFraction
        XCTAssertEqual(Gesture.arcFraction(drag: 0, width: width), 0)
        XCTAssertEqual(Gesture.arcFraction(drag: Gesture.arcThreshold, width: width), 0)
        XCTAssertEqual(Gesture.arcFraction(drag: Gesture.arcThreshold + span / 2, width: width), 0.5, accuracy: 0.0001)
        XCTAssertEqual(Gesture.arcFraction(drag: Gesture.arcThreshold + span, width: width), 1, accuracy: 0.0001)
        XCTAssertEqual(Gesture.arcFraction(drag: 2 * width, width: width), 1)

        let smile = Gesture.Source.shaped(curve: 1.0 / 3, fan: 0)
        let still = Self.move(0, 0)
        let left = Gesture.preview(source: smile, dMove: Self.move(-(Gesture.arcThreshold + span / 4), 0), jMove: still, width: width)
        XCTAssertEqual(left.arc, .left)
        XCTAssertEqual(left.arcFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(left.curve, 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(left.fan, 0)
        let right = Gesture.preview(source: smile, dMove: still, jMove: Self.move(Gesture.arcThreshold + span, 0), width: width)
        XCTAssertEqual(right.arc, .right)
        XCTAssertEqual(right.arcFraction, 1, accuracy: 0.0001)
        // Dragged back: back to the source.
        XCTAssertEqual(Gesture.preview(source: smile, dMove: Self.move(-10, 0), jMove: still, width: width), Preview(curve: 1.0 / 3, fan: 0))

        // The tracker follows the fingers from where they took over.
        let d = CGPoint(x: 100, y: 120)
        let j = CGPoint(x: 260, y: 120)
        var tracker = ErgonomicShapeTracker(source: .shaped(curve: 0, fan: 0), dStart: d, jStart: j, width: width)
        XCTAssertEqual(tracker.badge, "Normal")
        var change = tracker.move(d: CGPoint(x: d.x - Gesture.arcThreshold - span, y: d.y), j: j)
        XCTAssertTrue(change.changed)
        XCTAssertTrue(change.outcomeChanged)
        XCTAssertEqual(tracker.kind, .leftArc)
        XCTAssertEqual(tracker.badge, "Left arc")
        change = tracker.move(d: CGPoint(x: d.x - Gesture.arcThreshold - span, y: d.y), j: j)
        XCTAssertFalse(change.changed)
        // J's finger gives way: still the arc. It goes outward, as the later one of two thumbs that go apart does: the fan.
        for give in [Self.move(19, 0), Self.move(-60, 0), Self.move(0, -60), Self.move(0, 60)] {
            _ = tracker.move(
                d: CGPoint(x: d.x - Gesture.arcThreshold - span, y: d.y), j: CGPoint(x: j.x + give.dx, y: j.y + give.dy),
            )
            XCTAssertEqual(tracker.badge, "Left arc", "\(give)")
        }
        change = tracker.move(d: CGPoint(x: d.x - Gesture.arcThreshold - span, y: d.y), j: CGPoint(x: j.x + 60, y: j.y))
        XCTAssertTrue(change.outcomeChanged)
        XCTAssertEqual(tracker.kind, .symmetric)
        XCTAssertEqual(tracker.badge, "Fan split")
        // Back where they started: nothing kept, and undecided again.
        change = tracker.move(d: d, j: j)
        XCTAssertTrue(change.outcomeChanged)
        XCTAssertEqual(tracker.kind, .still)
        XCTAssertEqual(tracker.badge, "Normal")
        // Now J alone to the right: the right arc, until D follows.
        _ = tracker.move(d: d, j: CGPoint(x: j.x + Gesture.arcThreshold + span, y: j.y))
        XCTAssertEqual(tracker.badge, "Right arc")
        _ = tracker.move(d: CGPoint(x: d.x - 19, y: d.y), j: CGPoint(x: j.x + Gesture.arcThreshold + span, y: j.y))
        XCTAssertEqual(tracker.badge, "Right arc")
        _ = tracker.move(d: CGPoint(x: d.x - 20, y: d.y), j: CGPoint(x: j.x + Gesture.arcThreshold + span, y: j.y))
        XCTAssertEqual(tracker.badge, "Fan split")
    }

    func testShapeGesture_verticalSetsTheCurveAndSpreadTheFanCombined() {
        typealias Gesture = ErgonomicShapeGesture
        let width: CGFloat = 626
        let dead = ErgonomicShaping.deadZone
        let span = width * ErgonomicShaping.fullFanSpreadFraction
        let flat = Gesture.Source.shaped(curve: 0, fan: 0)
        // Both fingers up 52 pt: the default smile, no fan.
        let up = Gesture.preview(source: flat, dMove: Self.move(0, -(dead + 40)), jMove: Self.move(0, -(dead + 40)), width: width)
        XCTAssertEqual(up.curve, 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(up.fan, 0)
        XCTAssertEqual(Gesture.outcome(source: flat, preview: up), Gesture.Outcome(choice: .smile, curvature: 1))
        // Averaged: one finger up 104 pt, the other still, is 52 pt (and not an arc: it moved up).
        let oneUp = Gesture.preview(source: flat, dMove: Self.move(0, -2 * (dead + 40)), jMove: Self.move(0, 0), width: width)
        XCTAssertEqual(oneUp.curve, 1.0 / 3, accuracy: 0.0001)
        // Down from the smile: flatter, down to Normal.
        let smile = Gesture.Source.shaped(curve: 1.0 / 3, fan: 0)
        let down = Gesture.preview(source: smile, dMove: Self.move(0, 100), jMove: Self.move(0, 100), width: width)
        XCTAssertEqual(down.curve, 0)
        XCTAssertEqual(Gesture.outcome(source: smile, preview: down).choice, .normal)
        // A small sideways jitter while moving up changes no fan.
        let jitter = Gesture.preview(source: flat, dMove: Self.move(-5, -60), jMove: Self.move(5, -60), width: width)
        XCTAssertEqual(jitter.fan, 0)
        XCTAssertGreaterThan(jitter.curve, 0)
        // Up and apart together: a deep smile spread into the fan, which keeps the curvature.
        let both = Gesture.preview(
            source: flat,
            dMove: Self.move(-(dead + span) / 2, -(dead + 120)),
            jMove: Self.move((dead + span) / 2, -(dead + 120)),
            width: width,
        )
        XCTAssertEqual(both.curve, 1, accuracy: 0.0001)
        XCTAssertEqual(both.fan, 1, accuracy: 0.0001)
        XCTAssertEqual(Gesture.outcome(source: flat, preview: both), Gesture.Outcome(choice: .fanSplit, curvature: ErgonomicShaping.maximumCurvature))

        // The tracker: up first (locks symmetric), then apart: both axes apply.
        let d = CGPoint(x: 150, y: 140)
        let j = CGPoint(x: 400, y: 140)
        var tracker = ErgonomicShapeTracker(source: flat, dStart: d, jStart: j, width: width)
        var change = tracker.move(d: CGPoint(x: d.x, y: d.y - 60), j: CGPoint(x: j.x, y: j.y - 60))
        XCTAssertTrue(change.outcomeChanged)
        XCTAssertEqual(tracker.kind, .symmetric)
        XCTAssertEqual(tracker.badge, "Smile")
        let curve = tracker.preview.curve
        change = tracker.move(d: CGPoint(x: d.x - 100, y: d.y - 60), j: CGPoint(x: j.x + 100, y: j.y - 60))
        XCTAssertTrue(change.outcomeChanged)
        XCTAssertEqual(tracker.badge, "Fan split")
        XCTAssertEqual(tracker.preview.curve, curve, accuracy: 0.0001)
        XCTAssertEqual(tracker.outcome.curvature ?? 0, ErgonomicShaping.curvature(forCurveProgress: curve), accuracy: 0.0001)
        // Back in: the smile again.
        _ = tracker.move(d: CGPoint(x: d.x, y: d.y - 60), j: CGPoint(x: j.x, y: j.y - 60))
        XCTAssertEqual(tracker.badge, "Smile")
    }

    func testShapeGesture_pinchingInGoesBackToNormalFromEverySource() {
        typealias Gesture = ErgonomicShapeGesture
        let width: CGFloat = 626
        let dead = ErgonomicShaping.deadZone
        let span = width * ErgonomicShaping.fullFanSpreadFraction
        func pinch(_ source: Gesture.Source, _ amount: CGFloat) -> Gesture.Preview {
            Gesture.preview(source: source, dMove: Self.move(amount / 2, 0), jMove: Self.move(-amount / 2, 0), width: width)
        }
        let smile = Gesture.Source.shaped(curve: 1.0 / 3, fan: 0)
        let fan = Gesture.Source.shaped(curve: 1.0 / 3, fan: 1)
        let arc = Gesture.Source.arc(.left)
        // A little pinch keeps the shape; ~32 pt of pinch: Normal.
        XCTAssertEqual(Gesture.badge(source: smile, preview: pinch(smile, dead + 10)), "Smile")
        XCTAssertEqual(Gesture.badge(source: smile, preview: pinch(smile, dead + 20)), "Normal")
        XCTAssertEqual(Gesture.badge(source: arc, preview: pinch(arc, dead + 10)), "Left arc")
        XCTAssertEqual(Gesture.badge(source: arc, preview: pinch(arc, dead + 20)), "Normal")
        // From the fan: back through the smile first, then Normal.
        XCTAssertEqual(Gesture.badge(source: fan, preview: pinch(fan, dead + span)), "Smile")
        XCTAssertEqual(Gesture.badge(source: fan, preview: pinch(fan, dead + span + 25)), "Normal")
        // From an arc a spread goes to the fan.
        XCTAssertEqual(Gesture.badge(source: arc, preview: pinch(arc, -(dead + span))), "Fan split")
    }

    func testShapeGesture_liftKeepsTheShapeTheBadgeNames() {
        typealias Gesture = ErgonomicShapeGesture
        typealias Preview = Gesture.Preview
        let flat = Gesture.Source.shaped(curve: 0, fan: 0)
        let smile = Gesture.Source.shaped(curve: 1.0 / 3, fan: 0)
        let fan = Gesture.Source.shaped(curve: 1.0 / 3, fan: 1)
        // No move, no change: every source keeps itself.
        XCTAssertEqual(Gesture.outcome(source: flat, preview: Gesture.start(flat)).choice, .normal)
        XCTAssertEqual(Gesture.outcome(source: smile, preview: Gesture.start(smile)), Gesture.Outcome(choice: .smile, curvature: 1))
        XCTAssertEqual(Gesture.outcome(source: fan, preview: Gesture.start(fan)), Gesture.Outcome(choice: .fanSplit, curvature: 1))
        XCTAssertEqual(Gesture.outcome(source: .arc(.right), preview: Gesture.start(.arc(.right))).choice, .rightArc)
        let deeper = Gesture.outcome(source: smile, preview: Preview(curve: 0.5, fan: 0))
        XCTAssertEqual(deeper.choice, .smile)
        XCTAssertEqual(deeper.curvature ?? 0, ErgonomicShaping.curvature(forCurveProgress: 0.5), accuracy: 0.0001)
        XCTAssertEqual(Gesture.outcome(source: smile, preview: Preview(curve: 1.0 / 3, fan: 0.6)).choice, .fanSplit)
        XCTAssertEqual(Gesture.outcome(source: smile, preview: Preview(curve: 1.0 / 3, fan: 0.4)).choice, .smile)
        // A flat fan leaves the stored curvature alone.
        XCTAssertEqual(Gesture.outcome(source: flat, preview: Preview(curve: 0, fan: 1)), Gesture.Outcome(choice: .fanSplit, curvature: nil))
        // So little of a curve looks straight, and is straight: the smile as designed is a third of the range.
        for (curve, isKept) in [(0.16, false), (0.17, true)] as [(CGFloat, Bool)] {
            let curvature = isKept ? 3 * curve : nil
            XCTAssertEqual(
                Gesture.outcome(source: flat, preview: Preview(curve: curve, fan: 0)),
                Gesture.Outcome(choice: isKept ? .smile : .normal, curvature: curvature),
            )
            XCTAssertEqual(
                Gesture.outcome(source: flat, preview: Preview(curve: curve, fan: 1)),
                Gesture.Outcome(choice: .fanSplit, curvature: curvature),
            )
        }
        // An arc more than halfway: that arc, whatever the source.
        XCTAssertEqual(Gesture.outcome(source: smile, preview: Preview(curve: 1.0 / 3, fan: 0, arc: .left, arcFraction: 0.5)).choice, .leftArc)
        XCTAssertEqual(Gesture.outcome(source: .arc(.left), preview: Preview(curve: 0, fan: 0, arc: .right, arcFraction: 0.9)).choice, .rightArc)
        XCTAssertEqual(Gesture.outcome(source: smile, preview: Preview(curve: 1.0 / 3, fan: 0, arc: .right, arcFraction: 0.4)).choice, .smile)
        XCTAssertEqual(Gesture.badge(source: smile, preview: Preview(curve: 0.2, fan: 0, arc: .left, arcFraction: 1)), "Left arc")
        XCTAssertEqual(ErgonomicShapeChoice.leftArc.shape, .oneHandArc)
        XCTAssertNil(ErgonomicShapeChoice.normal.shape)
        XCTAssertEqual(Gesture.source(shape: .oneHandArc, curvature: 1, dockSide: .left), .arc(.left))
        XCTAssertEqual(Gesture.source(shape: .fanSplit, curvature: 1, dockSide: .left), .shaped(curve: 1.0 / 3, fan: 1))
        XCTAssertEqual(Gesture.source(shape: .smile, curvature: 3, dockSide: .left), .shaped(curve: 1, fan: 0))
        XCTAssertEqual(Gesture.source(shape: .flat, curvature: 1, dockSide: .left), .shaped(curve: 0, fan: 0))
    }

    func testShapeGesture_keysRunFromTheSourceToTheArcOfEitherHand() {
        typealias Gesture = ErgonomicShapeGesture
        typealias Preview = Gesture.Preview
        for size in Self.sizes {
            let sources: [(Gesture.Source, [Layout.Placement])] = [
                (.shaped(curve: 0, fan: 0), Layout.layout(rows: Self.page, size: size, shape: .flat).placements),
                (.shaped(curve: 1.0 / 3, fan: 0), Layout.layout(rows: Self.page, size: size, shape: .smile).placements),
                (.shaped(curve: 1.0 / 3, fan: 1), Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements),
                (.arc(.right), Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .right).placements),
                (.arc(.left), Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .left).placements),
            ]
            for (source, sourceKeys) in sources {
                let start = Gesture.start(source)
                // Start: the source shape.
                let atStart = Layout.shaped(rows: Self.page, size: size, source: source, preview: start)
                assertSamePlacements(atStart.placements, sourceKeys, "\(source) start at \(size)")
                for side in [Layout.DockSide.left, .right] {
                    let arc = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: side).placements
                    func toward(_ fraction: CGFloat) -> Preview {
                        Preview(curve: start.curve, fan: start.fan, arc: side, arcFraction: fraction)
                    }
                    let none = Layout.shaped(rows: Self.page, size: size, source: source, preview: toward(0))
                    assertSamePlacements(none.placements, sourceKeys, "\(source) → \(side) at 0, \(size)")
                    // End: the arc on that hand.
                    let end = Layout.shaped(rows: Self.page, size: size, source: source, preview: toward(1))
                    assertSamePlacements(end.placements, arc, "\(source) → \(side) at 1, \(size)")
                    // Halfway: every key between its two ends.
                    let half = Layout.shaped(rows: Self.page, size: size, source: source, preview: toward(0.5))
                    let from = Dictionary(none.placements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    for placement in half.placements {
                        guard let target = arc.first(where: { $0.id == placement.id }),
                              let origin = from[placement.id]
                        else { continue }
                        XCTAssertEqual(placement.center.x, (origin.center.x + target.center.x) / 2, accuracy: 0.001)
                        XCTAssertEqual(placement.angle, (origin.angle + target.angle) / 2, accuracy: 0.0001)
                    }
                }
            }
            // From an arc, pinched all the way: the flat keyboard; spread all the way: the fan.
            let flat = Layout.layout(rows: Self.page, size: size, shape: .flat).placements
            let pinched = Layout.shaped(rows: Self.page, size: size, source: .arc(.left), preview: Preview(curve: 0, fan: -1))
            assertSamePlacements(pinched.placements, flat, "arc pinched at \(size)")
            let fan = Layout.layout(rows: Self.page, size: size, shape: .fanSplit, smileCurvature: 0).placements
            let spread = Layout.shaped(rows: Self.page, size: size, source: .arc(.left), preview: Preview(curve: 0, fan: 1))
            assertSamePlacements(spread.placements, fan, "arc spread at \(size)")
        }
    }

    /// The same keys (by id, the fan's repeated keys aside) at the same centres, sizes and turns.
    private func assertSamePlacements(
        _ actual: [Layout.Placement],
        _ expected: [Layout.Placement],
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line,
    ) {
        let expectedByID = Dictionary(expected.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(
            Set(actual.map(\.id)).subtracting(expectedByID.keys).filter { !$0.hasSuffix(Layout.repeatSuffix) },
            [],
            message,
            file: file,
            line: line,
        )
        for placement in actual {
            guard let other = expectedByID[placement.id] else { continue }
            XCTAssertEqual(placement.center.x, other.center.x, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(placement.center.y, other.center.y, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(placement.size.width, other.size.width, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(placement.size.height, other.size.height, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(placement.angle, other.angle, accuracy: 0.0001, message, file: file, line: line)
        }
    }

    // MARK: - One-hand arc

    func testOneHandArc_putsEveryKeyOnItsRowsCircle() {
        for size in Self.sizes {
            for dockSide in [Layout.DockSide.left, .right] {
                let result = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: dockSide)
                guard let pivot = result.pivot else { return XCTFail("no pivot") }
                XCTAssertEqual(result.rowRadii.count, Self.page.count)
                for placement in result.placements {
                    let distance = hypot(placement.center.x - pivot.x, placement.center.y - pivot.y)
                    if placement.id == "space" {
                        // Farther in, for its height (`testOneHandArc_keepsTheSpaceBarAsHighAsTheLetters`).
                        XCTAssertLessThan(distance, result.rowRadii[placement.row] + 0.01)
                    } else {
                        XCTAssertEqual(distance, result.rowRadii[placement.row], accuracy: 0.01, "\(placement.id)")
                    }
                    // Turned to face the pivot: the key's up direction points away from it.
                    let up = CGPoint(x: sin(placement.angle), y: -cos(placement.angle))
                    let outward = CGPoint(
                        x: (placement.center.x - pivot.x) / distance,
                        y: (placement.center.y - pivot.y) / distance,
                    )
                    XCTAssertEqual(up.x * outward.x + up.y * outward.y, 1, accuracy: 0.0001, "\(placement.id)")
                }
            }
        }
    }

    func testOneHandArc_keepsTheSpaceBarAsHighAsTheLetters() {
        for size in Self.sizes + Self.sidewaysPhones {
            let keys = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc).placements
            let space = keys.first { $0.id == "space" }!
            let letter = keys.first { $0.id == "g" }!
            XCTAssertGreaterThan(space.size.height, letter.size.height * 0.95, "at \(size)")
        }
    }

    func testOneHandArc_topRowIsOutermostAndRowsAreEvenlySpaced() {
        for size in Self.sizes {
            let radii = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc).rowRadii
            let steps = zip(radii, radii.dropFirst()).map { $0 - $1 }
            for step in steps {
                XCTAssertGreaterThan(step, 0)
                XCTAssertEqual(step, steps[0], accuracy: 0.001)
            }
        }
    }

    func testOneHandArc_spacesLetterKeysByEqualAngles() {
        let result = Layout.layout(rows: Self.page, size: Self.sizes[2], shape: .oneHandArc)
        let pivot = result.pivot!
        let row = result.placements.filter { $0.row == 1 }
        let angles = row.map { atan2($0.center.x - pivot.x, pivot.y - $0.center.y) }.sorted()
        let steps = zip(angles, angles.dropFirst()).map { $1 - $0 }
        for step in steps {
            XCTAssertEqual(step, steps[0], accuracy: 0.0001)
        }
    }

    func testOneHandArc_staysOnTheDockedSide() {
        for size in Self.sizes {
            let right = Layout.boundingBox(of: Layout.layout(rows: Self.page, size: size, shape: .oneHandArc).placements)
            XCTAssertGreaterThan(right.maxX, size.width - 3)
            XCTAssertGreaterThanOrEqual(right.minX, size.width * (1 - Layout.arcAreaFraction) - 0.01)
            let left = Layout.boundingBox(
                of: Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .left).placements,
            )
            XCTAssertLessThan(left.minX, 3)
            XCTAssertLessThanOrEqual(left.maxX, size.width * Layout.arcAreaFraction + 0.01)
            // The pivot is below the docked bottom corner.
            let pivot = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc).pivot!
            XCTAssertGreaterThan(pivot.y, size.height)
            XCTAssertGreaterThan(pivot.x, size.width - 3)
        }
    }

    /// A small phone, a large one, and the two screens of a foldable, held upright: five rows of 47 pt, as the normal
    /// keyboard has them.
    private static let uprightScreens = [
        CGSize(width: 375, height: 667),
        CGSize(width: 440, height: 956),
        CGSize(width: 466, height: 678),
        CGSize(width: 626, height: 890),
    ]

    /// The bow comes on top of the rows: keys on an arc are as high as those of the normal keyboard.
    func testOneHandArc_rowsAreAsHighAsStraightOnes() {
        for screen in Self.uprightScreens {
            let room = ErgonomicRoom(keyboardWidth: screen.width, screenSize: screen, straightHeight: 235, rowCount: 5)
            let height = room.arcHeight
            XCTAssertGreaterThan(height, 235, "at \(screen)")
            XCTAssertLessThanOrEqual(height, screen.height * 0.45, "at \(screen)")
            for dockSide in [Layout.DockSide.left, .right] {
                let size = CGSize(width: screen.width, height: height)
                let result = Layout.layout(
                    rows: Self.page, size: size, shape: .oneHandArc, dockSide: dockSide, arcReach: room.arcReach,
                )
                let step = result.rowRadii[0] - result.rowRadii[1]
                XCTAssertEqual(step, 47, accuracy: 1.5, "at \(screen)")
                let g = result.placements.first { $0.id == "g" }!
                XCTAssertEqual(g.size.height, step - Layout.keyGap, accuracy: 0.5, "at \(screen)")
                let bounds = Layout.boundingBox(of: result.placements)
                XCTAssertGreaterThan(bounds.height, height - 6, "at \(screen)")
            }
        }
    }

    /// Sideways there is no height to spare: the normal keyboard's has to do.
    func testOneHandArc_onALowScreen_growsNoFartherThanItsShare() {
        for (width, straight, screenHeight, expected) in [
            (852, 174, 393, 393 * 0.45), (667, 174, 375, 174), (626, 330, 700, 330),
        ] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            let room = ErgonomicRoom(
                keyboardWidth: width,
                screenSize: CGSize(width: width, height: screenHeight),
                straightHeight: straight,
                rowCount: 5,
            )
            XCTAssertEqual(room.arcHeight, expected, accuracy: 0.01)
        }
    }

    /// A foldable's inner screen (626 × 890 pt), held by its edge: 320 pt from there a thumb still gets with ease. Held
    /// sideways, 75 pt of that are the margin beside a keyboard 740 pt wide, and the rows, 33 pt high when straight, are
    /// 40 pt high on the arc: 5 × 40 × cos 22° + 243 × tan 11° + 2.
    func testOneHandArc_onAScreenHeldByItsEdge_staysWithinReachOfTheThumb() {
        let sideways = ErgonomicRoom(
            keyboardWidth: 740, screenSize: CGSize(width: 890, height: 626), straightHeight: 165, rowCount: 5,
        )
        XCTAssertEqual(sideways.arcReach, 245)
        XCTAssertEqual(sideways.arcHeight, 234.7, accuracy: 0.1)
        let upright = ErgonomicRoom(
            keyboardWidth: 626, screenSize: CGSize(width: 626, height: 890), straightHeight: 235, rowCount: 5,
        )
        XCTAssertEqual(upright.arcReach, 320)
        for (width, room) in [(740, sideways), (626, upright)] as [(CGFloat, ErgonomicRoom)] {
            for dockSide in [Layout.DockSide.left, .right] {
                let result = Layout.layout(
                    rows: Self.page,
                    size: CGSize(width: width, height: room.arcHeight),
                    shape: .oneHandArc,
                    dockSide: dockSide,
                    arcReach: room.arcReach,
                )
                let keys = Layout.boundingBox(of: result.placements)
                XCTAssertEqual(keys.width, room.arcReach, accuracy: 4, "\(dockSide) at \(width)")
                XCTAssertEqual(dockSide == .left ? keys.minX : width - keys.maxX, Layout.edgeMargin, accuracy: 2)
                XCTAssertGreaterThanOrEqual(result.rowRadii[0] - result.rowRadii[1], 39, "\(dockSide) at \(width)")
            }
        }
    }

    /// Phones held upright keep the one-handed dock's 80 %, and so does a small keyboard that floats on a large screen.
    func testArcReach_endsOnlyOnAWideKeyboard() {
        XCTAssertEqual(Layout.arcReach(keyboardWidth: 466, screenWidth: 466), .infinity)
        XCTAssertEqual(Layout.arcReach(keyboardWidth: 320, screenWidth: 1024), .infinity)
        XCTAssertEqual(Layout.arcReach(keyboardWidth: 626, screenWidth: 626), 320)
        // Never too narrow for its keys.
        XCTAssertEqual(Layout.arcReach(keyboardWidth: 560, screenWidth: 890), 240)
    }

    /// The same whatever the height: nothing stays free above the highest key but where the arc is as wide as it may be.
    func testOneHandArc_fillsItsArea() {
        for size in Self.sizes + Self.sidewaysPhones {
            let result = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc)
            let other = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .left)
            let bounds = Layout.boundingBox(of: result.placements).union(Layout.boundingBox(of: other.placements))
            XCTAssertEqual(bounds.minY, Layout.edgeMargin, accuracy: 1, "at \(size)")
            XCTAssertEqual(bounds.maxY, size.height - Layout.edgeMargin, accuracy: 0.5, "at \(size)")
        }
    }

    func testOneHandArc_leftHandMirrorsTheArcButNotTheKeyOrder() {
        for size in Self.sizes {
            let right = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .right)
            let left = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .left)
            XCTAssertEqual(right.placements.count, left.placements.count)
            let rightByID = Dictionary(uniqueKeysWithValues: right.placements.map { ($0.id, $0) })
            let leftByID = Dictionary(uniqueKeysWithValues: left.placements.map { ($0.id, $0) })
            // Rows whose key widths read the same both ways fill the same slots on both hands,
            // mirrored: the left hand's n-th key sits where the right hand's n-th from last is
            // mirrored to.
            for row in Self.page where row.map(\.width) == row.reversed().map(\.width) {
                for (index, key) in row.enumerated() {
                    let slot = rightByID[row[row.count - 1 - index].id]!
                    let placement = leftByID[key.id]!
                    XCTAssertEqual(placement.center.x, size.width - slot.center.x, accuracy: 0.001, "\(key.id)")
                    XCTAssertEqual(placement.center.y, slot.center.y, accuracy: 0.001, "\(key.id)")
                    XCTAssertEqual(placement.size.width, slot.size.width, accuracy: 0.001)
                    XCTAssertEqual(placement.size.height, slot.size.height, accuracy: 0.001)
                    XCTAssertEqual(placement.angle, -slot.angle, accuracy: 0.0001, "\(key.id)")
                    XCTAssertEqual(placement.row, slot.row)
                }
            }
            // Every key keeps its own size on both hands.
            for placement in right.placements {
                let mirror = leftByID[placement.id]!
                XCTAssertEqual(mirror.size.width, placement.size.width, accuracy: 0.001, "\(placement.id)")
                XCTAssertEqual(mirror.row, placement.row)
            }
            // The thumb's pivot is below the bottom corner on the hand's own side.
            let rightPivot = right.pivot!
            let leftPivot = left.pivot!
            XCTAssertEqual(leftPivot.x, size.width - rightPivot.x, accuracy: 0.001)
            XCTAssertEqual(leftPivot.y, rightPivot.y, accuracy: 0.001)
            XCTAssertLessThan(leftPivot.x, 3)
            XCTAssertGreaterThan(rightPivot.x, size.width - 3)
            XCTAssertEqual(left.rowRadii, right.rowRadii)
        }
    }

    func testOneHandArc_rowsReadLeftToRightOnBothHands() {
        for size in Self.sizes {
            for dockSide in [Layout.DockSide.left, .right] {
                let placements = Layout.layout(
                    rows: Self.page, size: size, shape: .oneHandArc, dockSide: dockSide,
                ).placements
                for (rowIndex, row) in Self.page.enumerated() {
                    let byX = placements.filter { $0.row == rowIndex }
                        .sorted { $0.center.x < $1.center.x }
                        .map(\.keyID)
                    XCTAssertEqual(byX, row.map(\.id), "row \(rowIndex), \(dockSide) at \(size)")
                }
                let bottom = placements.filter { $0.row == 4 }.sorted { $0.center.x < $1.center.x }
                XCTAssertEqual(bottom.first?.keyID, "123", "\(dockSide) at \(size)")
                XCTAssertEqual(bottom.last?.keyID, "return", "\(dockSide) at \(size)")
                let third = placements.filter { $0.row == 3 }.sorted { $0.center.x < $1.center.x }
                XCTAssertEqual(third.first?.keyID, "shift", "\(dockSide) at \(size)")
                XCTAssertEqual(third.last?.keyID, "backspace", "\(dockSide) at \(size)")
                let q = placements.first { $0.keyID == "q" }!
                let w = placements.first { $0.keyID == "w" }!
                let p = placements.first { $0.keyID == "p" }!
                XCTAssertLessThan(q.center.x, w.center.x)
                XCTAssertLessThan(w.center.x, p.center.x)
            }
        }
    }

    func testOneHandArc_leftHandKeysDoNotOverlap() {
        for size in Self.sizes {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .oneHandArc, dockSide: .left).placements
            for (index, first) in placements.enumerated() {
                for second in placements[(index + 1)...] {
                    XCTAssertFalse(Self.overlaps(first, second), "at \(size): \(first.id) overlaps \(second.id)")
                }
            }
        }
    }

    // MARK: - Setting

    func testShape_autoPicksByScreenAndKeyboardWidth() {
        let inner = CGSize(width: 626, height: 890)
        let outer = CGSize(width: 466, height: 678)
        let phone = CGSize(width: 393, height: 852)
        // Inner screen in portrait: the one-hand arc.
        XCTAssertEqual(Layout.shape(for: .auto, keyboardWidth: 626, screenSize: inner), .oneHandArc)
        // Inner screen in landscape: the fan split.
        XCTAssertEqual(
            Layout.shape(for: .auto, keyboardWidth: 890, screenSize: CGSize(width: 890, height: 626)),
            .fanSplit,
        )
        // Outer screen and phones: the smile in portrait; the outer screen's landscape is wide.
        XCTAssertEqual(Layout.shape(for: .auto, keyboardWidth: 466, screenSize: outer), .smile)
        XCTAssertEqual(Layout.shape(for: .auto, keyboardWidth: 393, screenSize: phone), .smile)
        XCTAssertEqual(
            Layout.shape(for: .auto, keyboardWidth: 678, screenSize: CGSize(width: 678, height: 466)),
            .fanSplit,
        )
        // A large portrait screen with a keyboard 700 pt and up: the fan split.
        XCTAssertEqual(
            Layout.shape(for: .auto, keyboardWidth: 768, screenSize: CGSize(width: 768, height: 1024)),
            .fanSplit,
        )
        // An iPad's floating keyboard is a phone's.
        XCTAssertEqual(Layout.shape(for: .auto, keyboardWidth: 320, screenSize: CGSize(width: 820, height: 1180)), .smile)
    }

    func testShape_explicitModesIgnoreTheSize() {
        let size = CGSize(width: 393, height: 852)
        XCTAssertNil(Layout.shape(for: .off, keyboardWidth: 393, screenSize: size))
        XCTAssertEqual(Layout.shape(for: .smile, keyboardWidth: 393, screenSize: size), .smile)
        XCTAssertEqual(Layout.shape(for: .fanSplit, keyboardWidth: 393, screenSize: size), .fanSplit)
        XCTAssertEqual(Layout.shape(for: .oneHandArc, keyboardWidth: 393, screenSize: size), .oneHandArc)
    }

    // MARK: - Helpers

    /// Whether two turned keys overlap by more than a hair (each shrunk by 0.5 pt a side):
    /// separating-axis test over both rectangles' edges.
    private static func overlaps(_ first: Layout.Placement, _ second: Layout.Placement) -> Bool {
        func shrunk(_ placement: Layout.Placement) -> [CGPoint] {
            var placement = placement
            placement.size = CGSize(
                width: max(0, placement.size.width - 1),
                height: max(0, placement.size.height - 1),
            )
            return Layout.corners(of: placement)
        }
        let a = shrunk(first)
        let b = shrunk(second)
        for polygon in [a, b] {
            for index in 0 ..< polygon.count {
                let start = polygon[index]
                let end = polygon[(index + 1) % polygon.count]
                let normal = CGPoint(x: end.y - start.y, y: start.x - end.x)
                let projectA = a.map { $0.x * normal.x + $0.y * normal.y }
                let projectB = b.map { $0.x * normal.x + $0.y * normal.y }
                if projectA.max()! <= projectB.min()! || projectB.max()! <= projectA.min()! {
                    return false
                }
            }
        }
        return true
    }
}

// MARK: - D + J by position

final class ErgonomicShapeTriggerRoleTests: XCTestCase {
    private func roles(_ table: [[KeyDef]]) -> [String: String] {
        let rows: [[String]] = table.map { row in row.compactMap(\.characterLabel) }
        return ErgonomicShaping.triggerRoles(typingRows: rows)
    }

    private func expect(_ table: [[KeyDef]], left: String, right: String, _ name: String) {
        let found: [String: String] = roles(table)
        XCTAssertEqual(found, [left: ErgonomicShaping.triggerKeys.left, right: ErgonomicShaping.triggerKeys.right], name)
    }

    func testTriggerRoles_findTheKeysInDAndJPlacesOnEveryLetterLayout() {
        expect(TaigiLayouts.Alphabetic.phahTaigi_iPhone, left: "d", right: "j", "PhahTaigi")
        expect(TaigiLayouts.Alphabetic.phahTaigi_withGlobe, left: "d", right: "j", "PhahTaigi with globe")
        expect(TaigiLayouts.Alphabetic.qwerty_TL_iPhone, left: "d", right: "j", "QWERTY TL")
        expect(TaigiLayouts.Alphabetic.qwerty_POJ_iPhone, left: "d", right: "j", "QWERTY POJ")
        expect(TaigiLayouts.Alphabetic.qwerty_English_iPhone, left: "d", right: "j", "QWERTY English")
        expect(TaigiLayouts.Alphabetic.moe1_TL_iPhone, left: "d", right: "j", "MOE1 TL")
        // Layouts with no D or J there still have the two keys under those fingers.
        expect(TaigiLayouts.Alphabetic.moe2_TL_iPhone, left: "n", right: "u", "MOE2 TL")
        expect(TaigiLayouts.Alphabetic.moe2_POJ_iPhone, left: "n", right: "u", "MOE2 POJ")
        expect(TaigiLayouts.Alphabetic.tps_iPhone, left: "ㄎ", right: "ㄠ", "TPS")
    }

    func testTriggerRoles_needAHomeRowWithBothPlaces() {
        XCTAssertEqual(ErgonomicShaping.triggerRoles(typingRows: []), [:])
        XCTAssertEqual(ErgonomicShaping.triggerRoles(typingRows: [["a", "s", "d", "f", "g", "h", "j"], []]), [:])
        XCTAssertEqual(ErgonomicShaping.triggerRoles(typingRows: [["a", "s", "d", "f", "g", "h"], [], []]), [:])
        XCTAssertEqual(ErgonomicShaping.triggerRoles(typingRows: [["a", "s", "x", "f", "g", "h", "x"], [], []]), [:])
    }
}
