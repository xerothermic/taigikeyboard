// Ergonomic layout EXPERIMENT (iOS only, not for upstream): where each key of the letter page
// sits when the rows are bent for the thumbs, aimed at a book-style foldable iPhone (outer
// screen ~466 × 678 pt, inner screen ~626 × 890 pt). Pure geometry, no UI: given the
// rows (key ids and widths), the key area's size, the shape and the docked side, it returns each
// key's centre, size and rotation. `ErgonomicKeyboardView` draws and animates the keys there.
//
// - Smile: whole rows bowed down in the middle (edges raised along a parabola), each key turned to
//   the curve's tangent.
// - Fan split: the rows split like the split keyboard (`SplitKeyboardLayout.halfRanges`), each half
//   turned about its bottom outer corner toward its thumb and pushed into its bottom corner.
// - One-hand arc: every row on a circle around one thumb pivot below the docked side's bottom
//   corner, top row outermost, keys at equal angle steps and turned to face the pivot.

import CoreGraphics
import Foundation

/// The stored experiment setting. Raw values are the stored strings.
enum ErgonomicLayoutMode: String, CaseIterable {
    case off
    case smile
    case fanSplit
    case oneHandArc
    case auto

    /// The mode after this one, for the cycling button in the keyboard.
    var next: ErgonomicLayoutMode {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }

    /// English names: the experiment has no translations.
    var displayName: String {
        switch self {
        case .off: "Normal"
        case .smile: "Smile"
        case .fanSplit: "Fan split"
        case .oneHandArc: "One-hand arc"
        case .auto: "Auto"
        }
    }
}

/// The shapes offered by name, the same in the Settings picker, the keyboard button's callout
/// (without Auto) and the F + H badge: a stored mode plus, for the one-hand arc, its hand (the
/// one-handed side setting, which the arc follows).
enum ErgonomicShapeChoice: CaseIterable, Hashable {
    case normal
    case smile
    case fanSplit
    case leftArc
    case rightArc
    case auto

    /// The choices in the keyboard's callout: Auto resolves by size, so the keyboard offers
    /// the shapes themselves.
    static let keyboardChoices: [ErgonomicShapeChoice] = [.normal, .smile, .fanSplit, .leftArc, .rightArc]

    var mode: ErgonomicLayoutMode {
        switch self {
        case .normal: .off
        case .smile: .smile
        case .fanSplit: .fanSplit
        case .leftArc, .rightArc: .oneHandArc
        case .auto: .auto
        }
    }

    /// The one-handed side the choice stores: the arc's hand; `.off` for the others, so the
    /// normal keyboard is not left docked to a side the arc set.
    var side: OneHandedMode {
        switch self {
        case .leftArc: .left
        case .rightArc: .right
        case .normal, .smile, .fanSplit, .auto: .off
        }
    }

    /// English names, like the rest of the experiment.
    var name: String {
        switch self {
        case .normal: ErgonomicLayoutMode.off.displayName
        case .smile: ErgonomicLayoutMode.smile.displayName
        case .fanSplit: ErgonomicLayoutMode.fanSplit.displayName
        case .leftArc: "Left arc"
        case .rightArc: "Right arc"
        case .auto: ErgonomicLayoutMode.auto.displayName
        }
    }

    var systemImageName: String {
        switch self {
        case .normal: "keyboard"
        case .smile: "face.smiling"
        case .fanSplit: "hand.raised.fingers.spread"
        case .leftArc: "arrow.turn.up.left"
        case .rightArc: "arrow.turn.up.right"
        case .auto: "wand.and.stars"
        }
    }

    /// The choice the stored settings make (the arc's hand from the one-handed side, the
    /// right hand while that is off).
    static func current(mode: ErgonomicLayoutMode, oneHandedMode: OneHandedMode) -> ErgonomicShapeChoice {
        switch mode {
        case .off: .normal
        case .smile: .smile
        case .fanSplit: .fanSplit
        case .oneHandArc: oneHandedMode == .left ? .leftArc : .rightArc
        case .auto: .auto
        }
    }
}

enum ErgonomicLayout {
    // MARK: - Types

    /// The geometry the keys are laid out with. `flat` is the ordinary keyboard: the keys start
    /// from it when the experiment turns on, so they visibly bend into place.
    enum Shape: Equatable {
        case flat
        case smile
        case fanSplit
        case oneHandArc
    }

    /// The side the one-hand arc's thumb is on.
    enum DockSide: Equatable {
        case left
        case right
    }

    /// How wide a key is, in the terms `LayoutConverter` builds the rows with.
    enum KeyWidth: Equatable {
        /// In letter keys (KeyboardKit `.input` / `.inputPercentage`).
        case letters(CGFloat)
        /// A share of the whole row (KeyboardKit `.percentage`).
        case fraction(CGFloat)
        /// Takes what the row leaves (KeyboardKit `.available`, the space bar).
        case flexible
    }

    struct Key: Equatable {
        var id: String
        var width: KeyWidth
    }

    /// Where one key is drawn: `center` and `size` in the key area's coordinates (origin top left,
    /// y down), `angle` in radians, clockwise positive (SwiftUI `rotationEffect`), about the centre.
    struct Placement: Equatable {
        /// Unique per drawn key: the key's id, plus `repeatSuffix` for the copy of a key repeated
        /// in both halves of a fan row.
        var id: String
        /// The id of the key this draws (`Key.id`).
        var keyID: String
        var row: Int
        var center: CGPoint
        var size: CGSize
        var angle: CGFloat
    }

