// Ergonomic layout EXPERIMENT (iOS only, not for upstream): where each key of a page
// sits when the rows are bent for the thumbs, aimed at a book-style foldable iPhone (outer
// screen ~466 × 678 pt, inner screen ~626 × 890 pt). Pure geometry, no UI: given the
// rows (key ids and widths), the key area's size, the shape and the docked side, it returns each
// key's centre, size and rotation. `ErgonomicKeyboardView` draws and animates the keys there.
//
// - Smile: whole rows bowed down in the middle (edges raised along a parabola), each key turned to
//   the curve's tangent.
// - Fan split: the rows split like the split keyboard (`SplitKeyboardLayout.halfRanges`), each half
//   gently bowed like a small smile, its rows turned toward its thumb and stacked straight down
//   from its bottom corner to a narrow gap in the middle.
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
/// (without Auto) and the D + J badge: a stored mode plus, for the one-hand arc, its hand (the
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
        /// The room a short row leaves beside its first or last key (KeyboardKit `.characterMargin`), in which
        /// a tap counts for that key. Only the flat keyboard and the smile have such room.
        case room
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

        /// The key with its touch area, which goes to the next one's, where the key area's corner is at `origin`.
        func shape(at origin: CGPoint) -> KeyShape {
            KeyShape(
                center: CGPoint(x: origin.x + center.x, y: origin.y + center.y),
                size: CGSize(width: size.width + ErgonomicLayout.keyGap, height: size.height + ErgonomicLayout.keyGap),
                angle: angle,
            )
        }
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
    /// Least room a space bar keeps, in letter keys. KeyboardKit never leaves it less, and the straight keys are to stand
    /// where KeyboardKit has them.
    static let minimumFlexibleLetters: CGFloat = 1

    /// Smile: how far the top row's edges rise (clamped to 6–10 pt, 2% of the width in between),
    /// and how much more each lower row's edges rise.
    static let smileMinimumLift: CGFloat = 6
    static let smileMaximumLift: CGFloat = 10
    static let smileLiftWidthFraction: CGFloat = 0.02
    static let smileLiftStep: CGFloat = 1.5
    /// Room kept at the sides for the turned edge keys' corners.
    static let smileSideMargin: CGFloat = 3

    /// Fan split: each half's rows run at this angle toward its thumb, or at the lower one that costs the keys
    /// `fanHeightCost` of the height: on a phone held sideways the halves are long and low.
    static let fanAngle: CGFloat = 10 * .pi / 180
    static let fanHeightCost: CGFloat = 0.25
    /// Fan split: the room left between the two halves' inner keys. The halves reach in to it on
    /// every row (their rows stack straight down, so the inner edges stand upright), and the keys
    /// take the width that gives them.
    static let fanInnerGap: CGFloat = 8
    /// Fan split: each half's rows bow like a gentle smile across the half, by this share of the
    /// smile's lift at the same curvature (the stored smile curvature, so the D + J vertical drag
    /// bows the fan too, up to `fanMaximumCurvature`, past which the wide keys of the bottom row
    /// would touch); the keys turn along that curve on top of `fanAngle`.
    static let fanCurveFraction: CGFloat = 1.0 / 3
    static let fanMaximumCurvature: CGFloat = 2

    /// One-hand arc: the share of the width the keys may take (the one-handed dock's 80%), the
    /// angle the rows sweep, and the widest arc as a multiple of the key area's height: its bow takes a
    /// fifth of its width from the height, and a wider one would leave the rows too little. A pivot
    /// exactly at the corner would leave the inner rows ~100 pt of arc on a ~200 pt tall key area, so
    /// the pivot sits below the docked corner, at the distance these give.
    static let arcAreaFraction: CGFloat = 0.8
    static let arcSweep: CGFloat = 22 * .pi / 180
    static let arcMaximumWidthToHeight: CGFloat = 2.1
    /// The key area grows by the bow of an arc, up to this share of the screen's height.
    static let arcMaximumScreenShare: CGFloat = 0.45
    /// On a keyboard this wide or wider, which no phone held upright has, a hand holds the screen by its edge, and its
    /// thumb gets this far from there (tried on a foldable's inner screen held sideways: the middle of the last key is
    /// then where the thumb still goes with ease). No arc is narrower than the least width, for the keys' sake.
    static let wideKeyboardWidth: CGFloat = 500
    static let thumbReach: CGFloat = 320
    static let arcMinimumWidth: CGFloat = 240
    /// Least height of the rows of an arc within a thumb's reach. The straight rows of a keyboard held sideways are
    /// lower, but their keys are wider.
    static let arcMinimumRowHeight: CGFloat = 40

    // MARK: - Resolving the setting

    /// The shape for `mode` on a key area `keyboardWidth` wide on a screen of `screenSize`; nil
    /// when the experiment is off. Auto: the smile on a keyboard under 600 pt wide (phones in
    /// portrait, the outer screen in portrait, an iPad's floating keyboard); on wider ones the
    /// one-hand arc under 700 pt on a large screen in portrait (smaller side at least 600 pt, the
    /// inner screen), else the fan split.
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
            guard keyboardWidth >= 600 else { return .smile }
            let shortSide = min(screenSize.width, screenSize.height)
            let isPortrait = screenSize.height >= screenSize.width
            return isPortrait && shortSide >= 600 && keyboardWidth < 700 ? .oneHandArc : .fanSplit
        }
    }

    // MARK: - Layout

    /// Every key's placement for `shape` in a key area of `size`, the rooms beside short rows last.
    /// Empty rows are skipped. `smileCurvature` multiplies the smile's lift (`ErgonomicShaping`) and, by
    /// `fanCurveFraction`, the fan split's; the other shapes ignore it. `arcReach` is how far an arc goes at most
    /// (`arcReach(keyboardWidth:screenWidth:)`).
    static func layout(
        rows: [[Key]],
        size: CGSize,
        shape: Shape,
        dockSide: DockSide = .right,
        smileCurvature: CGFloat = 1,
        arcReach: CGFloat = .infinity,
    ) -> Result {
        let wholeRows = rows.filter { !$0.isEmpty }
        let rows = wholeRows.map { row in row.filter { $0.width != .room } }
        guard !rows.isEmpty, size.width > 0, size.height > 0 else {
            return Result(placements: [], pivot: nil, rowRadii: [])
        }
        switch shape {
        case .flat, .smile:
            let keys = bowed(rows: rows, size: size, isCurved: shape == .smile, curvature: smileCurvature)
            return Result(placements: keys + rooms(in: wholeRows, beside: keys, width: size.width), pivot: nil, rowRadii: [])
        case .fanSplit:
            return Result(placements: fan(rows: rows, size: size, curvature: smileCurvature), pivot: nil, rowRadii: [])
        case .oneHandArc:
            return arc(rows: rows, size: size, dockSide: dockSide, reach: arcReach)
        }
    }

    // MARK: - Widths

    /// The width of a whole row in letter keys, which a fraction key is a share of. The fullest row decides it: its
    /// letter keys share what its fraction keys leave, as KeyboardKit has it.
    static func baseLetters(of rows: [[Key]]) -> CGFloat {
        let rowLetters = rows.map { row in
            var letters: CGFloat = 0
            var fractions: CGFloat = 0
            for key in row {
                switch key.width {
                case let .letters(count): letters += count
                case let .fraction(share): fractions += share
                case .flexible, .room: break
                }
            }
            return letters / max(0.1, 1 - fractions)
        }
        return max(1, rowLetters.max() ?? 1)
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
            case .room: break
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
            case .room: 0
            }
        }
    }

    /// Every row's key widths in letter keys, sized together: a row with a space bar fills up to
    /// the widest row without one.
    static func rowLetterWidths(_ rows: [[Key]]) -> [[CGFloat]] {
        let base = baseLetters(of: rows)
        let fixedTotals = rows.map { row in
            letterWidths(of: row, baseLetters: base, targetLetters: 0).reduce(0, +)
        }
        let target = max(base, fixedTotals.max() ?? 0)
        return rows.map { letterWidths(of: $0, baseLetters: base, targetLetters: target) }
    }

    /// The key widths of a fan split's `halves` in letter keys, by the rules of the split keyboard: the function keys of a
    /// full half shrink, down to a letter key, so that they make no letter of the page narrower. A fraction key's share
    /// counts against the whole row's `base` letters.
    private static func halfLetterWidths(_ halves: [[Key]], base: CGFloat) -> [[CGFloat]] {
        let sizes = halves.map { half in
            half.map { key -> SplitKeyboardLayout.KeySize in
                switch key.width {
                case let .letters(count) where count > 1: .fixed(min(count, SplitKeyboardLayout.translateLetters))
                case .letters, .room: .letters(1)
                case let .fraction(share): .fixed(min(share * base, SplitKeyboardLayout.returnLetters))
                case .flexible: .flexible
                }
            }
        }
        let letters = 1 / SplitKeyboardLayout.letterWidth(halves: sizes, halfWidth: 1)
        return sizes.map { SplitKeyboardLayout.widths(of: $0, letterWidth: 1, halfWidth: letters).widths }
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

    /// The rooms of `rows` beside the placed `keys`: as high as the key next to them and turned with it, from
    /// its edge to that of the key area.
    private static func rooms(in rows: [[Key]], beside keys: [Placement], width: CGFloat) -> [Placement] {
        rows.enumerated().flatMap { rowIndex, row -> [Placement] in
            let rowKeys = keys.filter { $0.row == rowIndex }
            guard let first = rowKeys.first, let last = rowKeys.last else { return [] }
            return row.enumerated().compactMap { index, key -> Placement? in
                guard key.width == .room else { return nil }
                let isLeading = index == 0
                let neighbour = isLeading ? first : last
                let cosine = cos(neighbour.angle)
                let halfKey = neighbour.size.width / 2
                let toEdge = (isLeading ? neighbour.center.x : width - neighbour.center.x) / cosine
                let roomWidth = toEdge - halfKey - keyGap
                guard roomWidth > 0 else { return nil }
                let distance = (isLeading ? -1 : 1) * (halfKey + keyGap + roomWidth / 2)
                return Placement(
                    id: key.id,
                    keyID: key.id,
                    row: rowIndex,
                    center: CGPoint(
                        x: neighbour.center.x + distance * cosine,
                        y: neighbour.center.y + distance * sin(neighbour.angle),
                    ),
                    size: CGSize(width: roomWidth, height: neighbour.size.height),
                    angle: neighbour.angle,
                )
            }
        }
    }

    // MARK: - Fan split

    private static func fan(rows: [[Key]], size: CGSize, curvature: CGFloat) -> [Placement] {
        let width = size.width
        let height = size.height
        // Each half's room: from its outer edge in to the middle gap, and the full height.
        let availableWidth: CGFloat = max(1, (width - fanInnerGap) / 2 - edgeMargin)
        let availableHeight: CGFloat = max(1, height - 2 * edgeMargin)
        let fanAngle = min(Self.fanAngle, asin(min(1, fanHeightCost * availableHeight / availableWidth)))
        let cosine: CGFloat = cos(fanAngle)
        let sine: CGFloat = sin(fanAngle)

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
        let halves = halfLetterWidths(leftRows + rightRows, base: baseLetters(of: rows))
        let leftWidths = Array(halves[..<rows.count])
        let rightWidths = Array(halves[rows.count...])
        // Each half's gentle smile (`fanCurveFraction`), like `bowed` within the half: every row's
        // edges rise by `lift` (the smile's rule on the half's width), and the sides keep room for
        // the turned edge keys' corners.
        let depth: CGFloat = min(fanMaximumCurvature, max(0, curvature)) * fanCurveFraction
        let sideMargin: CGFloat = smileSideMargin * min(1, 3 * depth)
        let widestRow: CGFloat = max(1, halves.map { $0.reduce(0, +) }.max() ?? 1)
        let rowCount = CGFloat(rows.count)

        // One half laid out as the left one, its rows `halfWidth` long over `halfHeight`: each row
        // turned by `fanAngle` about its outer end and bowed, the rows stacked straight down, so
        // the half's inner edge stands upright and every row reaches in to the middle gap.
        func half(_ halfRows: [[Key]], widths: [[CGFloat]], halfWidth: CGFloat, halfHeight: CGFloat) -> [Placement] {
            let lift: CGFloat = min(smileMaximumLift, max(smileMinimumLift, halfWidth * smileLiftWidthFraction)) * depth
            let letterWidth: CGFloat = max(1, halfWidth - 2 * sideMargin) / widestRow
            let rowPitch: CGFloat = (halfHeight - lift) / rowCount
            let halfCentre: CGFloat = max(1, halfWidth / 2)
            // Rows stacked straight down lie rowPitch · cos apart across their turn (a little less
            // where the curve turns them further).
            let steepest: CGFloat = fanAngle + atan(2 * lift / halfCentre)
            let keyHeight: CGFloat = max(1, rowPitch * cos(steepest) - keyGap)
            var placements: [Placement] = []
            for (rowIndex, row) in halfRows.enumerated() {
                var x: CGFloat = sideMargin
                let rowY: CGFloat = lift + (CGFloat(rowIndex) + 0.5) * rowPitch
                for (keyIndex, key) in row.enumerated() {
                    let keyWidth: CGFloat = widths[rowIndex][keyIndex] * letterWidth
                    let flatX: CGFloat = x + keyWidth / 2
                    x += keyWidth
                    // u runs -1 … 1 across the half; the half's edges highest, as in the smile.
                    let u: CGFloat = (flatX - halfCentre) / halfCentre
                    let flatY: CGFloat = -lift * u * u
                    let tilt: CGFloat = atan(-2 * lift * u / halfCentre)
                    placements.append(Placement(
                        id: key.id,
                        keyID: key.id.hasSuffix(repeatSuffix) ? String(key.id.dropLast(repeatSuffix.count)) : key.id,
                        row: rowIndex,
                        center: CGPoint(x: flatX * cosine - flatY * sine, y: rowY + flatX * sine + flatY * cosine),
                        size: CGSize(width: max(1, keyWidth - keyGap), height: keyHeight),
                        angle: fanAngle + tilt,
                    ))
                }
            }
            return placements
        }

        // Size the halves so their keys fill the room: start from the rows' run alone, then correct
        // by what the turned keys measure (a few rounds settle well under a point).
        var halfWidth: CGFloat = availableWidth / cosine
        var halfHeight: CGFloat = max(1, availableHeight - halfWidth * sine)
        for _ in 0 ..< 3 {
            let trial = half(leftRows, widths: leftWidths, halfWidth: halfWidth, halfHeight: halfHeight)
                + half(rightRows, widths: rightWidths, halfWidth: halfWidth, halfHeight: halfHeight)
            let measured = boundingBox(of: trial)
            let nextWidth: CGFloat = max(1, halfWidth + (availableWidth - measured.width) / cosine)
            halfHeight = max(1, halfHeight + (availableHeight - measured.height) - (nextWidth - halfWidth) * sine)
            halfWidth = nextWidth
        }
        let left = half(leftRows, widths: leftWidths, halfWidth: halfWidth, halfHeight: halfHeight)
        let right = half(rightRows, widths: rightWidths, halfWidth: halfWidth, halfHeight: halfHeight)
        // Into the bottom corners: the left half as laid out, the right one mirrored.
        let bounds = boundingBox(of: left + right)
        let shiftX: CGFloat = edgeMargin - bounds.minX
        let shiftY: CGFloat = height - edgeMargin - bounds.maxY
        func cornered(_ placement: Placement, mirrored: Bool) -> Placement {
            var placement = placement
            let x: CGFloat = placement.center.x + shiftX
            placement.center = CGPoint(x: mirrored ? width - x : x, y: placement.center.y + shiftY)
            placement.angle = mirrored ? -placement.angle : placement.angle
            return placement
        }
        let placements = left.map { cornered($0, mirrored: false) } + right.map { cornered($0, mirrored: true) }
        return fitted(placements, into: CGRect(origin: .zero, size: size).insetBy(dx: edgeMargin, dy: edgeMargin))
    }

    // MARK: - Morphs between shapes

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

    /// How far an arc goes at most from the side of the keyboard it is docked to. A keyboard held sideways has a margin
    /// on both sides, which takes from the thumb's reach.
    static func arcReach(keyboardWidth width: CGFloat, screenWidth: CGFloat) -> CGFloat {
        guard width >= wideKeyboardWidth else { return .infinity }
        return max(arcMinimumWidth, thumbReach - max(0, screenWidth - width) / 2)
    }

    /// The width an arc has to itself on a keyboard `width` wide.
    static func arcAreaWidth(keyboardWidth width: CGFloat, reach: CGFloat) -> CGFloat {
        min(width * arcAreaFraction, reach)
    }

    /// How high the key area is for an arc on a keyboard `width` wide whose `rowCount` straight rows are `straightHeight`
    /// high together: the rows of the arc are as high, and its bow comes on top.
    static func arcHeight(
        width: CGFloat,
        reach: CGFloat,
        straightHeight: CGFloat,
        rowCount: Int,
        screenHeight: CGFloat,
    ) -> CGFloat {
        let bow = (arcAreaWidth(keyboardWidth: width, reach: reach) - 2 * edgeMargin) * tan(arcSweep / 2)
        let rowsHeight = reach.isFinite ? max(straightHeight, CGFloat(rowCount) * arcMinimumRowHeight) : straightHeight
        let height = rowsHeight * cos(arcSweep) + bow + 2 * edgeMargin
        return max(straightHeight, min(height, screenHeight * arcMaximumScreenShare))
    }

    private static func arc(rows: [[Key]], size: CGSize, dockSide: DockSide, reach: CGFloat) -> Result {
        let width = size.width
        let height = size.height
        let rowCount = CGFloat(rows.count)
        let areaWidth = arcAreaWidth(keyboardWidth: width, reach: reach)
        // The top row's outer edge starts upright at the docked side and ends as far up as its far corner is below the
        // top; the bottom row's inner one ends at the area's bottom (`arcHeight` has the same the other way round).
        let designWidth = max(1, min(areaWidth, height * arcMaximumWidthToHeight) - 2 * edgeMargin)
        let designHeight = max(1, (height - 2 * edgeMargin - designWidth * tan(arcSweep / 2)) / cos(arcSweep))
        let rowStep = designHeight / rowCount
        let widths = rowLetterWidths(rows)
        let widestRow = max(1, widths.map { $0.reduce(0, +) }.max() ?? 1)
        let unitAngle = arcSweep / widestRow
        let innerRadius = designWidth / sin(arcSweep) - designHeight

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
                    let innerRoom = (rowStep - keyGap) / 2
                    let outer = radius + innerRoom
                    let cornerRoom = max(0, outer * outer - halfWidth * halfWidth).squareRoot() - radius
                    // No key is below the space bar of the last row: what the corners of so wide a key
                    // would take from its height moves it farther in instead.
                    let isLowSpaceBar = key.width == .flexible && rowIndex == rows.count - 1
                    let halfHeight = isLowSpaceBar ? innerRoom : max(0.5, min(innerRoom, cornerRoom))
                    let distance = radius + min(0, cornerRoom - halfHeight)
                    placements.append(Placement(
                        id: key.id,
                        keyID: key.id,
                        row: rowIndex,
                        center: CGPoint(x: -distance * sin(center), y: -distance * cos(center)),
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

        // Scale the whole arc (pivot included) into the docked area, flush with its bottom corner: rows that do not
        // take the whole sweep leave it some room.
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

    // MARK: - Touch areas

    /// How far a key's touch area reaches past each side of the key, along the key's own axes.
    struct Reach: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    /// The farthest a touch area reaches past a side with no key beyond it.
    static let maximumReach: CGFloat = 12
    /// What two touch areas overlap by where they meet, so that rounding leaves no crack between them.
    static let reachOverlap: CGFloat = 0.5
    /// How much farther than at its narrow end a touch area may reach for the wide end of a wedge: toward the
    /// next key of the row (most beside the space bar, which is turned less than its neighbours), and toward another row.
    static let wedgeReach: (inRow: CGFloat, toNextRow: CGFloat) = (3, 1.5)

    /// The reach of every key of `placements` by its id, in a key area of `size`: half the way to the next key,
    /// or the whole way to the edge of the key area, so that no strip between two turned keys takes no
    /// touch. Where the gap is a wedge its wide end counts, and the two areas overlap a little at its narrow one.
    static func reaches(of placements: [Placement], in size: CGSize) -> [String: Reach] {
        let area = Placement(
            id: "", keyID: "", row: 0,
            center: CGPoint(x: size.width / 2, y: size.height / 2), size: size, angle: 0,
        )
        let rows = Dictionary(grouping: placements, by: \.row)
        // Each key a little larger than it is, so that a line drawn from the corner of a turned key does not slip past
        // the next one, nor one drawn up or down through between two keys of a row.
        let slots = rows.mapValues { row in
            row.map { key in
                var slot = key
                slot.size.width += 2 * keyGap
                return slot
            }
        }
        let tallerKeys = rows.mapValues { row in
            row.map { key in
                var slot = key
                slot.size.height += 4 * keyGap
                return slot
            }
        }
        return Dictionary(uniqueKeysWithValues: placements.map { key in
            let (halfWidth, halfHeight) = (key.size.width / 2, key.size.height / 2)
            /// Past the side whose middle is `middle` from that of the key, toward `neighbours`; `half` is half of that side.
            func reach(
                past middle: CGVector, along half: CGVector, toward neighbours: [Placement], wedge: CGFloat,
            ) -> CGFloat {
                let length = hypot(middle.dx, middle.dy)
                let outward = key.turned(CGVector(dx: middle.dx / length, dy: middle.dy / length))
                let starts = [-1, 0, 1].map { (share: CGFloat) -> CGPoint in
                    let offset = key.turned(CGVector(dx: middle.dx + share * half.dx, dy: middle.dy + share * half.dy))
                    return CGPoint(x: key.center.x + offset.dx, y: key.center.y + offset.dy)
                }
                // Half the way from each end and the middle of the side, where there is a key.
                let toKeys = starts.compactMap { start in
                    neighbours.compactMap { neighbour -> CGFloat? in
                        guard let crossing = neighbour.crossing(from: start, toward: outward), crossing.upperBound > 0
                        else { return nil }
                        return max(crossing.lowerBound, 0) / 2 + reachOverlap
                    }.min()
                }
                if let least = toKeys.min(), let most = toKeys.max(), least < maximumReach {
                    return min(most, least + wedge)
                }
                let toEdge = starts.compactMap { area.crossing(from: $0, toward: outward)?.upperBound }.max() ?? 0
                return min(max(toEdge, 0), maximumReach)
            }
            let beside = tallerKeys[key.row, default: []].filter { $0.id != key.id }
            return (key.id, Reach(
                top: reach(
                    past: CGVector(dx: 0, dy: -halfHeight), along: CGVector(dx: halfWidth, dy: 0),
                    toward: slots[key.row - 1, default: []], wedge: wedgeReach.toNextRow,
                ),
                left: reach(
                    past: CGVector(dx: -halfWidth, dy: 0), along: CGVector(dx: 0, dy: halfHeight),
                    toward: beside, wedge: wedgeReach.inRow,
                ),
                bottom: reach(
                    past: CGVector(dx: 0, dy: halfHeight), along: CGVector(dx: halfWidth, dy: 0),
                    toward: slots[key.row + 1, default: []], wedge: wedgeReach.toNextRow,
                ),
                right: reach(
                    past: CGVector(dx: halfWidth, dy: 0), along: CGVector(dx: 0, dy: halfHeight),
                    toward: beside, wedge: wedgeReach.inRow,
                ),
            ))
        })
    }

    // MARK: - Back to the straight keyboard

    /// `placements` with the place of each key on the straight keyboard of the same `rows`, whose key area has `size`;
    /// `letters` are the ids of the keys that type a letter.
    static func bentKeys(_ placements: [Placement], rows: [[Key]], size: CGSize, letters: Set<String>) -> BentKeys {
        let straight = layout(rows: rows, size: size, shape: .flat).placements.map { key in
            // The touch areas tile a row.
            let (width, height) = (key.size.width + keyGap, key.size.height + keyGap)
            return (key.id, CGRect(x: key.center.x - width / 2, y: key.center.y - height / 2, width: width, height: height))
        }
        let straightFrames = Dictionary(uniqueKeysWithValues: straight)
        let rowIndices = Set(placements.map(\.row)).sorted()
        return BentKeys(rows: rowIndices.map { row in
            placements.filter { $0.row == row }.sorted { $0.center.x < $1.center.x }.compactMap { placement in
                straightFrames[placement.keyID].map { frame in
                    BentKeys.Key(
                        id: placement.keyID,
                        center: placement.center,
                        size: placement.size,
                        angle: placement.angle,
                        straight: frame,
                        isLetter: letters.contains(placement.keyID),
                    )
                }
            }
        })
    }

    // MARK: - Geometry helpers

    /// Upright rectangles that together cover a turned key no farther than a few points beside it: pieces of it
    /// from its left end to its right one, each in the rectangle around it.
    static func slices(of placement: Placement) -> [CGRect] {
        let count = 8
        let (cosine, sine) = (cos(placement.angle), sin(placement.angle))
        let step = placement.size.width / CGFloat(count)
        let size = CGSize(
            width: step * abs(cosine) + placement.size.height * abs(sine),
            height: step * abs(sine) + placement.size.height * abs(cosine),
        )
        return (0 ..< count).map { index in
            let along = (CGFloat(index) + 0.5) * step - placement.size.width / 2
            return CGRect(
                origin: CGPoint(
                    x: placement.center.x + along * cosine - size.width / 2,
                    y: placement.center.y + along * sine - size.height / 2,
                ),
                size: size,
            )
        }
    }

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

private extension ErgonomicLayout.Placement {
    /// `vector` of the upright key, as the key is turned.
    func turned(_ vector: CGVector) -> CGVector {
        CGVector(
            dx: vector.dx * cos(angle) - vector.dy * sin(angle),
            dy: vector.dx * sin(angle) + vector.dy * cos(angle),
        )
    }

    /// From where to where on its way from `start` toward `direction` (of length 1) a line is in the key; nil when
    /// it misses it.
    func crossing(from start: CGPoint, toward direction: CGVector) -> ClosedRange<CGFloat>? {
        let (x, y) = (start.x - center.x, start.y - center.y)
        let along: [(offset: CGFloat, step: CGFloat, half: CGFloat)] = [
            (x * cos(angle) + y * sin(angle), direction.dx * cos(angle) + direction.dy * sin(angle), size.width / 2),
            (y * cos(angle) - x * sin(angle), direction.dy * cos(angle) - direction.dx * sin(angle), size.height / 2),
        ]
        var (entry, exit) = (-CGFloat.infinity, CGFloat.infinity)
        for axis in along {
            guard abs(axis.step) > 1e-9 else {
                guard abs(axis.offset) <= axis.half else { return nil }
                continue
            }
            let edges = [(-axis.half - axis.offset) / axis.step, (axis.half - axis.offset) / axis.step]
            entry = max(entry, edges.min() ?? entry)
            exit = min(exit, edges.max() ?? exit)
        }
        return entry <= exit ? entry ... exit : nil
    }
}

/// Ergonomic layout experiment: the D + J shaping gesture. Hold D and J together for `holdDelay`,
/// then move the two fingers: up and down together for the smile's curve, apart and together for
/// the fan split, one finger outward alone for an arc (`ErgonomicShapeGesture`). Two independent
/// axes:
/// - the curve, 0 flat … 1 the deepest smile (`maximumCurvature`), from the fingers' average
///   vertical move: up deepens it, down flattens it;
/// - the horizontal axis, -1 the flat keyboard (Normal) … 0 the shape the gesture started on …
///   1 the fan split, from the change in the fingers' horizontal distance: apart morphs the keys
///   into the fan, together back and on into the flat keyboard (a pinch of ~30 pt keeps Normal).
enum ErgonomicShaping {
    /// How long both keys are held before the gesture takes over (no key types then).
    static let holdDelay: TimeInterval = 0.25
    /// The two keys held, by their role: the left hand's (D's place) and the right hand's (J's).
    static let triggerKeys: (left: String, right: String) = (left: "d", right: "j")
    /// `triggerKeys` as a set.
    static let keys: Set<String> = [triggerKeys.left, triggerKeys.right]
    /// D's and J's places on a letter page: the 3rd and 7th typing key of the home row.
    static let triggerKeyIndices: (left: Int, right: Int) = (left: 2, right: 6)

    /// The keys in D's and J's places, by key id, to their role (`triggerKeys.left` / `.right`),
    /// whatever they type: Tâi-lô, POJ and English QWERTY, the MOE and TPS layouts and custom
    /// layouts alike. `typingRows` holds every row of the page (none dropped), each as its typing
    /// keys' ids in order, without Shift, Backspace, the space bar or page keys. The home row is
    /// the third from the bottom, above the Z row and the space bar's row. Empty when the page
    /// has no such row with a 7th typing key.
    static func triggerRoles(typingRows: [[String]]) -> [String: String] {
        guard typingRows.count >= 3 else { return [:] }
        let home = typingRows[typingRows.count - 3]
        guard home.count > triggerKeyIndices.right else { return [:] }
        let left = home[triggerKeyIndices.left]
        let right = home[triggerKeyIndices.right]
        guard left != right else { return [:] }
        return [left: triggerKeys.left, right: triggerKeys.right]
    }

    /// The smile's curvature range (multiples of its designed lift, 1 the default, 0 flat).
    static let minimumCurvature: CGFloat = 0
    static let maximumCurvature: CGFloat = 3
    /// The flattest curve that is kept, half as deep as the designed one: a flatter one looks straight.
    static let leastKeptCurvature: CGFloat = 0.5
    /// A move up to this (per axis, or per finger) counts as none: lifting then changes nothing.
    static let deadZone: CGFloat = 12
    /// How far a finger (or the fingers' horizontal distance) moves before the gesture's kind
    /// (both fingers, or one for an arc) is decided. It stays decided until both are back within `deadZone`
    /// of their start, but for an arc whose other finger goes outward by this much too: the two go apart.
    static let lockDistance: CGFloat = 20
    /// The common upward move beyond `deadZone` that takes the curve over its whole range (flat
    /// to the deepest): the default smile (a third of the range) is 40 pt up from flat.
    static let fullCurveDrag: CGFloat = 120
    /// The spread beyond `deadZone`, as a share of the key area's width, from no fan to the fan.
    static let fullFanSpreadFraction: CGFloat = 0.3
    /// The pinch beyond `deadZone` from the starting shape to the flat keyboard: a lift keeps
    /// Normal past half of it (12 + 20 = 32 pt of pinch).
    static let fullPinch: CGFloat = 40
    /// From this fan progress on a lift keeps the fan split.
    static let fanThreshold: CGFloat = 0.5

    /// The curve progress (0 … 1) of a smile at `curvature`.
    static func curveProgress(forCurvature curvature: CGFloat) -> CGFloat {
        let clamped = min(maximumCurvature, max(minimumCurvature, curvature))
        return (clamped - minimumCurvature) / (maximumCurvature - minimumCurvature)
    }

    /// The smile's curvature at curve progress `curve` (clamped to 0 … 1).
    static func curvature(forCurveProgress curve: CGFloat) -> CGFloat {
        minimumCurvature + min(1, max(0, curve)) * (maximumCurvature - minimumCurvature)
    }

    /// `move` less the dead zone: 0 within it, else the part beyond it, signed.
    static func beyondDeadZone(_ move: CGFloat) -> CGFloat {
        abs(move) <= deadZone ? 0 : move - (move > 0 ? deadZone : -deadZone)
    }

    /// The curve once the fingers rose `rise` on average (positive: up; y grows downward, so
    /// this is minus their average vertical move), from `start`; clamped to 0 … 1.
    static func curveProgress(start: CGFloat, rise: CGFloat) -> CGFloat {
        min(1, max(0, start + beyondDeadZone(rise) / fullCurveDrag))
    }

    /// The horizontal axis once the fingers' horizontal distance changed by `spread` (positive:
    /// apart) on a key area `width` wide, from `start`; -1 … 1. Above 0 a point of spread is worth
    /// `1 / (fullFanSpreadFraction · width)`, below 0 `1 / fullPinch`, so pinching from the fan
    /// passes back through the shape it started from before the flat keyboard.
    static func fanProgress(start: CGFloat, spread: CGFloat, width: CGFloat) -> CGFloat {
        let span = max(1, width * fullFanSpreadFraction)
        let clamped = min(1, max(-1, start))
        let distance = (clamped >= 0 ? clamped * span : clamped * fullPinch) + beyondDeadZone(spread)
        return distance >= 0 ? min(1, distance / span) : max(-1, distance / fullPinch)
    }
}

/// Ergonomic layout experiment: the D + J gesture as a whole, from any shape (the flat normal
/// keyboard, the smile, the fan split or a one-hand arc). Once a finger has moved `lockDistance`
/// the gesture's kind is decided (`classify`):
/// - only D moved, outward (left) along the row, J still (within `stillFinger`): the keys morph
///   from where they started into the LEFT-hand arc, further by D's leftward distance; only J
///   moved outward (right), D still: the RIGHT-hand arc. Dragging back reverses it.
/// - anything else: symmetric, both axes of `ErgonomicShaping` at once: the average vertical move
///   sets the curve, the change in horizontal distance spreads into the fan or pinches into the
///   flat keyboard, each with its own dead zone, so a deep smile can then be spread into the fan.
///   From an arc the horizontal axis starts at 0 on the arc itself (the curve does not show there).
/// Before the kind is decided (`Kind.still`) nothing changes.
enum ErgonomicShapeGesture {
    /// What the keys were when the gesture took over.
    enum Source: Equatable {
        /// The flat keyboard, the smile or the fan split: its curve and fan progress.
        case shaped(curve: CGFloat, fan: CGFloat)
        /// The one-hand arc on this hand.
        case arc(ErgonomicLayout.DockSide)
    }

    /// Which way the two fingers move.
    enum Kind: Equatable {
        /// Not decided yet (or back at the start): nothing changes.
        case still
        case symmetric
        case leftArc
        case rightArc
    }

    /// What the keys show.
    struct Preview: Equatable {
        /// The smile's curve progress (0 flat … 1 deepest).
        var curve: CGFloat
        /// The horizontal axis: 0 the source shape (the smile at `curve`, or the source arc), up to
        /// 1 morphed into the fan split (bowed by `curve`), down to -1 into the flat keyboard.
        var fan: CGFloat
        /// The arc an asymmetric drag morphs toward; nil for none.
        var arc: ErgonomicLayout.DockSide?
        /// How far the keys have morphed from the shape above into `arc` (0 … 1).
        var arcFraction: CGFloat = 0
    }

    /// What a lift stores: the shape, and for the smile (and a curved fan) its curvature.
    struct Outcome: Equatable {
        var choice: ErgonomicShapeChoice
        var curvature: CGFloat?
    }

    /// A finger that moved less than this stays put for the arc drags.
    static let stillFinger: CGFloat = ErgonomicShaping.deadZone
    /// A spread locks before either finger moved `lockDistance` only when each finger made at
    /// least this share of it (both moving, not one dragging while the other jitters).
    static let spreadShare: CGFloat = 1.0 / 3
    /// How far the one moving finger goes outward before the keys start toward an arc.
    static let arcThreshold: CGFloat = ErgonomicShaping.lockDistance
    /// The drag beyond `arcThreshold`, as a share of the key area's width, that reaches the arc.
    static let arcFullDragFraction: CGFloat = 0.3
    /// From this far down the horizontal axis a lift keeps Normal.
    static let normalThreshold: CGFloat = -0.5

    /// The source for the shape the keys are drawn in (`curvature`: the stored smile's, which the
    /// fan split's rows also bow by).
    static func source(
        shape: ErgonomicLayout.Shape,
        curvature: CGFloat,
        dockSide: ErgonomicLayout.DockSide,
    ) -> Source {
        switch shape {
        case .flat: .shaped(curve: 0, fan: 0)
        case .smile: .shaped(curve: ErgonomicShaping.curveProgress(forCurvature: curvature), fan: 0)
        case .fanSplit: .shaped(curve: ErgonomicShaping.curveProgress(forCurvature: curvature), fan: 1)
        case .oneHandArc: .arc(dockSide)
        }
    }

    /// What the keys show when the gesture takes over: the source shape.
    static func start(_ source: Source) -> Preview {
        switch source {
        case let .shaped(curve, fan): Preview(curve: min(1, max(0, curve)), fan: min(1, max(0, fan)))
        case .arc: Preview(curve: 0, fan: 0)
        }
    }

    /// The gesture's kind from D's and J's moves since it took over (y grows downward): still
    /// until a finger moved `lockDistance`, or both fingers moved apart or together by that much
    /// between them (each its share, `spreadShare`); an arc when one finger itself moved
    /// `lockDistance`, mostly outward along the row, with the other within `stillFinger`; else
    /// symmetric. A spread of two short moves is never an arc, and one finger's drag with the
    /// other's small jitter waits for that finger rather than locking as a spread.
    static func classify(dMove: CGVector, jMove: CGVector) -> Kind {
        let dDistance: CGFloat = hypot(dMove.dx, dMove.dy)
        let jDistance: CGFloat = hypot(jMove.dx, jMove.dy)
        let spread: CGFloat = abs(jMove.dx - dMove.dx)
        let fingerMoved = max(dDistance, jDistance) >= ErgonomicShaping.lockDistance
        let bothSpread = spread >= ErgonomicShaping.lockDistance
            && min(abs(dMove.dx), abs(jMove.dx)) >= spread * spreadShare
        guard fingerMoved || bothSpread else { return .still }
        if fingerMoved, jDistance < stillFinger, dMove.dx < 0, -dMove.dx > abs(dMove.dy) {
            return .leftArc
        }
        if fingerMoved, dDistance < stillFinger, jMove.dx > 0, jMove.dx > abs(jMove.dy) {
            return .rightArc
        }
        return .symmetric
    }

    /// How far toward an arc a drag of the moving finger outward by `drag` goes, on a key area
    /// `width` wide: 0 up to `arcThreshold`, 1 after a further `arcFullDragFraction` of the width.
    static func arcFraction(drag: CGFloat, width: CGFloat) -> CGFloat {
        let span = max(1, width * arcFullDragFraction)
        return min(1, max(0, (drag - arcThreshold) / span))
    }

    /// What the keys show once D moved `dMove` and J `jMove` since the gesture took over, the
    /// gesture being of `kind`.
    static func preview(source: Source, kind: Kind, dMove: CGVector, jMove: CGVector, width: CGFloat) -> Preview {
        let origin = start(source)
        switch kind {
        case .still:
            return origin
        case .symmetric:
            return Preview(
                curve: ErgonomicShaping.curveProgress(start: origin.curve, rise: -(dMove.dy + jMove.dy) / 2),
                // D is left of J on every shape: their distance grows by J's move minus D's.
                fan: ErgonomicShaping.fanProgress(start: origin.fan, spread: jMove.dx - dMove.dx, width: width),
            )
        case .leftArc:
            return Preview(curve: origin.curve, fan: origin.fan, arc: .left, arcFraction: arcFraction(drag: -dMove.dx, width: width))
        case .rightArc:
            return Preview(curve: origin.curve, fan: origin.fan, arc: .right, arcFraction: arcFraction(drag: jMove.dx, width: width))
        }
    }

    /// `preview(source:kind:dMove:jMove:width:)` of the kind these moves alone decide.
    static func preview(source: Source, dMove: CGVector, jMove: CGVector, width: CGFloat) -> Preview {
        preview(source: source, kind: classify(dMove: dMove, jMove: jMove), dMove: dMove, jMove: jMove, width: width)
    }

    /// The arc the keys are more than halfway into, if any.
    private static func chosenArc(_ preview: Preview) -> ErgonomicLayout.DockSide? {
        guard let side = preview.arc, preview.arcFraction >= 0.5 else { return nil }
        return side
    }

    private static func arcChoice(_ side: ErgonomicLayout.DockSide) -> ErgonomicShapeChoice {
        side == .left ? .leftArc : .rightArc
    }

    /// What a lift at `preview` stores. The fan keeps the curve as the smile's curvature when it
    /// has one. A curve under `leastKeptCurvature` is none: a smile is then Normal, and a fan leaves the
    /// stored curvature, so the smile is never stored flat.
    static func outcome(source: Source, preview: Preview) -> Outcome {
        if let side = chosenArc(preview) {
            return Outcome(choice: arcChoice(side))
        }
        if preview.fan <= normalThreshold {
            return Outcome(choice: .normal)
        }
        let curvature = ErgonomicShaping.curvature(forCurveProgress: preview.curve)
        let isCurved = curvature >= ErgonomicShaping.leastKeptCurvature
        if preview.fan >= ErgonomicShaping.fanThreshold {
            return Outcome(choice: .fanSplit, curvature: isCurved ? curvature : nil)
        }
        if case let .arc(side) = source {
            return Outcome(choice: arcChoice(side))
        }
        if !isCurved {
            return Outcome(choice: .normal)
        }
        return Outcome(choice: .smile, curvature: curvature)
    }

    /// The badge while shaping: the shape a lift now would keep.
    static func badge(source: Source, preview: Preview) -> String {
        outcome(source: source, preview: preview).choice.name
    }
}

/// One D + J gesture under way: where the two fingers took over, the kind it is locked to and
/// what the keys show now.
struct ErgonomicShapeTracker {
    let source: ErgonomicShapeGesture.Source
    let dStart: CGPoint
    let jStart: CGPoint
    let width: CGFloat
    /// `.still` until decided (`ErgonomicShapeGesture.classify`), then kept until both fingers
    /// are back within the dead zone of where they started; an arc also until both went outward.
    private(set) var kind: ErgonomicShapeGesture.Kind = .still
    private(set) var preview: ErgonomicShapeGesture.Preview

    init(source: ErgonomicShapeGesture.Source, dStart: CGPoint, jStart: CGPoint, width: CGFloat) {
        self.source = source
        self.dStart = dStart
        self.jStart = jStart
        self.width = width
        preview = ErgonomicShapeGesture.start(source)
    }

    /// What a lift now stores.
    var outcome: ErgonomicShapeGesture.Outcome {
        ErgonomicShapeGesture.outcome(source: source, preview: preview)
    }

    var badge: String {
        outcome.choice.name
    }

    /// The fingers are at `d` and `j`. Returns whether the preview changed and whether the shape a
    /// lift would keep changed with it (a haptic tick).
    mutating func move(d: CGPoint, j: CGPoint) -> (changed: Bool, outcomeChanged: Bool) {
        let dMove = CGVector(dx: d.x - dStart.x, dy: d.y - dStart.y)
        let jMove = CGVector(dx: j.x - jStart.x, dy: j.y - jStart.y)
        let deadZone = ErgonomicShaping.deadZone
        if hypot(dMove.dx, dMove.dy) < deadZone, hypot(jMove.dx, jMove.dy) < deadZone {
            kind = .still
        } else if kind == .still {
            kind = ErgonomicShapeGesture.classify(dMove: dMove, jMove: jMove)
        } else if min(-dMove.dx, jMove.dx) >= ErgonomicShaping.lockDistance {
            // No arc after all: one thumb was ahead of the other, as it always is, and the two go apart.
            kind = .symmetric
        }
        let next = ErgonomicShapeGesture.preview(source: source, kind: kind, dMove: dMove, jMove: jMove, width: width)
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
    /// The keys for a D + J gesture's `preview` from `source`: the source shape (the smile at the
    /// curve, or the source arc), morphed along the horizontal axis into the fan split (above 0)
    /// or the flat keyboard (below 0), then toward the preview's arc.
    static func shaped(
        rows: [[Key]],
        size: CGSize,
        source: ErgonomicShapeGesture.Source,
        preview: ErgonomicShapeGesture.Preview,
        arcReach: CGFloat = .infinity,
    ) -> Result {
        let curvature = ErgonomicShaping.curvature(forCurveProgress: preview.curve)
        let start: [Placement] = if case let .arc(side) = source {
            layout(rows: rows, size: size, shape: .oneHandArc, dockSide: side, arcReach: arcReach).placements
        } else {
            layout(rows: rows, size: size, shape: .smile, smileCurvature: curvature).placements
        }
        let base: [Placement]
        if preview.fan > 0 {
            let fanKeys = layout(rows: rows, size: size, shape: .fanSplit, smileCurvature: curvature).placements
            base = morph(from: start, to: fanKeys, fraction: preview.fan)
        } else if preview.fan < 0 {
            base = morph(from: start, to: layout(rows: rows, size: size, shape: .flat).placements, fraction: -preview.fan)
        } else {
            base = start
        }
        guard let side = preview.arc, preview.arcFraction > 0 else {
            return Result(placements: base, pivot: nil, rowRadii: [])
        }
        let arc = layout(rows: rows, size: size, shape: .oneHandArc, dockSide: side, arcReach: arcReach)
        return Result(
            placements: morph(from: base, to: arc.placements, fraction: preview.arcFraction),
            pivot: nil,
            rowRadii: [],
        )
    }
}
