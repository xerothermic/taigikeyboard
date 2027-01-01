import CoreGraphics
import Foundation
@testable import TaigiKeyboard
import XCTest

/// Touches on bent rows (ergonomic layouts, iOS only, not for upstream): every shape of a real letter
/// page, whose touch areas leave no dead strip between two keys, and the way back to the straight
/// keyboard, on which swipes and key presses are read.
final class BentKeysTests: XCTestCase {
    private typealias Layout = ErgonomicLayout

    /// A letter page with the key ids `ErgonomicKeyboardView` gives.
    private struct Page {
        let rows: [[Layout.Key]]
        /// The letters by key id.
        let letters: [String: String]

        /// `rooms`: whether the room beside a short row takes touches, as on a whole keyboard.
        init(_ keys: [[KeyDef]], rooms: Bool = true) {
            var letters: [String: String] = [:]
            let longest = keys.filter { row in row.allSatisfy { $0.characterLabel != nil } }.map(\.count).max() ?? 0
            rows = keys.enumerated().map { row, keys in
                let isShort = rooms && keys.count < longest && keys.allSatisfy { $0.characterLabel != nil }
                let drawn = keys.enumerated().map { column, key -> Layout.Key in
                    let id = "r\(row)k\(column + (isShort ? 1 : 0))"
                    switch key {
                    case let .char(character, _):
                        letters[id] = SwipeTypingKeys.letter(forCharacter: character)
                        return Layout.Key(id: id, width: .letters(1))
                    case .space:
                        return Layout.Key(id: id, width: .flexible)
                    default:
                        return Layout.Key(id: id, width: .fraction(0.13))
                    }
                }
                guard isShort else { return drawn }
                return [Layout.Key(id: "r\(row)k0", width: .room)] + drawn
                    + [Layout.Key(id: "r\(row)k\(keys.count + 1)", width: .room)]
            }
            self.letters = letters
        }

        func id(of letter: Character) -> String {
            guard let id = letters.first(where: { $0.value == String(letter) })?.key else {
                preconditionFailure("no key for \(letter)")
            }
            return id
        }
    }

    private struct Bend {
        let name: String
        let size: CGSize
        let page: Page
        let placements: [Layout.Placement]
        let keys: BentKeys

        init(_ page: Page, size: CGSize, shape: Layout.Shape, side: Layout.DockSide = .right, curvature: CGFloat = 1) {
            name = "\(shape) \(side) \(curvature) at \(Int(size.width))"
            self.size = size
            self.page = page
            placements = Layout.layout(
                rows: page.rows, size: size, shape: shape, dockSide: side, smileCurvature: curvature,
            ).placements
            keys = Layout.bentKeys(placements, rows: page.rows, size: size, letters: Set(page.letters.keys))
        }

        /// The middle of the key of `letter`; of one drawn twice, in the left half or the right one.
        func middle(of letter: Character, inRightHalf: Bool = false) -> CGPoint {
            let copies = placements.filter { $0.keyID == page.id(of: letter) }.sorted { $0.center.x < $1.center.x }
            return (inRightHalf ? copies.last : copies.first)?.center ?? .zero
        }
    }

    private static let english = Page(TaigiLayouts.Alphabetic.qwerty_English_iPhone)
    private static let phahTaigi = Page(TaigiLayouts.Alphabetic.phahTaigi_iPhone)
    private static let sizes = [
        CGSize(width: 375, height: 216), CGSize(width: 466, height: 260), CGSize(width: 626, height: 300),
    ]

    private static let bends: [Bend] = [english, phahTaigi].flatMap { page in
        sizes.flatMap { size in
            [Bend(page, size: size, shape: .flat)]
                + [0.5, 1, 2, 3].map { Bend(page, size: size, shape: .smile, curvature: $0) }
                + [0, 1, 3].map { Bend(page, size: size, shape: .fanSplit, curvature: $0) }
                + [Bend(page, size: size, shape: .oneHandArc, side: .left), Bend(page, size: size, shape: .oneHandArc)]
        }
    }

    /// The straight keyboard the keys go back to: where the middle of every key is.
    private static func straightMiddles(of bend: Bend) -> [String: CGPoint] {
        let placements = Layout.layout(rows: bend.page.rows, size: bend.size, shape: .flat).placements
        return Dictionary(uniqueKeysWithValues: placements.map { ($0.id, $0.center) })
    }