    struct Result: Equatable {
        var placements: [Placement]
        /// The one-hand arc's thumb pivot; nil for the other shapes.
        var pivot: CGPoint?
        /// The one-hand arc's radius of each row (index = row); empty for the other shapes.
        var rowRadii: [CGFloat]
    }

    // MARK: - Tuning

    /// Suffix of the id of a fan row's key repeated in the right half.
    static let repeatSuffix = "#r"
    /// Room kept between neighbouring key slots and to the key area's edges.
    static let keyGap: CGFloat = 1
    static let edgeMargin: CGFloat = 1
    /// Least room a space bar keeps, in letter keys.
    static let minimumFlexibleLetters: CGFloat = 1.5

    /// Smile: how far the top row's edges rise (clamped to 6–10 pt, 2% of the width in between),
    /// and how much more each lower row's edges rise.
    static let smileMinimumLift: CGFloat = 6
    static let smileMaximumLift: CGFloat = 10
    static let smileLiftWidthFraction: CGFloat = 0.02
    static let smileLiftStep: CGFloat = 1.5
    /// Room kept at the sides for the turned edge keys' corners.
    static let smileSideMargin: CGFloat = 3

    /// Fan split: each half's turn, and the gap where `SplitKeyboardLayout` has none for the width.
    static let fanAngle: CGFloat = 10 * .pi / 180
    static let fanFallbackGapFraction: CGFloat = 0.08
    /// Fan split: each half's room is this much wider than a split keyboard's half (its keys
    /// that much wider), taken from the gap, which keeps at least `fanMinimumGap`. The height
    /// cannot grow with it: at a fixed turn a wider half leaves a little less height (a few %).
    static let fanGrowth: CGFloat = 1.12
    static let fanMinimumGap: CGFloat = SplitKeyboardLayout.manualMinimumGapWidth

    /// One-hand arc: the share of the width the keys may take (the one-handed dock's 80%), the
    /// angle the rows sweep, the design height of the rows as a share of the key area's height and
    /// the widest design row as a multiple of that height. A pivot exactly at the corner would
    /// leave the inner rows ~100 pt of arc on a ~200 pt tall key area, so the pivot sits below the
    /// docked corner, at the distance these give; the whole arc is then scaled into the area.
    static let arcAreaFraction: CGFloat = 0.8
    static let arcSweep: CGFloat = 22 * .pi / 180
    static let arcRowHeightRatio: CGFloat = 0.7
    static let arcMaximumWidthToHeight: CGFloat = 2.4

    // MARK: - Resolving the setting

    /// The shape for `mode` on a key area `keyboardWidth` wide on a screen of `screenSize`; nil
    /// when the experiment is off. Auto: the one-hand arc on a large screen in portrait (smaller
    /// side at least 600 pt, the inner screen) while the keyboard is under 700 pt wide; the fan
    /// split on any other keyboard at least 600 pt wide; the smile on narrower ones (phones in
    /// portrait, the outer screen in portrait).
    static func shape(
        for mode: ErgonomicLayoutMode,
        keyboardWidth: CGFloat,
        screenSize: CGSize,
    ) -> Shape? {
        switch mode {
        case .off: return nil
        case .smile: return .smile
        case .fanSplit: return .fanSplit
        case .oneHandArc: return .oneHandArc
        case .auto:
            let shortSide = min(screenSize.width, screenSize.height)
            let isPortrait = screenSize.height >= screenSize.width
            if isPortrait, shortSide >= 600, keyboardWidth < 700 {
                return .oneHandArc
            }
            if keyboardWidth >= 600 {
                return .fanSplit
            }
            return .smile
        }
    }

    // MARK: - Layout

    /// Every key's placement for `shape` in a key area of `size`. Empty rows are skipped.
    /// `smileCurvature` multiplies the smile's lift (`ErgonomicShaping`); the other shapes ignore it.
    static func layout(
        rows: [[Key]],
        size: CGSize,
        shape: Shape,
        dockSide: DockSide = .right,
        smileCurvature: CGFloat = 1,
    ) -> Result {
        let rows = rows.filter { !$0.isEmpty }
        guard !rows.isEmpty, size.width > 0, size.height > 0 else {
            return Result(placements: [], pivot: nil, rowRadii: [])
        }
        switch shape {
        case .flat:
            return Result(placements: bowed(rows: rows, size: size, isCurved: false), pivot: nil, rowRadii: [])
        case .smile:
            return Result(
                placements: bowed(rows: rows, size: size, isCurved: true, curvature: smileCurvature),
                pivot: nil,
                rowRadii: [],
            )
        case .fanSplit:
            return Result(placements: fan(rows: rows, size: size), pivot: nil, rowRadii: [])
        case .oneHandArc:
            return arc(rows: rows, size: size, dockSide: dockSide)
        }
    }

    // MARK: - Widths

    /// Letter keys a fraction key's share is counted against: the most letter keys on any row.
    static func baseLetters(of rows: [[Key]]) -> CGFloat {
        let letters = rows.map { row in
            row.reduce(CGFloat(0)) { sum, key in
                if case let .letters(count) = key.width { return sum + count }
                return sum
            }
        }
        return max(1, letters.max() ?? 1)
    }

