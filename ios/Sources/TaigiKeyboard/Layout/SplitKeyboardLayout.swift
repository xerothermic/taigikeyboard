// Split keyboard geometry: where each key row breaks into a left and a right half, and how wide
// the empty gap between them is. LayoutConverter builds the rows; this file only decides.

import CoreGraphics

enum SplitKeyboardLayout {
    /// Share of the keyboard width the empty gap between the halves takes. Wide enough to keep
    /// every row's gap over the middle of the screen (where a foldable's hinge is) despite the row
    /// stagger, narrow enough to keep the keys larger than on a phone.
    /// Starting value, to be tuned on a device; Android should take the same value when #1005 lands.
    static let defaultGapFraction: CGFloat = 0.25

    /// Widest gap a reported fold may ask for; past it the halves get too narrow to type on.
    static let maximumGapFraction: CGFloat = 0.5

    /// The gap for a keyboard `keyboardWidth` wide. The gap sits in the middle of the rows, so
    /// when the system reports where the fold crosses the keyboard (`foldMinX ... foldMaxX`, in the
    /// keyboard's coordinates, margins included) the gap grows until it covers the fold on both
    /// sides of the middle. Rounded to hundredths, so a fold frame that wobbles between layout
    /// passes does not rebuild the layout each time.
    static func gapFraction(foldSpan: ClosedRange<CGFloat>?, keyboardWidth: CGFloat) -> CGFloat {
        guard let foldSpan, keyboardWidth > 0 else { return defaultGapFraction }
        let middle = keyboardWidth / 2
        let reach = max(abs(foldSpan.lowerBound - middle), abs(foldSpan.upperBound - middle))
        let covering = (2 * reach / keyboardWidth * 100).rounded(.up) / 100
        return min(max(defaultGapFraction, covering), maximumGapFraction)
    }

    /// The two halves of `row`. The split point balances the key widths of the halves (a tie puts
    /// the extra key on the left, like the iPad split keyboard: `q w e r t | y u i o p`,
    /// `a s d f g | h j k l`). A row with a space bar gets one in each half, so either thumb can
    /// type a space; no other key repeats.
    static func halves(of row: [KeyDef]) -> (left: [KeyDef], right: [KeyDef]) {
        guard let spaceIndex = row.firstIndex(of: .space) else {
            let split = balancedSplitIndex(of: row)
            return (Array(row[..<split]), Array(row[split...]))
        }
        var others = row
        others.remove(at: spaceIndex)
        // Index into `others`: its first `split` keys go left.
        let split = balancedSplitIndex(of: others)
        if spaceIndex <= split {
            // The space bar sits in the left half (or right at the split): the left half keeps it
            // where it is, the right half opens with a second one.
            return (Array(row[...split]), [.space] + row[(split + 1)...])
        }
        // The space bar sits in the right half: the left half closes with a second one.
        return (Array(row[..<split]) + [.space], Array(row[split...]))
    }

    /// The index that splits `row` into two halves of the most equal width. A space bar weighs
    /// nothing: it stretches to fill whatever its half leaves.
    static func balancedSplitIndex(of row: [KeyDef]) -> Int {
        let total = row.map(weight(of:)).reduce(0, +)
        var bestIndex = 0
        var bestImbalance = CGFloat.infinity
        var leftWidth: CGFloat = 0
        for index in 0 ... row.count {
            if index > 0 {
                leftWidth += weight(of: row[index - 1])
            }
            let imbalance = abs(2 * leftWidth - total)
            // On a tie the later index wins, so the left half gets the extra key. The tolerance
            // keeps a tie a tie when the weights (0.13 × 10, …) are not exact in binary.
            if imbalance <= bestImbalance + 1e-9 {
                bestImbalance = imbalance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// A key's width in letter-key units, after the portrait widths in `LayoutConstants`
    /// (a letter key is a tenth of the row there). Only used to pick the split point.
    static func weight(of key: KeyDef) -> CGFloat {
        switch key {
        case .char: 1
        case .space: 0
        case .shift, .backspace: LayoutConstants.shiftBackspace * 10
        case .numeric, .symbolic, .alphabetic, .globe, .emoji: LayoutConstants.BottomSystemButton.portrait * 10
        case .return, .translate: LayoutConstants.ReturnButton.portrait * 10
        }
    }
}