    private func assertEqual(
        _ point: CGPoint?, _ expected: CGPoint?, accuracy: CGFloat = 0.01, _ message: @autoclosure () -> String,
        file: StaticString = #filePath, line: UInt = #line,
    ) {
        guard let point, let expected else {
            XCTAssertEqual(point, expected, message(), file: file, line: line)
            return
        }
        XCTAssertEqual(point.x, expected.x, accuracy: accuracy, message(), file: file, line: line)
        XCTAssertEqual(point.y, expected.y, accuracy: accuracy, message(), file: file, line: line)
    }

    // MARK: - Touch areas

    private static func corner(_ x: CGFloat, _ y: CGFloat, of key: Layout.Placement) -> CGPoint {
        CGPoint(
            x: key.center.x + x * cos(key.angle) - y * sin(key.angle),
            y: key.center.y + x * sin(key.angle) + y * cos(key.angle),
        )
    }

    /// Where `point` is from the middle of `key`, along the sides of the key.
    private static func offset(of point: CGPoint, from key: Layout.Placement) -> (x: CGFloat, y: CGFloat) {
        let (x, y) = (point.x - key.center.x, point.y - key.center.y)
        return (x * cos(key.angle) + y * sin(key.angle), y * cos(key.angle) - x * sin(key.angle))
    }

    private static func distance(from point: CGPoint, to key: Layout.Placement) -> CGFloat {
        let offset = offset(of: point, from: key)
        return hypot(max(abs(offset.x) - key.size.width / 2, 0), max(abs(offset.y) - key.size.height / 2, 0))
    }

    private static func takes(_ key: Layout.Placement, _ reach: Layout.Reach, _ point: CGPoint) -> Bool {
        let offset = offset(of: point, from: key)
        return offset.x >= -key.size.width / 2 - reach.left && offset.x <= key.size.width / 2 + reach.right
            && offset.y >= -key.size.height / 2 - reach.top && offset.y <= key.size.height / 2 + reach.bottom
    }

    /// Nine points along each side of `key`, `distance` outside of it.
    private static func points(around key: Layout.Placement, at distance: CGFloat) -> [CGPoint] {
        let (x, y) = (key.size.width / 2 + distance, key.size.height / 2 + distance)
        return stride(from: CGFloat(-1), through: 1, by: 0.25).flatMap { share in
            [(share * x, -y), (share * x, y), (-x, share * y), (x, share * y)]
                .map { corner($0.0, $0.1, of: key) }
        }
    }

    /// Between two keys up to 4 pt apart: 1.5 pt beside the one and up to 2.5 pt beside the other.
    func testTouchAreas_leaveNoDeadStripBetweenTheKeys() {
        for bend in Self.bends {
            let reaches = Layout.reaches(of: bend.placements, in: bend.size)
            let area = CGRect(origin: .zero, size: bend.size)
            for key in bend.placements {
                for point in Self.points(around: key, at: 1.5) where area.contains(point) {
                    guard let other = bend.placements.first(where: { $0.id != key.id && Self.distance(from: point, to: $0) <= 2.5 })
                    else { continue }
                    XCTAssertTrue(
                        bend.placements.contains { Self.takes($0, reaches[$0.id] ?? Layout.Reach(), point) },
                        "\(bend.name): dead spot between \(key.id) and \(other.id) at \(point)",
                    )
                }
            }
        }
    }

    /// Two turned keys lie closer together at one end than at the other. A touch on a key stays that key's, but for
    /// the 5 pt at its edge, most of which are around its cap.
    func testTouchAreas_keepOffTheOtherKeys() {
        for bend in Self.bends {
            let reaches = Layout.reaches(of: bend.placements, in: bend.size)
            for key in bend.placements {
                for point in Self.points(around: key, at: -5) {
                    for other in bend.placements where other.id != key.id {
                        XCTAssertFalse(
                            Self.takes(other, reaches[other.id] ?? Layout.Reach(), point),
                            "\(bend.name): \(other.id) reaches into \(key.id) at \(point)",
                        )
                    }
                }
            }
        }
    }

    // MARK: - A finger on a key

    func testPlace_ofTheMiddleOfAKeyIsTheMiddleOfTheStraightKey() {
        for bend in Self.bends {
            let middles = Self.straightMiddles(of: bend)
            for key in bend.placements {
                assertEqual(bend.keys.place(of: key.center), middles[key.keyID], "\(bend.name): \(key.id)")
            }
        }
    }