    /// The width of every key of `row` in letter keys. Flexible keys share what the row leaves
    /// up to `targetLetters`, at least `minimumFlexibleLetters` each.
    static func letterWidths(of row: [Key], baseLetters: CGFloat, targetLetters: CGFloat) -> [CGFloat] {
        var fixed: CGFloat = 0
        var flexibleCount = 0
        for key in row {
            switch key.width {
            case let .letters(count): fixed += count
            case let .fraction(share): fixed += share * baseLetters
            case .flexible: flexibleCount += 1
            }
        }
        let flexible = flexibleCount > 0
            ? max(minimumFlexibleLetters, (targetLetters - fixed) / CGFloat(flexibleCount))
            : 0
        return row.map { key -> CGFloat in
            switch key.width {
            case let .letters(count): max(0, count)
            case let .fraction(share): max(0, share * baseLetters)
            case .flexible: flexible
            }
        }
    }

    /// Every row's key widths in letter keys, sized together: a row with a space bar fills up to
    /// the widest row without one (and never less than `minimumRowLetters`). Fraction keys count
    /// against `fractionBase` when given (a fan half's Shift is still 13% of a whole row), else
    /// against these rows' own most letter keys.
    static func rowLetterWidths(
        _ rows: [[Key]],
        minimumRowLetters: CGFloat = 0,
        fractionBase: CGFloat? = nil,
    ) -> [[CGFloat]] {
        let ownBase = baseLetters(of: rows)
        let base = fractionBase ?? ownBase
        let fixedTotals = rows.map { row in
            letterWidths(of: row, baseLetters: base, targetLetters: 0).reduce(0, +)
        }
        let target = max(minimumRowLetters, ownBase, fixedTotals.max() ?? 0)
        return rows.map { letterWidths(of: $0, baseLetters: base, targetLetters: target) }
    }

    // MARK: - Smile (and the flat keyboard)

    private static func bowed(rows: [[Key]], size: CGSize, isCurved: Bool, curvature: CGFloat = 1) -> [Placement] {
        let width = size.width
        let height = size.height
        let depth = max(0, curvature)
        let topLift = isCurved
            ? min(smileMaximumLift, max(smileMinimumLift, width * smileLiftWidthFraction)) * depth
            : 0
        let liftStep = isCurved ? smileLiftStep * depth : 0
        // The side room shrinks with the curvature, so a smile at curvature 0 is the flat keyboard.
        let sideMargin = isCurved ? smileSideMargin * min(1, depth) : 0
        let usableWidth = max(1, width - 2 * sideMargin)
        let rowPitch = (height - topLift) / CGFloat(rows.count)
        let widths = rowLetterWidths(rows)
        let widestRow = max(1, widths.map { $0.reduce(0, +) }.max() ?? 1)
        let letterWidth = usableWidth / widestRow
        let keyHeight = max(1, rowPitch - liftStep - keyGap)
        let halfWidth = width / 2

        var placements: [Placement] = []
        for (rowIndex, row) in rows.enumerated() {
            let lift = topLift + CGFloat(rowIndex) * liftStep
            let rowCenterY = topLift + (CGFloat(rowIndex) + 0.5) * rowPitch
            let rowWidth = widths[rowIndex].reduce(0, +) * letterWidth
            var x = (width - rowWidth) / 2
            for (keyIndex, key) in row.enumerated() {
                let keyWidth = widths[rowIndex][keyIndex] * letterWidth
                let centerX = x + keyWidth / 2
                x += keyWidth
                // u runs -1 … 1 across the key area; y = rowCenterY - lift · u², edges highest.
                let u = (centerX - halfWidth) / halfWidth
                let centerY = rowCenterY - lift * u * u
                let slope = -2 * lift * u / halfWidth
                placements.append(Placement(
                    id: key.id,
                    keyID: key.id,
                    row: rowIndex,
                    center: CGPoint(x: centerX, y: centerY),
                    size: CGSize(width: max(1, keyWidth - keyGap), height: keyHeight),
                    angle: atan(slope),
                ))
            }
        }
        guard isCurved, depth > 0 else { return placements }
        return fitted(placements, into: CGRect(origin: .zero, size: size).insetBy(dx: edgeMargin, dy: edgeMargin))
    }

    // MARK: - Fan split

    /// The split keyboard's gap for a key area `width` wide (or `fanFallbackGapFraction` of it
    /// where the keyboard does not split).
    static func fanSplitKeyboardGap(width: CGFloat) -> CGFloat {
        SplitKeyboardLayout.geometry(keyboardWidth: width)?.gapWidth
            ?? SplitKeyboardLayout.manualGeometry(keyboardWidth: width)?.gapWidth
            ?? width * fanFallbackGapFraction
    }

    /// The fan's gap: the split keyboard's, narrowed so each half's room grows by `fanGrowth`,
    /// but not under `fanMinimumGap` (never wider than the split keyboard's).
    static func fanGap(width: CGFloat) -> CGFloat {
        let splitGap = fanSplitKeyboardGap(width: width)
        let grownHalf = ((width - splitGap) / 2 - edgeMargin) * fanGrowth + edgeMargin
        return min(splitGap, max(width - 2 * grownHalf, fanMinimumGap))
    }

