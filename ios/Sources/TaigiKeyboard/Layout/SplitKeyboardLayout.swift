// Split keyboard geometry: how wide the empty gap between the halves is, where each key row
// breaks, and how wide each key of a half is. LayoutConverter builds the rows; this file only
// decides. Mirrors Android `SplitKeyboardPolicy` (gap and row rules) without the hinge clearance:
// iOS cannot see a hinge (`SplitKeyboardTrigger`).

import CoreGraphics

enum SplitKeyboardLayout {
    // CROSS-PLATFORM INVARIANT — mirrors Android `SplitKeyboardPolicy` MIN_SPLIT_GAP_FRACTION,
    // MIN_SPLIT_GAP_DP, MAX_SPLIT_HALF_WIDTH_DP and MIN_SPLIT_HALF_WIDTH_DP (points for dp).
    static let minimumGapFraction: CGFloat = 0.18
    static let minimumGapWidth: CGFloat = 96
    static let maximumHalfWidth: CGFloat = 300
    static let minimumHalfWidth: CGFloat = 180

    /// Share of a whole (unsplit) row a letter key takes: the base of the `LayoutConstants`
    /// percentages (Shift 0.13 is 1.3 letter keys).
    static let unsplitLetterShare: CGFloat = 0.1

    /// Fewest letter keys a half is sized for: half of a 10-key row, so a page whose halves are
    /// all short keeps phone-sized keys instead of stretching them.
    static let minimumLettersPerHalf: CGFloat = 5

    /// Two equal halves flush with the keyboard's edges and an empty gap between them.
    struct Geometry: Equatable {
        /// The full width of the keyboard's view, side safe area included: split rows reach
        /// into it (`SplitKeyboardTrigger.State.sideSafeArea`).
        var keyboardWidth: CGFloat
        var gapWidth: CGFloat

        var halfWidth: CGFloat {
            (keyboardWidth - gapWidth) / 2
        }

        /// The gap's share of the row, what `LayoutConverter` lays the rows out with.
        var gapFraction: CGFloat {
            gapWidth / keyboardWidth
        }
    }

    /// Android's no-fold geometry: the gap is the largest of 18% of the width, 96 pt and what
    /// keeps each half at most 300 pt, capped so each half stays at least 180 pt. Nil (whole rows)
    /// when even no gap at all leaves halves of 180 pt.
    static func geometry(keyboardWidth width: CGFloat) -> Geometry? {
        guard width > 0 else { return nil }
        let maximumGap = width - 2 * minimumHalfWidth
        guard maximumGap > 0 else { return nil }
        let gap = max(width * minimumGapFraction, minimumGapWidth, width - 2 * maximumHalfWidth)
        return Geometry(keyboardWidth: width, gapWidth: min(gap, maximumGap))
    }

    /// The geometry of a split forced on a screen that does not split by itself (iOS only): the
    /// same gap, narrowed as far as Android's 96 pt minimum where the halves would otherwise fall
    /// under 180 pt. Nil (whole rows) on a keyboard narrower than 456 pt, the width of two 180 pt
    /// halves and a 96 pt gap: every iPhone in portrait except the outer screen of a book-style
    /// foldable (466 pt).
    static func manualGeometry(keyboardWidth width: CGFloat) -> Geometry? {
        guard let split = geometry(keyboardWidth: width), split.gapWidth >= minimumGapWidth else { return nil }
        return split
    }

    // MARK: - Rows

