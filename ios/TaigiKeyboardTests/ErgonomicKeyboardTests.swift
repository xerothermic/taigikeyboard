import CoreGraphics
import Foundation
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Ergonomic layouts (iOS only, not for upstream): the keyboard's own pages as the geometry takes them, the callout
/// that picks a shape and the settings that keep it.
@MainActor
final class ErgonomicKeyboardTests: XCTestCase {
    private typealias Callout = OneHandedModeCallout

    // MARK: - Pages

    private func page(_ keyboardType: Keyboard.KeyboardType) -> ErgonomicPage {
        let context = KeyboardContext(settings: KeyboardSettings())
        context.keyboardType = keyboardType
        return ErgonomicPage(CustomLayoutService().keyboardLayout(for: context).itemRows)
    }

    private func withSettings<Result>(
        _ inputMode: InputMode, _ layout: KeyboardLayoutType, _ body: () throws -> Result,
    ) rethrows -> Result {
        let settings = SharedSettings.shared
        let (savedMode, savedLayout) = (settings.inputMode, settings.keyboardLayoutType)
        defer {
            settings.keyboardLayoutType = savedLayout
            settings.inputMode = savedMode
        }
        settings.inputMode = inputMode
        settings.keyboardLayoutType = layout
        return try body()
    }

    func testPage_ofLetters_knowsTheLettersAndTheTwoKeysThatShapeIt() {
        withSettings(.english, .qwerty) {
            let page = page(.alphabetic)
            XCTAssertEqual(page.letters.count, 26)
            XCTAssertEqual(page.shapingKeys, [.character("d"), .character("j")])
        }
    }