    private static func fan(rows: [[Key]], size: CGSize) -> [Placement] {
        let width = size.width
        let height = size.height
        let gap = fanGap(width: width)
        let availableWidth = max(1, (width - gap) / 2 - edgeMargin)
        let availableHeight = max(1, height - 2 * edgeMargin)

        // The flat half (halfWidth × halfHeight) whose turned bounding box is exactly the room
        // available: w·cos + h·sin = W, h·cos + w·sin = H.
        let cosine = cos(fanAngle)
        let sine = sin(fanAngle)
        let determinant = cosine * cosine - sine * sine
        var halfWidth = (availableWidth * cosine - availableHeight * sine) / determinant
        var halfHeight = (availableHeight * cosine - availableWidth * sine) / determinant
        if halfWidth <= 1 || halfHeight <= 1 {
            // Too little room for the exact solution: lay out smaller and let the fit scale.
            halfWidth = availableWidth * 0.8
            halfHeight = availableHeight * 0.8
        }

        // Both halves of every row; the right half outer key first, so it lays out like the left.
        var leftRows: [[Key]] = []
        var rightRows: [[Key]] = []
        for row in rows {
            let spaceIndex = row.firstIndex { $0.width == .flexible }
            let ranges = SplitKeyboardLayout.halfRanges(count: row.count, spaceIndex: spaceIndex)
            leftRows.append(Array(row[ranges.left]))
            var right = Array(row[ranges.right])
            if let first = right.first, ranges.left.contains(ranges.right.lowerBound) {
                right[0] = Key(id: first.id + repeatSuffix, width: first.width)
            }
            rightRows.append(Array(right.reversed()))
        }
        let halves = rowLetterWidths(
            leftRows + rightRows,
            minimumRowLetters: SplitKeyboardLayout.minimumLettersPerHalf,
            fractionBase: baseLetters(of: rows),
        )
        let leftWidths = Array(halves[..<rows.count])
        let rightWidths = Array(halves[rows.count...])
        let widestRow = max(1, halves.map { $0.reduce(0, +) }.max() ?? 1)
        let letterWidth = halfWidth / widestRow
        let rowPitch = halfHeight / CGFloat(rows.count)

        // Turned about the bottom outer corner (0, halfHeight), clockwise for the left half.
        func turned(_ point: CGPoint) -> CGPoint {
            let dx = point.x
            let dy = point.y - halfHeight
            return CGPoint(x: dx * cosine - dy * sine, y: halfHeight + dx * sine + dy * cosine)
        }
        let halfCorners = [
            CGPoint(x: 0, y: 0), CGPoint(x: halfWidth, y: 0),
            CGPoint(x: 0, y: halfHeight), CGPoint(x: halfWidth, y: halfHeight),
        ].map(turned)
        let minX = halfCorners.map(\.x).min() ?? 0
        let maxY = halfCorners.map(\.y).max() ?? halfHeight
        let shiftX = edgeMargin - minX
        let shiftY = height - edgeMargin - maxY

        func half(_ halfRows: [[Key]], widths: [[CGFloat]], mirrored: Bool) -> [Placement] {
            var placements: [Placement] = []
            for (rowIndex, row) in halfRows.enumerated() {
                var x: CGFloat = 0
                let centerY = (CGFloat(rowIndex) + 0.5) * rowPitch
                for (keyIndex, key) in row.enumerated() {
                    let keyWidth = widths[rowIndex][keyIndex] * letterWidth
                    let flat = CGPoint(x: x + keyWidth / 2, y: centerY)
                    x += keyWidth
                    let point = turned(flat)
                    let centerX = point.x + shiftX
                    placements.append(Placement(
                        id: key.id,
                        keyID: key.id.hasSuffix(repeatSuffix) ? String(key.id.dropLast(repeatSuffix.count)) : key.id,
                        row: rowIndex,
                        center: CGPoint(x: mirrored ? width - centerX : centerX, y: point.y + shiftY),
                        size: CGSize(width: max(1, keyWidth - keyGap), height: max(1, rowPitch - keyGap)),
                        angle: mirrored ? -fanAngle : fanAngle,
                    ))
                }
            }
            return placements
        }

        let placements = half(leftRows, widths: leftWidths, mirrored: false)
            + half(rightRows, widths: rightWidths, mirrored: true)
        return fitted(placements, into: CGRect(origin: .zero, size: size).insetBy(dx: edgeMargin, dy: edgeMargin))
    }

    // MARK: - Smile to fan morph

    /// The keys for a shaping gesture's `progress` (`ErgonomicShaping`): the smile at the
    /// progress's curvature up to 1, then morphing into the fan split up to 2.
    static func shaped(rows: [[Key]], size: CGSize, progress: CGFloat) -> Result {
        let smile = layout(
            rows: rows,
            size: size,
            shape: .smile,
            smileCurvature: ErgonomicShaping.curvature(forProgress: progress),
        )
        let fraction = ErgonomicShaping.morphFraction(forProgress: progress)
        guard fraction > 0 else { return smile }
        let fan = layout(rows: rows, size: size, shape: .fanSplit)
        return Result(placements: morph(from: smile.placements, to: fan.placements, fraction: fraction), pivot: nil, rowRadii: [])
    }