    func testPlace_isTheSamePlaceOfTheStraightKey() {
        let bend = Bend(Self.english, size: CGSize(width: 466, height: 260), shape: .fanSplit)
        // 466 points for ten letters, 260 for five rows; a straight key is the key with the 1 pt gap around it.
        let straight = (width: CGFloat(46.6), height: CGFloat(52))
        for letter in "qprzm" {
            guard let key = bend.placements.first(where: { $0.keyID == Self.english.id(of: letter) }),
                  let middle = Self.straightMiddles(of: bend)[key.keyID]
            else { return XCTFail("no \(letter)") }
            let point = Self.corner(key.size.width * 0.3, -key.size.height * 0.4, of: key)
            let expected = CGPoint(x: middle.x + straight.width * 0.3, y: middle.y - straight.height * 0.4)
            assertEqual(bend.keys.place(of: point), expected, "\(letter)")
        }
    }

    /// The same key types and takes the touch: no touch on a key is read as one on its neighbour.
    func testPlace_staysOnTheKeyAtItsEdges() {
        for bend in Self.bends {
            let straight = bend.keys.rows.joined().map(\.straight)
            for key in bend.placements {
                let (halfWidth, halfHeight) = (key.size.width / 2, key.size.height / 2)
                for (x, y) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(CGFloat, CGFloat)] {
                    // A hair inside: the corners of two turned keys may overlap by that.
                    let point = Self.corner(x * (halfWidth - 1), y * (halfHeight - 1), of: key)
                    guard let place = bend.keys.place(of: point), let middle = Self.straightMiddles(of: bend)[key.keyID]
                    else { return XCTFail("\(bend.name): \(key.id) takes no touch at its corner") }
                    let under = straight.first { frame in
                        SwipePath.key(at: place, of: [SwipePath.Key(letter: "", frame: frame)]) != nil
                    }
                    XCTAssertEqual(under?.midX ?? 0, middle.x, accuracy: 0.01, "\(bend.name): \(key.id)")
                    XCTAssertEqual(under?.midY ?? 0, middle.y, accuracy: 0.01, "\(bend.name): \(key.id)")
                }
            }
        }
    }

    func testPlace_isNilFarFromTheKeys() {
        let arc = Bend(Self.english, size: CGSize(width: 626, height: 300), shape: .oneHandArc)
        XCTAssertNil(arc.keys.place(of: CGPoint(x: 40, y: 20)), "beside an arc on the right")
        XCTAssertNotNil(arc.keys.key(at: arc.middle(of: "p")))
    }

    func testKey_hasTheSizeItIsDrawnWith() {
        let arc = Bend(Self.english, size: CGSize(width: 626, height: 300), shape: .oneHandArc)
        let drawn = arc.placements.first { $0.keyID == Self.english.id(of: "k") }
        XCTAssertEqual(arc.keys.key(at: arc.middle(of: "k"))?.size, drawn?.size)
    }

    // MARK: - A swipe

    /// A finger's way over `points`, a sample every `step` points.
    private static func samples(over points: [CGPoint], step: CGFloat = 1) -> [SwipePath.Sample] {
        var way = [points[0]]
        for (start, end) in zip(points, points.dropFirst()) {
            let count = max(1, Int(hypot(end.x - start.x, end.y - start.y) / step))
            for index in 1 ... count {
                let share = CGFloat(index) / CGFloat(count)
                way.append(CGPoint(x: start.x + share * (end.x - start.x), y: start.y + share * (end.y - start.y)))
            }
        }
        return way.enumerated().map { SwipePath.Sample(point: $1, time: TimeInterval($0) / 120) }
    }

    func testSwipe_passesTheMiddleOfEveryKeyItPassedTheMiddleOf() {
        for bend in Self.bends {
            let middles = Self.straightMiddles(of: bend)
            for word in ["people", "hope", "typing", "zebra", "quick", "small"] {
                let letters = Array(word).filter { bend.page.letters.values.contains(String($0)) }
                let way = letters.map { bend.middle(of: $0) }
                let samples = Self.samples(over: way)
                let straight = bend.keys.straightened(samples)
                XCTAssertEqual(straight.map(\.time), samples.map(\.time))
                for (letter, middle) in zip(letters, way) where !"gv".contains(letter) {
                    let index = samples.firstIndex { hypot($0.point.x - middle.x, $0.point.y - middle.y) < 0.001 }
                    assertEqual(
                        index.map { straight[$0].point }, middles[bend.page.id(of: letter)], accuracy: 0.05,
                        "\(bend.name): \(letter) of \(word)",
                    )
                }
            }
        }
    }

    /// The finger never jumps on the straight keyboard: what it goes there in a step stays near what it goes on the
    /// bent keys, across rows, over the gap of the fan and over both copies of a key.
    func testSwipe_goesOnEvenly() {
        for bend in Self.bends {
            for word in ["ty", "gh", "fh", "vb", "tv", "cy", "bt", "ug", "al", "pz", "qm", "tgvygb"] {
                let letters = Array(word).filter { bend.page.letters.values.contains(String($0)) }
                guard letters.count > 1 else { continue }
                let way = letters.enumerated().map { bend.middle(of: $1, inRightHalf: !$0.isMultiple(of: 2)) }
                let straight = bend.keys.straightened(Self.samples(over: way))
                for (first, second) in zip(straight, straight.dropFirst()) {
                    let step = hypot(second.point.x - first.point.x, second.point.y - first.point.y)
                    XCTAssertLessThan(step, 3, "\(bend.name): \(word) at \(first.point)")
                }
            }
        }
    }

    func testSwipe_overBothCopiesOfAKeyGoesOnceOverTheKey() {
        let bend = Bend(Self.english, size: CGSize(width: 466, height: 260), shape: .fanSplit)
        let middles = Self.straightMiddles(of: bend)
        func middle(_ letter: Character) -> CGPoint {
            middles[bend.page.id(of: letter)] ?? .zero
        }
        // f, over both keys of g, to h: once from left to right.
        let across = bend.keys.straightened(Self.samples(over: [
            bend.middle(of: "f"), bend.middle(of: "g"), bend.middle(of: "g", inRightHalf: true), bend.middle(of: "h"),
        ]))
        for (first, second) in zip(across, across.dropFirst()) {
            XCTAssertGreaterThan(second.point.x, first.point.x - 0.05)
        }
        assertEqual(across.first?.point, middle("f"), "f")
        assertEqual(across.last?.point, middle("h"), "h")
        // From one copy to the other key's neighbour, and from a neighbour to the far copy: the swipe begins and ends in
        // the middle of the key.
        let fromLeftCopy = bend.keys.straightened(Self.samples(over: [
            bend.middle(of: "g"), bend.middle(of: "g", inRightHalf: true), bend.middle(of: "h"),
        ]))
        assertEqual(fromLeftCopy.first?.point, middle("g"), "g")
        let toRightCopy = bend.keys.straightened(Self.samples(over: [
            bend.middle(of: "f"), bend.middle(of: "g"), bend.middle(of: "g", inRightHalf: true),
        ]))
        assertEqual(toRightCopy.last?.point, middle("g"), "g")
        // Only onto one copy and back: the middle of the key is reached.
        for inRightHalf in [false, true] {
            let neighbour: Character = inRightHalf ? "h" : "f"
            let back = bend.keys.straightened(Self.samples(over: [
                bend.middle(of: neighbour), bend.middle(of: "g", inRightHalf: inRightHalf), bend.middle(of: neighbour),
            ]))
            let nearest = back.map { hypot($0.point.x - middle("g").x, $0.point.y - middle("g").y) }.min()
            XCTAssertEqual(nearest ?? .infinity, 0, accuracy: 0.05)
        }
    }

    func testSwipe_onTheStraightKeyboardStaysAsItIs() {
        let bend = Bend(Self.english, size: CGSize(width: 466, height: 260), shape: .flat)
        let samples = Self.samples(over: "quick".map { bend.middle(of: $0) } + [CGPoint(x: 20, y: 200)], step: 5)
        for (sample, straight) in zip(samples, bend.keys.straightened(samples)) {
            assertEqual(straight.point, sample.point, accuracy: 1, "\(sample.point)")
        }
    }

    func testMoved_movesTheDrawnAndTheStraightKeys() {
        let bend = Bend(Self.english, size: CGSize(width: 466, height: 260), shape: .smile)
        let point = bend.middle(of: "k")
        let place = bend.keys.place(of: point) ?? .zero
        assertEqual(
            bend.keys.moved(to: CGPoint(x: 7, y: 44)).place(of: CGPoint(x: point.x + 7, y: point.y + 44)),
            CGPoint(x: place.x + 7, y: place.y + 44), "moved",
        )
    }
}