    func testPage_everyKeyIsThereWithItsOwnId() {
        for keyboardType in [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic] {
            let context = KeyboardContext(settings: KeyboardSettings())
            context.keyboardType = keyboardType
            let itemRows = CustomLayoutService().keyboardLayout(for: context).itemRows
            let page = ErgonomicPage(itemRows)
            let ids = page.rows.joined().map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "\(keyboardType)")
            XCTAssertEqual(
                ids.compactMap { page.item(of: $0)?.action },
                itemRows.joined().map(\.action),
                "\(keyboardType)",
            )
        }
    }

    /// Only a page of letters has keys in D's and J's places: two fingers on the digits type.
    func testPage_ofDigits_hasNoLetters() {
        XCTAssertTrue(page(.numeric).letters.isEmpty)
        XCTAssertTrue(page(.symbolic).letters.isEmpty)
    }

    func testFanSplit_drawsTheNumberAndSymbolPagesInTwoHalvesWithEveryKey() {
        let sizes = [CGSize(width: 626, height: 300), CGSize(width: 890, height: 320)]
        for keyboardType in [Keyboard.KeyboardType.numeric, .symbolic] {
            XCTAssertTrue(CustomLayoutService.isSplittable(keyboardType))
            let rows = page(keyboardType).rows
            XCTAssertFalse(rows.isEmpty, "\(keyboardType)")
            // The room beside a short row is no key.
            let keys = Set(rows.joined().filter { $0.width != .room }.map(\.id))
            for size in sizes {
                let placements = ErgonomicForm.at(.fanSplit, side: .right, curvature: 1).placements(of: rows, in: size)
                XCTAssertEqual(Set(placements.map(\.keyID)), keys, "\(keyboardType) at \(size)")
                for row in rows.indices {
                    let keys = placements.filter { $0.row == row }
                    XCTAssertTrue(keys.contains { $0.angle > 0 }, "\(keyboardType) row \(row): left half")
                    XCTAssertTrue(keys.contains { $0.angle < 0 }, "\(keyboardType) row \(row): right half")
                }
                let bounds = ErgonomicLayout.boundingBox(of: placements)
                XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(bounds))
            }
        }
    }

    // MARK: - Callout

    private static let shapeCells = ErgonomicShapeChoice.keyboardChoices.map { Callout.Cell.shape($0) }

    private func selected(_ cells: [Callout.CellState]) -> [Callout.Cell] {
        cells.filter(\.isSelected).map(\.cell)
    }

    func testCallout_onTheNormalKeyboard_offersSplitHandsAndShapes() {
        for (showsSplit, split) in [(true, [Callout.Cell.split]), (false, [])] {
            let cells = Callout.cells(
                showsSplit: showsSplit, isSplitActive: false, currentMode: .off, ergonomicShape: nil,
            )
            XCTAssertEqual(cells.map(\.cell), [.dismiss] + split + [.hand(.left), .hand(.right)] + Self.shapeCells)
            XCTAssertEqual(selected(cells), [.shape(.normal)])
        }
    }

    func testCallout_highlightsOnlyTheDockedHandOrTheSplit() {
        let docked = Callout.cells(showsSplit: true, isSplitActive: false, currentMode: .left, ergonomicShape: nil)
        XCTAssertEqual(selected(docked), [.hand(.left)])
        let split = Callout.cells(showsSplit: true, isSplitActive: true, currentMode: .off, ergonomicShape: nil)
        XCTAssertEqual(selected(split), [.split])
    }

    func testCallout_inAShape_hidesSplitAndHandsAndHighlightsTheShape() {
        let cases: [(ErgonomicLayout.Shape, OneHandedMode, ErgonomicShapeChoice)] = [
            (.smile, .off, .smile),
            (.fanSplit, .off, .fanSplit),
            (.oneHandArc, .left, .leftArc),
            (.oneHandArc, .right, .rightArc),
        ]
        for (shape, side, choice) in cases {
            let cells = Callout.cells(showsSplit: true, isSplitActive: true, currentMode: side, ergonomicShape: shape)
            XCTAssertEqual(cells.map(\.cell), [.dismiss] + Self.shapeCells, "\(choice)")
            XCTAssertEqual(selected(cells), [.shape(choice)], "\(choice)")
        }
    }

    /// The GoodTaigi grid docks to a hand, and does not bend.
    func testCallout_overKeysThatDoNotBend_offersNoShape() {
        let cells = Callout.cells(
            showsSplit: false, isSplitActive: false, currentMode: .left, ergonomicShape: nil, offersShapes: false,
        )
        XCTAssertEqual(cells.map(\.cell), [.dismiss, .hand(.left), .hand(.right)])
        XCTAssertEqual(selected(cells), [.hand(.left)])
    }

    /// The five rows of keys of a phone held sideways are 174 points high, 148 with the lowest Key Height. The callout is
    /// over them, and nothing is drawn below the keyboard.
    func testCallout_overLowKeys_hasTwoRows() {
        typealias Grid = Callout.GridShape
        let padding = 2 * Callout.Metrics.calloutPadding
        for height in [174, 148] as [CGFloat] {
            for (count, columns) in [(6, 3), (7, 4), (8, 4), (9, 5)] {
                let grid = Callout.gridShape(cellCount: count, availableWidth: 300, availableHeight: height - padding)
                XCTAssertEqual(grid, Grid(rows: 2, columns: columns), "\(count) cells over \(height) pt")
                let rows = CGFloat(grid.rows)
                let cells = rows * Callout.Metrics.cellMinHeight + (rows - 1) * Callout.Metrics.cellSpacing
                XCTAssertLessThanOrEqual(cells + padding, height)
            }
        }
        // The three rows of an upright phone.
        XCTAssertEqual(
            Callout.gridShape(cellCount: 8, availableWidth: 300, availableHeight: 3 * 56 + 2 * 4),
            Grid(rows: 3, columns: 3),
        )
    }

    func testCallout_gridHoldsEveryCellAndLeavesNoRowEmpty() {
        typealias Grid = Callout.GridShape
        let (narrow, wide): (CGFloat, CGFloat) = (300, 600)
        // A shape's callout: Dismiss and the five shapes.
        XCTAssertEqual(Callout.gridShape(cellCount: 6, availableWidth: wide), Grid(rows: 2, columns: 3))
        XCTAssertEqual(Callout.gridShape(cellCount: 6, availableWidth: narrow), Grid(rows: 3, columns: 2))
        // The normal keyboard's, with Split and without.
        XCTAssertEqual(Callout.gridShape(cellCount: 9, availableWidth: narrow), Grid(rows: 3, columns: 3))
        XCTAssertEqual(Callout.gridShape(cellCount: 8, availableWidth: wide), Grid(rows: 3, columns: 3))
        XCTAssertEqual(Callout.gridShape(cellCount: 0, availableWidth: wide), Grid(rows: 0, columns: 0))
        for count in 1 ... 12 {
            for width in [narrow, wide] {
                let grid = Callout.gridShape(cellCount: count, availableWidth: width)
                XCTAssertGreaterThanOrEqual(grid.rows * grid.columns, count, "\(count) at \(width)")
                XCTAssertGreaterThan(count, (grid.rows - 1) * grid.columns, "\(count) at \(width)")
            }
        }
    }
}
