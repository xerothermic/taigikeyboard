import CoreGraphics
import Foundation
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layout experiment (iOS only, not for upstream): the geometry of `ErgonomicLayout` on
/// a Tâi-lô-like letter page at the widths of a small iPhone (375 pt), the outer (466 pt) and
/// inner (626 pt) screens of a book-style foldable in portrait and the inner screen in landscape
/// (890 pt): every key inside the key area, no two keys overlapping, the arc's rows on their
/// circles, the smile's edges above its centre, the fan's halves mirrored. Plus the Auto rule and
/// the setting's storage.
final class ErgonomicLayoutTests: XCTestCase {
    private typealias Layout = ErgonomicLayout
    private typealias Key = ErgonomicLayout.Key

    private static let sizes = [
        CGSize(width: 375, height: 216),
        CGSize(width: 466, height: 260),
        CGSize(width: 626, height: 300),
        CGSize(width: 890, height: 320),
    ]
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
        for size in Self.sizes {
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
        for size in Self.sizes {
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
        for size in Self.sizes {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements
            let left = placements.filter { $0.angle > 0 }
            let right = placements.filter { $0.angle < 0 }
            XCTAssertEqual(left.count + right.count, placements.count)
            XCTAssertEqual(left.first?.angle ?? 0, Layout.fanAngle, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(Layout.fanAngle, 8 * .pi / 180)
            XCTAssertLessThanOrEqual(Layout.fanAngle, 12 * .pi / 180)
            // The halves sit in the bottom corners with room between them.
            let leftBounds = Layout.boundingBox(of: left)
            let rightBounds = Layout.boundingBox(of: right)
            XCTAssertLessThan(leftBounds.minX, 3)
            XCTAssertGreaterThan(rightBounds.maxX, size.width - 3)
            XCTAssertGreaterThan(rightBounds.minX - leftBounds.maxX, 10, "at \(size)")
            XCTAssertGreaterThan(leftBounds.maxY, size.height - 3)
        }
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

    func testFanSplit_growsEachHalfByFanGrowthFromTheGapAndKeepsTheHalvesApart() {
        XCTAssertGreaterThanOrEqual(Layout.fanGrowth, 1.1)
        XCTAssertLessThanOrEqual(Layout.fanGrowth, 1.15)
        for size in Self.sizes {
            let splitGap = Layout.fanSplitKeyboardGap(width: size.width)
            let gap = Layout.fanGap(width: size.width)
            XCTAssertLessThanOrEqual(gap, splitGap, "at \(size)")
            XCTAssertGreaterThanOrEqual(gap, min(splitGap, Layout.fanMinimumGap), "at \(size)")
            let placements = Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements
            let left = Layout.boundingBox(of: placements.filter { $0.angle > 0 })
            let right = Layout.boundingBox(of: placements.filter { $0.angle < 0 })
            // Each half's room: the split keyboard's half grown by fanGrowth, or up to the least gap.
            let splitRoom = (size.width - splitGap) / 2 - Layout.edgeMargin
            let room = (size.width - gap) / 2 - Layout.edgeMargin
            let leastGapRoom = (size.width - min(splitGap, Layout.fanMinimumGap)) / 2 - Layout.edgeMargin
            XCTAssertEqual(room, min(splitRoom * Layout.fanGrowth, leastGapRoom), accuracy: 0.001, "at \(size)")
            // The halves stay in their rooms: apart by the gap and inside the key area.
            XCTAssertLessThanOrEqual(left.maxX, Layout.edgeMargin + room + 0.5, "at \(size)")
            XCTAssertGreaterThanOrEqual(right.minX, size.width - Layout.edgeMargin - room - 0.5, "at \(size)")
            XCTAssertGreaterThanOrEqual(right.minX - left.maxX, gap - 1, "at \(size)")
            XCTAssertGreaterThan(left.width, room * 0.85, "at \(size): the half fills its room")
            XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(left.union(right)))
        }
        // The inner screen in landscape: the split keyboard's 290 pt gap left rooms of 299 pt.
        XCTAssertEqual(Layout.fanSplitKeyboardGap(width: 890), 290, accuracy: 0.001)
        XCTAssertEqual((890 - Layout.fanGap(width: 890)) / 2 - Layout.edgeMargin, 299 * Layout.fanGrowth, accuracy: 0.001)
        // The inner screen in portrait: down to the least gap.
        XCTAssertEqual(Layout.fanGap(width: 626), Layout.fanMinimumGap, accuracy: 0.001)
    }

    @MainActor
    func testFanSplit_drawsTheNumberAndSymbolPagesInTwoHalvesWithEveryKey() {
        let context = KeyboardContext(settings: KeyboardSettings())
        let service = CustomLayoutService()
        for keyboardType in [Keyboard.KeyboardType.numeric, .symbolic] {
            XCTAssertTrue(CustomLayoutService.isSplittable(keyboardType))
            context.keyboardType = keyboardType
            let entries = ErgonomicKeyboardView.entries(from: service.keyboardLayout(for: context).itemRows)
            let rows = entries.map { row in row.map { Key(id: $0.id, width: $0.width) } }
            XCTAssertFalse(rows.isEmpty, "\(keyboardType)")
            for size in Self.sizes[2...] {
                let placements = Layout.layout(rows: rows, size: size, shape: .fanSplit).placements
                XCTAssertEqual(Set(placements.map(\.keyID)), Set(rows.flatMap { $0.map(\.id) }), "\(keyboardType) at \(size)")
                for row in 0 ..< rows.count {
                    let keys = placements.filter { $0.row == row }
                    XCTAssertTrue(keys.contains { $0.angle > 0 }, "\(keyboardType) row \(row): left half")
                    XCTAssertTrue(keys.contains { $0.angle < 0 }, "\(keyboardType) row \(row): right half")
                }
                let bounds = Layout.boundingBox(of: placements)
                XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(bounds))
                for (index, first) in placements.enumerated() {
                    for second in placements[(index + 1)...] {
                        XCTAssertFalse(Self.overlaps(first, second), "\(keyboardType): \(first.id) overlaps \(second.id)")
                    }
                }
            }
        }
    }

    // MARK: - F + H shaping

    func testShaping_mapsCurvatureAndProgressBothWays() {
        typealias Shaping = ErgonomicShaping
        XCTAssertEqual(Shaping.curvature(forProgress: 0), 0)
        XCTAssertEqual(Shaping.curvature(forProgress: 1), Shaping.maximumCurvature)
        XCTAssertEqual(Shaping.curvature(forProgress: 2), Shaping.maximumCurvature)
        for curvature in [CGFloat(0), 0.5, 1, 2, 3] {
            XCTAssertEqual(Shaping.curvature(forProgress: Shaping.progress(forCurvature: curvature)), curvature, accuracy: 0.0001)
        }
        XCTAssertEqual(Shaping.startProgress(shape: .smile, curvature: 1) ?? -1, 1 / 3, accuracy: 0.0001)
        XCTAssertEqual(Shaping.startProgress(shape: .fanSplit, curvature: 1), 2)
        XCTAssertNil(Shaping.startProgress(shape: .oneHandArc, curvature: 1))
        XCTAssertEqual(Shaping.morphFraction(forProgress: 0.7), 0)
        XCTAssertEqual(Shaping.morphFraction(forProgress: 1.25), 0.25, accuracy: 0.0001)
        XCTAssertEqual(Shaping.morphFraction(forProgress: 2), 1)
    }

    func testShaping_spreadDeepensTheSmileAndReachesTheFanAfterAThirdOfTheWidth() {
        typealias Shaping = ErgonomicShaping
        let width: CGFloat = 626
        let start = Shaping.startProgress(shape: .smile, curvature: 1)!
        XCTAssertEqual(Shaping.progress(start: start, distanceChange: 0, width: width), start)
        let little = Shaping.progress(start: start, distanceChange: 0.1 * width, width: width)
        XCTAssertGreaterThan(little, start)
        XCTAssertFalse(Shaping.isFan(progress: little))
        // A still hold changes nothing.
        XCTAssertEqual(Shaping.progress(start: start, distanceChange: Shaping.stillDistance, width: width), start)
        XCTAssertEqual(Shaping.progress(start: 2, distanceChange: -Shaping.stillDistance, width: width), 2)
        // About 37% of the width apart: the fan.
        XCTAssertFalse(Shaping.isFan(progress: Shaping.progress(start: start, distanceChange: 0.34 * width, width: width)))
        XCTAssertTrue(Shaping.isFan(progress: Shaping.progress(start: start, distanceChange: 0.39 * width, width: width)))
        // Clamped to 0 … 2; pinching from the fan goes back to the smile, then flat.
        XCTAssertEqual(Shaping.progress(start: start, distanceChange: width, width: width), 2)
        XCTAssertFalse(Shaping.isFan(progress: Shaping.progress(start: 2, distanceChange: -0.2 * width, width: width)))
        XCTAssertEqual(Shaping.progress(start: 2, distanceChange: -width, width: width), 0)
        XCTAssertTrue(Shaping.isFlat(progress: 0))
        XCTAssertEqual(Shaping.settledProgress(1.6), 2)
        XCTAssertEqual(Shaping.settledProgress(1.4), 1)
        XCTAssertEqual(Shaping.settledProgress(0.5), 0.5)
        // The badge names the shape a lift would keep.
        XCTAssertEqual(Shaping.mode(forProgress: 0), .off)
        XCTAssertEqual(Shaping.badge(forProgress: 0), "Normal")
        XCTAssertEqual(Shaping.mode(forProgress: 0.4), .smile)
        XCTAssertEqual(Shaping.badge(forProgress: 1.4), "Smile")
        XCTAssertEqual(Shaping.mode(forProgress: 1.5), .fanSplit)
        XCTAssertEqual(Shaping.badge(forProgress: 2), "Fan split")
    }

    func testShaping_keysAreTheSmileAtItsCurvatureAndTheFanAtTheEnd() {
        for size in Self.sizes {
            for progress in [CGFloat(0), 1.0 / 3, 1] {
                let smile = Layout.layout(
                    rows: Self.page,
                    size: size,
                    shape: .smile,
                    smileCurvature: ErgonomicShaping.curvature(forProgress: progress),
                )
                XCTAssertEqual(Layout.shaped(rows: Self.page, size: size, progress: progress), smile, "\(progress) at \(size)")
            }
            // The default curvature is the smile as designed.
            XCTAssertEqual(
                Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: 1),
                Layout.layout(rows: Self.page, size: size, shape: .smile),
            )
            let fan = Layout.layout(rows: Self.page, size: size, shape: .fanSplit).placements
            let end = Layout.shaped(rows: Self.page, size: size, progress: 2).placements
            XCTAssertEqual(end.map(\.id), fan.map(\.id))
            for (morphed, target) in zip(end, fan) {
                XCTAssertEqual(morphed.center.x, target.center.x, accuracy: 0.001)
                XCTAssertEqual(morphed.center.y, target.center.y, accuracy: 0.001)
                XCTAssertEqual(morphed.angle, target.angle, accuracy: 0.0001)
                XCTAssertEqual(morphed.size.width, target.size.width, accuracy: 0.001)
            }
            // Half way: every key between where the deepest smile and the fan draw it.
            let deepest = Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: ErgonomicShaping.maximumCurvature)
                .placements
            let bySmileID = Dictionary(uniqueKeysWithValues: deepest.map { ($0.id, $0) })
            let half = Layout.shaped(rows: Self.page, size: size, progress: 1.5).placements
            for (morphed, target) in zip(half, fan) {
                let source = bySmileID[target.keyID]!
                XCTAssertEqual(morphed.center.x, (source.center.x + target.center.x) / 2, accuracy: 0.001)
                XCTAssertEqual(morphed.angle, (source.angle + target.angle) / 2, accuracy: 0.0001)
            }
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
        for curvature in [CGFloat(0), 3] {
            let placements = Layout.layout(rows: Self.page, size: size, shape: .smile, smileCurvature: curvature).placements
            let bounds = Layout.boundingBox(of: placements)
            XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(bounds))
        }
    }

    // MARK: - One-handed callout

    private typealias Callout = OneHandedModeCallout

    private static func cells(_ rows: [[Callout.CellState]]) -> [Callout.Cell] {
        rows.flatMap { $0.map(\.cell) }
    }

    private static func selected(_ rows: [[Callout.CellState]]) -> [Callout.Cell] {
        rows.flatMap { $0.filter(\.isSelected).map(\.cell) }
    }

    private static let shapeCells = ErgonomicShapeChoice.keyboardChoices.map { Callout.Cell.shape($0) }

    func testOneHandedCallout_normalKeyboardOnAWideKeyboardOffersSplitHandsAndShapes() {
        // 424 pt: the narrowest keyboard a split is offered on.
        let metrics = SplitKeyboardTrigger.Metrics(keyboardWidth: 424, screenSize: CGSize(width: 424, height: 900))
        let rows = Callout.cellRows(
            showsSplit: SplitKeyboardTrigger.canOfferSplit(metrics: metrics),
            isSplitActive: false,
            currentMode: .off,
            ergonomicShape: nil,
        )
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].map(\.cell), [.dismiss, .split, .hand(.left), .hand(.right)])
        XCTAssertEqual(rows[1].map(\.cell), Self.shapeCells)
        XCTAssertEqual(Self.selected(rows), [.shape(.normal)])
    }

    func testOneHandedCallout_narrowKeyboardHidesSplit() {
        let metrics = SplitKeyboardTrigger.Metrics(keyboardWidth: 375, screenSize: CGSize(width: 375, height: 812))
        let rows = Callout.cellRows(
            showsSplit: SplitKeyboardTrigger.canOfferSplit(metrics: metrics),
            isSplitActive: false,
            currentMode: .off,
            ergonomicShape: nil,
        )
        XCTAssertFalse(Self.cells(rows).contains(.split))
        XCTAssertTrue(Self.cells(rows).contains(.hand(.left)))
    }

    func testOneHandedCallout_highlightsOnlyTheDockedHandOrTheSplit() {
        let docked = Callout.cellRows(showsSplit: true, isSplitActive: false, currentMode: .left, ergonomicShape: nil)
        XCTAssertEqual(Self.selected(docked), [.hand(.left)])
        let split = Callout.cellRows(showsSplit: true, isSplitActive: true, currentMode: .off, ergonomicShape: nil)
        XCTAssertEqual(Self.selected(split), [.split])
    }

    func testOneHandedCallout_ergonomicShapesHideSplitAndHandsAndHighlightTheirShape() {
        let cases: [(Layout.Shape, OneHandedMode, ErgonomicShapeChoice)] = [
            (.smile, .off, .smile),
            (.fanSplit, .left, .fanSplit),
            (.oneHandArc, .left, .leftArc),
            (.oneHandArc, .right, .rightArc),
            (.oneHandArc, .off, .rightArc),
        ]
        for (shape, side, choice) in cases {
            let rows = Callout.cellRows(showsSplit: true, isSplitActive: true, currentMode: side, ergonomicShape: shape)
            XCTAssertEqual(Self.cells(rows), [.dismiss] + Self.shapeCells, "\(shape) \(side)")
            XCTAssertEqual(Self.selected(rows), [.shape(choice)], "\(shape) \(side)")
        }
    }

    func testShapeChoice_namesMatchTheModesAndTheBadge() {
        XCTAssertEqual(ErgonomicShapeChoice.allCases.map(\.name), ["Normal", "Smile", "Fan split", "Left arc", "Right arc", "Auto"])
        XCTAssertEqual(ErgonomicShapeChoice.keyboardChoices, [.normal, .smile, .fanSplit, .leftArc, .rightArc])
        for choice in ErgonomicShapeChoice.allCases {
            XCTAssertEqual(ErgonomicShapeChoice.current(mode: choice.mode, oneHandedMode: choice.side), choice)
        }
        XCTAssertEqual(ErgonomicShapeChoice.normal.name, ErgonomicShaping.badge(forProgress: 0))
        XCTAssertEqual(ErgonomicShapeChoice.smile.name, ErgonomicShaping.badge(forProgress: 0.5))
        XCTAssertEqual(ErgonomicShapeChoice.fanSplit.name, ErgonomicShaping.badge(forProgress: 2))
        XCTAssertEqual(ErgonomicShapeChoice.leftArc.side, .left)
        XCTAssertEqual(ErgonomicShapeChoice.fanSplit.side, .off)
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
                    XCTAssertEqual(distance, result.rowRadii[placement.row], accuracy: 0.01, "\(placement.id)")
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
    }

    func testShape_explicitModesIgnoreTheSize() {
        let size = CGSize(width: 393, height: 852)
        XCTAssertNil(Layout.shape(for: .off, keyboardWidth: 393, screenSize: size))
        XCTAssertEqual(Layout.shape(for: .smile, keyboardWidth: 393, screenSize: size), .smile)
        XCTAssertEqual(Layout.shape(for: .fanSplit, keyboardWidth: 393, screenSize: size), .fanSplit)
        XCTAssertEqual(Layout.shape(for: .oneHandArc, keyboardWidth: 393, screenSize: size), .oneHandArc)
    }

    func testMode_cyclesThroughEveryMode() {
        var mode = ErgonomicLayoutMode.off
        var seen: [ErgonomicLayoutMode] = []
        for _ in ErgonomicLayoutMode.allCases {
            seen.append(mode)
            mode = mode.next
        }
        XCTAssertEqual(mode, .off)
        XCTAssertEqual(seen, [.off, .smile, .fanSplit, .oneHandArc, .auto])
    }

    func testSetting_defaultsToOffAndRoundTrips() {
        let suiteName = "ErgonomicLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SharedSettings(userDefaults: defaults)

        XCTAssertEqual(settings.ergonomicLayoutMode, .off)
        settings.ergonomicLayoutMode = .oneHandArc
        XCTAssertEqual(settings.ergonomicLayoutMode, .oneHandArc)
        XCTAssertEqual(defaults.string(forKey: "ergonomicLayoutMode"), "oneHandArc")
        settings.resetToDefaults()
        XCTAssertEqual(settings.ergonomicLayoutMode, .off)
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