    /// The two halves of `row`. Mirrors Android `SplitKeyboardPolicy.splitRow`:
    /// - A space bar at or before the midpoint (`(count + 1) / 2`) repeats at the inner edge of
    ///   both halves, so either thumb reaches it.
    /// - A row of an odd number (at least 3) of keys and no space bar repeats its center key in
    ///   both halves: `v` on the 9-key Shift–Backspace rows, `g` on the 9-key home rows, the
    ///   center key of the 9-key symbol rows.
    /// - Any other row (even rows, and TPS's bottom row with its space bar after the midpoint)
    ///   breaks at the midpoint with nothing repeated.
    static func halves(of row: [KeyDef]) -> (left: [KeyDef], right: [KeyDef]) {
        guard !row.isEmpty else { return ([], []) }
        let midSplit = (row.count + 1) / 2
        let spaceIndex = row.firstIndex(of: .space)
        if let spaceIndex, spaceIndex <= midSplit {
            return (Array(row[...spaceIndex]), Array(row[spaceIndex...]))
        }
        if spaceIndex == nil, row.count >= 3, row.count % 2 == 1 {
            return (Array(row[..<midSplit]), Array(row[(midSplit - 1)...]))
        }
        return (Array(row[..<midSplit]), Array(row[midSplit...]))
    }

    // MARK: - Key widths

    /// How a key of a half is sized, in letter keys.
    enum KeySize: Equatable {
        /// Scales with the letter width and never shrinks: a character key is 1, the 文 key its
        /// scale. Keeps the letter keys the same width on every row and in both halves.
        case letters(CGFloat)
        /// A function key's width before the split (Shift 1.3, Return 1.5, …). Shrinks to fit
        /// when its half is full, like the Shift key beside the repeated `v`.
        case fixed(CGFloat)
        /// A space bar: takes what its half leaves.
        case flexible

        /// The least a key of this size takes when it shrinks: a letter key, the 文 key all
        /// of its width, a function key that is narrower than a letter key all of its own.
        var minimumLetters: CGFloat {
            switch self {
            case let .letters(scale): scale
            case let .fixed(scale): min(scale, 1)
            case .flexible: 1
            }
        }
    }

    /// The letter-key width on a split page, in the unit of `halfWidth`: the widest half (keys at
    /// their minimum) fills its half, and no half is sized for fewer than five letters.
    /// The built-in pages all come to five letter keys a half.
    static func letterWidth(halves: [[KeySize]], halfWidth: CGFloat) -> CGFloat {
        let widest = halves.map { half in half.reduce(0) { $0 + $1.minimumLetters } }.max() ?? 0
        return halfWidth / max(minimumLettersPerHalf, widest)
    }

    /// The width of each key of `half`, and the room it leaves unused, in the unit of `halfWidth`.
    /// Letter keys take `letterWidth` each; function keys their width before the split, scaled
    /// down together when they do not fit; space bars share the rest. A half with no space bar
    /// that is not full leaves `slack`: the caller adds it to the gap, so the keys stay flush
    /// with the keyboard's outer edge (Android aligns the halves the same way).
    static func widths(
        of half: [KeySize],
        letterWidth: CGFloat,
        halfWidth: CGFloat,
    ) -> (widths: [CGFloat], slack: CGFloat) {
        var letters: CGFloat = 0
        var fixed: CGFloat = 0
        var flexibleCount = 0
        for size in half {
            switch size {
            case let .letters(scale): letters += scale * letterWidth
            case let .fixed(scale): fixed += scale * letterWidth
            case .flexible: flexibleCount += 1
            }
        }
        let roomForFixed = max(0, halfWidth - letters - CGFloat(flexibleCount) * letterWidth)
        let fixedScale: CGFloat = fixed > roomForFixed ? roomForFixed / fixed : 1
        let fixedTotal = fixed * fixedScale
        let rest = max(0, halfWidth - letters - fixedTotal)
        let flexibleWidth = flexibleCount > 0 ? rest / CGFloat(flexibleCount) : 0
        let widths = half.map { size -> CGFloat in
            switch size {
            case let .letters(scale): scale * letterWidth
            case let .fixed(scale): scale * letterWidth * fixedScale
            case .flexible: flexibleWidth
            }
        }
        return (widths, flexibleCount > 0 ? 0 : rest)
    }
}