    /// `to`'s keys, each moved `fraction` (0 … 1) of the way from where `from` draws it (by id,
    /// else by key id: a fan row's repeated key starts on its original) to where `to` does.
    static func morph(from: [Placement], to: [Placement], fraction: CGFloat) -> [Placement] {
        let t = min(1, max(0, fraction))
        let sources = Dictionary(from.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            a + (b - a) * t
        }
        return to.map { target in
            guard let source = sources[target.id] ?? sources[target.keyID] else { return target }
            var placement = target
            placement.center = CGPoint(x: mix(source.center.x, target.center.x), y: mix(source.center.y, target.center.y))
            placement.size = CGSize(width: mix(source.size.width, target.size.width), height: mix(source.size.height, target.size.height))
            placement.angle = mix(source.angle, target.angle)
            return placement
        }
    }

    // MARK: - One-hand arc

    private static func arc(rows: [[Key]], size: CGSize, dockSide: DockSide) -> Result {
        let width = size.width
        let height = size.height
        let rowCount = CGFloat(rows.count)
        let areaWidth = width * arcAreaFraction
        let designHeight = height * arcRowHeightRatio
        let designWidth = max(1, min(areaWidth, height * arcMaximumWidthToHeight))
        let rowStep = designHeight / rowCount
        let widths = rowLetterWidths(rows)
        let widestRow = max(1, widths.map { $0.reduce(0, +) }.max() ?? 1)
        let unitAngle = arcSweep / widestRow
        let referenceRadius = designWidth / arcSweep
        let innerRadius = referenceRadius - designHeight / 2

        // Laid out for a right thumb around a pivot at the origin; φ = 0 points straight up and
        // grows to the left. Each row starts at φ = 0 with its key on the docked edge: the last
        // key for the right hand. The left hand's arc is this one mirrored, so it is laid out
        // from each row's first key instead and every row still reads left to right once mirrored.
        let radii = rows.indices.map { rowIndex in
            innerRadius + (rowCount - 1 - CGFloat(rowIndex) + 0.5) * rowStep
        }
        func laidOut(fromFirstKey: Bool) -> [Placement] {
            var placements: [Placement] = []
            for (rowIndex, row) in rows.enumerated() {
                let radius = radii[rowIndex]
                var phi: CGFloat = 0
                let order = fromFirstKey ? Array(row.indices) : Array(row.indices.reversed())
                for keyIndex in order {
                    let key = row[keyIndex]
                    let angle = widths[rowIndex][keyIndex] * unitAngle
                    let center = phi + angle / 2
                    phi += angle
                    // The key fits its wedge (half-width from the row band's inner radius) and its
                    // outer corners stay inside the band, so no two keys overlap.
                    let halfWidth = max(0.5, (radius - rowStep / 2) * angle / 2 - keyGap / 2)
                    let outer = radius + rowStep / 2 - keyGap / 2
                    let cornerRoom = max(0, outer * outer - halfWidth * halfWidth).squareRoot() - radius
                    let halfHeight = max(0.5, min((rowStep - keyGap) / 2, cornerRoom))
                    placements.append(Placement(
                        id: key.id,
                        keyID: key.id,
                        row: rowIndex,
                        center: CGPoint(x: -radius * sin(center), y: -radius * cos(center)),
                        size: CGSize(width: 2 * halfWidth, height: 2 * halfHeight),
                        angle: -center,
                    ))
                }
            }
            return placements
        }
        let rightHanded = laidOut(fromFirstKey: false)
        let leftHanded = laidOut(fromFirstKey: true)
        var placements = dockSide == .left ? leftHanded : rightHanded

        // Scale the whole arc (pivot included) into the docked area, flush with its bottom corner.
        // Both hands' key orders share one box, so the two arcs are exact mirrors of each other.
        let bounds = boundingBox(of: rightHanded).union(boundingBox(of: leftHanded))
        let scale = min(
            (areaWidth - 2 * edgeMargin) / max(1, bounds.width),
            (height - 2 * edgeMargin) / max(1, bounds.height),
        )
        let anchor = CGPoint(x: width - edgeMargin, y: height - edgeMargin)
        func moved(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: anchor.x + (point.x - bounds.maxX) * scale,
                y: anchor.y + (point.y - bounds.maxY) * scale,
            )
        }
        var pivot = moved(.zero)
        placements = placements.map { placement in
            var placement = placement
            placement.center = moved(placement.center)
            placement.size = CGSize(width: placement.size.width * scale, height: placement.size.height * scale)
            return placement
        }
        if dockSide == .left {
            pivot.x = width - pivot.x
            placements = placements.map { placement in
                var placement = placement
                placement.center.x = width - placement.center.x
                placement.angle = -placement.angle
                return placement
            }
        }
        return Result(placements: placements, pivot: pivot, rowRadii: radii.map { $0 * scale })
    }

    // MARK: - Geometry helpers

    /// The four corners of a placed key.
    static func corners(of placement: Placement) -> [CGPoint] {
        let cosine = cos(placement.angle)
        let sine = sin(placement.angle)
        let halfWidth = placement.size.width / 2
        let halfHeight = placement.size.height / 2
        let signs: [(x: CGFloat, y: CGFloat)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        return signs.map { sign in
            let x = sign.x * halfWidth
            let y = sign.y * halfHeight
            return CGPoint(
                x: placement.center.x + x * cosine - y * sine,
                y: placement.center.y + x * sine + y * cosine,
            )
        }
    }

    /// The smallest upright rectangle around every corner of every key.
    static func boundingBox(of placements: [Placement]) -> CGRect {
        let points = placements.flatMap(corners(of:))
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// `placements` unchanged when they already lie in `rect`; otherwise scaled down about their
    /// bounding box and centred in `rect`.
    static func fitted(_ placements: [Placement], into rect: CGRect) -> [Placement] {
        let bounds = boundingBox(of: placements)
        guard bounds.minX < rect.minX || bounds.maxX > rect.maxX
            || bounds.minY < rect.minY || bounds.maxY > rect.maxY
        else { return placements }
        let scale = min(1, rect.width / max(1, bounds.width), rect.height / max(1, bounds.height))
        return placements.map { placement in
            var placement = placement
            placement.center = CGPoint(
                x: rect.midX + (placement.center.x - bounds.midX) * scale,
                y: rect.midY + (placement.center.y - bounds.midY) * scale,
            )
            placement.size = CGSize(width: placement.size.width * scale, height: placement.size.height * scale)
            return placement
        }
    }
}

/// Ergonomic layout experiment: the F + H shaping gesture. Hold F and H together for
/// `holdDelay`, then spread the two fingers apart to bow the smile deeper and on into the fan
/// split; bring them together to go back, down to the flat keyboard. One `progress` covers it:
/// 0 flat, 0 … 1 the smile's curvature from 0 to `maximumCurvature`, 1 … 2 the morph from that
/// smile into the fan. Ending at 0 turns the experiment off (the normal keyboard).
enum ErgonomicShaping {
    /// How long both keys are held before the gesture takes over (no key types then).
    static let holdDelay: TimeInterval = 0.25
    /// The swipe letters of the two keys held.
    static let keys: Set<String> = ["f", "h"]
    /// The smile's curvature range (multiples of its designed lift, 1 the default, 0 flat).
    static let minimumCurvature: CGFloat = 0
    static let maximumCurvature: CGFloat = 3
    /// The spread, as a share of the key area's width, that takes the whole range (progress 0 to
    /// 2): from the default smile (progress 1/3) the fan is reached after ~37% of the width.
    static let fullSpreadFraction: CGFloat = 0.6
    /// A change in the fingers' distance up to this is a still hold: lifting then changes nothing.
    static let stillDistance: CGFloat = 12
    /// From this progress on the gesture ends in the fan split.
    static let fanProgress: CGFloat = 1.5

    /// The progress of a smile at `curvature`.
    static func progress(forCurvature curvature: CGFloat) -> CGFloat {
        let clamped = min(maximumCurvature, max(minimumCurvature, curvature))
        return (clamped - minimumCurvature) / (maximumCurvature - minimumCurvature)
    }

    /// The smile's curvature at `progress` (the most from 1 on).
    static func curvature(forProgress progress: CGFloat) -> CGFloat {
        minimumCurvature + min(1, max(0, progress)) * (maximumCurvature - minimumCurvature)
    }

    /// How far the smile has morphed into the fan at `progress`: 0 up to 1, 1 at 2.
    static func morphFraction(forProgress progress: CGFloat) -> CGFloat {
        min(1, max(0, progress - 1))
    }

    /// Where the gesture starts: the smile's progress, the fan's (2); nil for the other shapes.
    static func startProgress(shape: ErgonomicLayout.Shape, curvature: CGFloat) -> CGFloat? {
        switch shape {
        case .smile: progress(forCurvature: curvature)
        case .fanSplit: 2
        case .flat, .oneHandArc: nil
        }
    }

    /// The progress once the fingers' horizontal distance changed by `distanceChange` (positive:
    /// apart) on a key area `width` wide.
    static func progress(start: CGFloat, distanceChange: CGFloat, width: CGFloat) -> CGFloat {
        let span = max(1, width * fullSpreadFraction)
        let moved = abs(distanceChange) <= stillDistance
            ? 0
            : distanceChange - (distanceChange > 0 ? stillDistance : -stillDistance)
        return min(2, max(0, start + 2 * moved / span))
    }

    /// Whether the gesture at `progress` ends in the fan split.
    static func isFan(progress: CGFloat) -> Bool {
        progress >= fanProgress
    }

    /// Whether the gesture at `progress` ends on the flat keyboard (the experiment off).
    static func isFlat(progress: CGFloat) -> Bool {
        progress <= 0
    }

    /// The mode the gesture at `progress` stores on lift.
    static func mode(forProgress progress: CGFloat) -> ErgonomicLayoutMode {
        if isFlat(progress: progress) { return .off }
        return isFan(progress: progress) ? .fanSplit : .smile
    }

    /// The badge shown while shaping: the shape a lift now would keep (English, like the
    /// experiment's other names).
    static func badge(forProgress progress: CGFloat) -> String {
        mode(forProgress: progress).displayName
    }

    /// Where the keys settle when the fingers lift: the fan, or the smile at its curvature.
    static func settledProgress(_ progress: CGFloat) -> CGFloat {
        isFan(progress: progress) ? 2 : min(1, max(0, progress))
    }
}

/// Ergonomic layout experiment: the F + H gesture as a whole, from any shape (the flat normal
/// keyboard, the smile, the fan split or a one-hand arc). Each finger's horizontal move since the
/// gesture took over decides what it does:
/// - both move (or the still one moves inward): a symmetric spread / pinch along
///   `ErgonomicShaping`'s progress (flat ↔ smile ↔ fan). From an arc the progress starts at
///   `arcProgress` (-1): the first part of a spread morphs the arc into the flat keyboard.
/// - only F moves left (H stays within `stillFinger`): past `arcThreshold` the keys morph from
///   where they started into the LEFT-hand arc, further by F's leftward distance; only H moving
///   right does the same into the RIGHT-hand arc. Dragging back reverses it.
/// - anything within the dead zones (`Kind.still`): nothing changes.
enum ErgonomicShapeGesture {
    /// What the keys were when the gesture took over.
    enum Source: Equatable {
        /// The flat keyboard (0), the smile or the fan split: its `ErgonomicShaping` progress.
        case shaped(CGFloat)
        /// The one-hand arc on this hand.
        case arc(ErgonomicLayout.DockSide)
    }

    /// Which way the two fingers move.
    enum Kind: Equatable {
        /// Within the dead zones (or the run-up to an arc): nothing changes.
        case still
        case symmetric
        case leftArc
        case rightArc
    }

    /// What the keys show.
    struct Preview: Equatable {
        /// `ErgonomicShaping`'s progress (0 flat … 2 fan); below 0 (down to `arcProgress`) the
        /// source arc's morph into the flat keyboard.
        var progress: CGFloat
        /// The arc an asymmetric drag morphs toward; nil for none.
        var arc: ErgonomicLayout.DockSide?
        /// How far the keys have morphed from `progress`'s shape into `arc` (0 … 1).
        var arcFraction: CGFloat = 0
    }

    /// What a lift stores: the shape, and for the smile its curvature.
    struct Outcome: Equatable {
        var choice: ErgonomicShapeChoice
        var curvature: CGFloat?
    }

    /// A finger that moved less than this (either way) stays put for the arc drags.
    static let stillFinger: CGFloat = 15
    /// How far the one moving finger goes outward before the keys start toward an arc.
    static let arcThreshold: CGFloat = 40
    /// The drag beyond `arcThreshold`, as a share of the key area's width, that reaches the arc.
    static let arcFullDragFraction: CGFloat = 0.3
    /// The progress of a one-hand arc source: -1 the arc, 0 the flat keyboard.
    static let arcProgress: CGFloat = -1

    /// The source for the shape the keys are drawn in.
    static func source(
        shape: ErgonomicLayout.Shape,
        curvature: CGFloat,
        dockSide: ErgonomicLayout.DockSide,
    ) -> Source {
        switch shape {
        case .flat: .shaped(0)
        case .smile: .shaped(ErgonomicShaping.progress(forCurvature: curvature))
        case .fanSplit: .shaped(2)
        case .oneHandArc: .arc(dockSide)
        }
    }

    /// The progress the gesture starts from.
    static func startProgress(_ source: Source) -> CGFloat {
        switch source {
        case let .shaped(progress): min(2, max(0, progress))
        case .arc: arcProgress
        }
    }

    /// The gesture's kind from F's and H's horizontal moves (positive: right).
    static func classify(fMove: CGFloat, hMove: CGFloat) -> Kind {
        let isFStill = abs(fMove) < stillFinger
        let isHStill = abs(hMove) < stillFinger
        if isHStill, fMove < 0 {
            return -fMove >= arcThreshold ? .leftArc : .still
        }
        if isFStill, hMove > 0 {
            return hMove >= arcThreshold ? .rightArc : .still
        }
        // F is left of H on every shape: their distance grows by H's move minus F's.
        return abs(hMove - fMove) <= ErgonomicShaping.stillDistance ? .still : .symmetric
    }

    /// How far toward an arc a drag of the moving finger outward by `drag` goes, on a key area
    /// `width` wide: 0 up to `arcThreshold`, 1 after a further `arcFullDragFraction` of the width.
    static func arcFraction(drag: CGFloat, width: CGFloat) -> CGFloat {
        let span = max(1, width * arcFullDragFraction)
        return min(1, max(0, (drag - arcThreshold) / span))
    }

    /// The symmetric progress once the fingers' distance changed by `distanceChange`: like
    /// `ErgonomicShaping.progress(start:distanceChange:width:)`, from an arc down to `arcProgress`.
    static func progress(source: Source, distanceChange: CGFloat, width: CGFloat) -> CGFloat {
        let span = max(1, width * ErgonomicShaping.fullSpreadFraction)
        let still = ErgonomicShaping.stillDistance
        let moved = abs(distanceChange) <= still
            ? 0
            : distanceChange - (distanceChange > 0 ? still : -still)
        let lowest: CGFloat
        switch source {
        case .shaped: lowest = 0
        case .arc: lowest = arcProgress
        }
        return min(2, max(lowest, startProgress(source) + 2 * moved / span))
    }

    /// What the keys show once F moved `fMove` and H `hMove` since the gesture took over.
    static func preview(source: Source, fMove: CGFloat, hMove: CGFloat, width: CGFloat) -> Preview {
        let start = startProgress(source)
        switch classify(fMove: fMove, hMove: hMove) {
        case .still:
            return Preview(progress: start)
        case .symmetric:
            return Preview(progress: progress(source: source, distanceChange: hMove - fMove, width: width))
        case .leftArc:
            return Preview(progress: start, arc: .left, arcFraction: arcFraction(drag: -fMove, width: width))
        case .rightArc:
            return Preview(progress: start, arc: .right, arcFraction: arcFraction(drag: hMove, width: width))
        }
    }

    /// The arc the keys are more than halfway into, if any.
    private static func chosenArc(_ preview: Preview) -> ErgonomicLayout.DockSide? {
        guard let side = preview.arc, preview.arcFraction >= 0.5 else { return nil }
        return side
    }

    private static func arcChoice(_ side: ErgonomicLayout.DockSide) -> ErgonomicShapeChoice {
        side == .left ? .leftArc : .rightArc
    }

    /// What a lift at `preview` stores.
    static func outcome(source: Source, preview: Preview) -> Outcome {
        if let side = chosenArc(preview) {
            return Outcome(choice: arcChoice(side))
        }
        let progress = preview.progress
        if progress <= arcProgress / 2, case let .arc(side) = source {
            return Outcome(choice: arcChoice(side))
        }
        if ErgonomicShaping.isFlat(progress: progress) {
            return Outcome(choice: .normal)
        }
        if ErgonomicShaping.isFan(progress: progress) {
            return Outcome(choice: .fanSplit)
        }
        return Outcome(choice: .smile, curvature: ErgonomicShaping.curvature(forProgress: progress))
    }

    /// The badge while shaping: the shape a lift now would keep.
    static func badge(source: Source, preview: Preview) -> String {
        outcome(source: source, preview: preview).choice.name
    }

    /// Where the keys settle when the fingers lift: exactly the shape the lift stores.
    static func settled(source: Source, preview: Preview) -> Preview {
        if let side = chosenArc(preview) {
            return Preview(progress: preview.progress, arc: side, arcFraction: 1)
        }
        switch outcome(source: source, preview: preview).choice {
        case .leftArc, .rightArc: return Preview(progress: arcProgress)
        case .fanSplit: return Preview(progress: 2)
        case .smile: return Preview(progress: min(1, max(0, preview.progress)))
        case .normal, .auto: return Preview(progress: 0)
        }
    }
}

/// One F + H gesture under way: where the two fingers took over and what the keys show now.
struct ErgonomicShapeTracker {
    let source: ErgonomicShapeGesture.Source
    let fStart: CGFloat
    let hStart: CGFloat
    let width: CGFloat
    private(set) var preview: ErgonomicShapeGesture.Preview

    init(source: ErgonomicShapeGesture.Source, fStart: CGFloat, hStart: CGFloat, width: CGFloat) {
        self.source = source
        self.fStart = fStart
        self.hStart = hStart
        self.width = width
        preview = ErgonomicShapeGesture.Preview(progress: ErgonomicShapeGesture.startProgress(source))
    }

    /// What a lift now stores.
    var outcome: ErgonomicShapeGesture.Outcome {
        ErgonomicShapeGesture.outcome(source: source, preview: preview)
    }

    var badge: String {
        outcome.choice.name
    }

    var settled: ErgonomicShapeGesture.Preview {
        ErgonomicShapeGesture.settled(source: source, preview: preview)
    }

    /// The fingers are at `fX` and `hX`. Returns whether the preview changed and whether the
    /// shape a lift would keep changed with it (a haptic tick).
    mutating func move(fX: CGFloat, hX: CGFloat) -> (changed: Bool, outcomeChanged: Bool) {
        let next = ErgonomicShapeGesture.preview(source: source, fMove: fX - fStart, hMove: hX - hStart, width: width)
        guard next != preview else { return (false, false) }
        let before = outcome.choice
        preview = next
        return (true, outcome.choice != before)
    }
}

extension ErgonomicShapeChoice {
    /// The shape the choice draws; nil for the normal keyboard and Auto.
    var shape: ErgonomicLayout.Shape? {
        switch self {
        case .smile: .smile
        case .fanSplit: .fanSplit
        case .leftArc, .rightArc: .oneHandArc
        case .normal, .auto: nil
        }
    }
}

extension ErgonomicLayout {
    /// The keys for an F + H gesture's `preview` from `source`: the shaped progress (the source
    /// arc morphing into the flat keyboard below 0), then morphed toward the preview's arc.
    static func shaped(
        rows: [[Key]],
        size: CGSize,
        source: ErgonomicShapeGesture.Source,
        preview: ErgonomicShapeGesture.Preview,
    ) -> Result {
        let base: [Placement]
        if preview.progress >= 0 {
            base = shaped(rows: rows, size: size, progress: preview.progress).placements
        } else if case let .arc(side) = source {
            let arc = layout(rows: rows, size: size, shape: .oneHandArc, dockSide: side).placements
            let flat = layout(rows: rows, size: size, shape: .flat).placements
            base = morph(from: arc, to: flat, fraction: 1 + preview.progress)
        } else {
            base = layout(rows: rows, size: size, shape: .flat).placements
        }
        guard let side = preview.arc, preview.arcFraction > 0 else {
            return Result(placements: base, pivot: nil, rowRadii: [])
        }
        let arc = layout(rows: rows, size: size, shape: .oneHandArc, dockSide: side)
        return Result(
            placements: morph(from: base, to: arc.placements, fraction: preview.arcFraction),
            pivot: nil,
            rowRadii: [],
        )
    }
}
