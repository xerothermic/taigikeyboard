import CoreGraphics
@testable import TaigiKeyboard
import XCTest

/// Where the cells of a long-press callout are, and how KeyboardKit is told of one. `KeyboardRealTouchTests` has real
/// fingers on real callouts.
final class CalloutCellsTests: XCTestCase {
    /// Above a key that is 44 points wide, as on a phone of 440, with 3 on either side of its cap: cells of 38.
    private func cells(_ count: Int = 9, isLeading: Bool = true) -> CalloutCells {
        CalloutCells(keyWidth: 44, inset: 3, count: count, isLeading: isLeading)
    }

    func testCells_toTheRight_beginAtTheCapsLeftEdge() {
        // 3…41, 41…79, 79…117, …, 307…345.
        for (x, index) in [(41.5, 1), (78.5, 1), (79.5, 2), (116.5, 2), (193.5, 5), (307.5, 8), (344.5, 8)] as [(CGFloat, Int)] {
            XCTAssertEqual(cells().index(at: x, from: 22), index, "\(x)")
        }
    }

    func testCells_toTheLeft_beginAtTheCapsRightEdge() {
        // 41…3, 3…-35, -35…-73, …, -263…-301.
        for (x, index) in [(2.5, 1), (-34.5, 1), (-35.5, 2), (-72.5, 2), (-149.5, 5), (-263.5, 8), (-300.5, 8)] as [(CGFloat, Int)] {
            XCTAssertEqual(cells(isLeading: false).index(at: x, from: 22), index, "\(x)")
        }
    }

    func testFingerPastTheRow_staysAtItsEnd() {
        XCTAssertEqual(cells(4).index(at: 500, from: 22), 3)
        XCTAssertEqual(cells(4).index(at: -500, from: 22), 0)
        XCTAssertEqual(cells(4, isLeading: false).index(at: -500, from: 22), 3)
        XCTAssertEqual(cells(4, isLeading: false).index(at: 500, from: 22), 0)
        XCTAssertEqual(cells(1).index(at: 500, from: 22), 0)
    }

    /// At 43 the finger is above the second cell. It gets it once it has gone somewhere.
    func testFingerThatRests_hasTheFirstCell() {
        XCTAssertEqual(cells().index(at: 43, from: 43), 0)
        XCTAssertEqual(cells().index(at: 52.9, from: 43), 0)
        XCTAssertEqual(cells().index(at: 53, from: 43), 1)
        XCTAssertEqual(cells(isLeading: false).index(at: -8.9, from: 1), 0)
        XCTAssertEqual(cells(isLeading: false).index(at: -9, from: 1), 1)
    }

    /// Of a wide key, as on a phone that lies on its side: 3…53, 53…103.
    func testCells_areAtMostFiftyWide() {
        let cells = CalloutCells(keyWidth: 80, inset: 3, count: 5, isLeading: true)
        XCTAssertEqual(cells.index(at: 52, from: 40), 0)
        XCTAssertEqual(cells.index(at: 54, from: 40), 1)
        XCTAssertEqual(cells.index(at: 104, from: 40), 2)
        let toTheLeft = CalloutCells(keyWidth: 80, inset: 3, count: 5, isLeading: false)
        XCTAssertEqual(toTheLeft.index(at: 28, from: 40), 0)
        XCTAssertEqual(toTheLeft.index(at: 26, from: 40), 1)
    }

    func testKeyWithoutASize_hasTheFirstCellOnly() {
        XCTAssertEqual(CalloutCells(keyWidth: 0, inset: 3, count: 5, isLeading: true).index(at: 100, from: 0), 0)
    }

    /// KeyboardKit 9.9, `CalloutContext.updateSecondaryActionsSelection(with:)`, without the checks before it.
    private func pickOfKeyboardKit(at x: CGFloat, in cells: CalloutCells, scale: CGFloat) -> Int {
        let step = max(20, scale * min(cells.keyWidth, 50))
        return cells.isLeading ? Int(x / step) : Int(abs(x - step) / step)
    }

    func testPlace_isWhereKeyboardKitPicksThatCell() {
        for isLeading in [true, false] {
            for (keyWidth, scale) in [(44, 0.8), (46.6, 0.8), (80, 0.8), (22, 0.8), (44, 1)] as [(CGFloat, CGFloat)] {
                let cells = CalloutCells(keyWidth: keyWidth, inset: 3, count: 9, isLeading: isLeading)
                for index in 0 ..< 9 {
                    let x = cells.place(picking: index, scale: scale)
                    XCTAssertEqual(pickOfKeyboardKit(at: x, in: cells, scale: scale), index, "\(keyWidth) \(scale) \(isLeading)")
                }
            }
        }
    }
}
