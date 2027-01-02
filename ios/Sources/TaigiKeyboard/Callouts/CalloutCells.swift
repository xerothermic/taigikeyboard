// Which cell of an open long-press callout the finger is on.

import CoreGraphics

/// The row of cells that a long press opens above its key: from the key's cap on, away from the nearer edge of the
/// screen, each as wide as the cap.
///
/// KeyboardKit picks a cell on every move as well, but counts them in other steps than it draws them: 0.8 of the key's
/// width with the gap around the cap, from the key's edge on. The farther the finger goes, the more that pick is ahead of
/// it, and past the last cell it falls back to the first one. So the action handler picks the cell that is above the
/// finger, by handing KeyboardKit a place that it counts to there (`ActionHandler.pickCalloutCell`).
///
/// How KeyboardKit draws and counts is in its last open-source version, 9.9 (`Callouts.ActionCallout`,
/// `CalloutContext.updateSecondaryActionsSelection`). That 11.3.2 does the same is held by `KeyboardRealTouchTests`.
struct CalloutCells {
    /// The widest that KeyboardKit draws a cell, and takes a key for when it counts
    /// (`KeyboardCalloutStyle.actionItemMaxSize`).
    private static let maxWidth: CGFloat = 50
    /// The shortest step in which it counts.
    private static let minStep: CGFloat = 20
    /// How far a finger wanders that rests (`UILongPressGestureRecognizer.allowableMovement`).
    private static let restingDistance: CGFloat = 10

    /// The key with the gap around its cap. Of a turned key: the upright rectangle around it.
    let keyWidth: CGFloat
    /// The gap beside the cap.
    let inset: CGFloat
    let count: Int
    /// Whether the cells go to the right from the key's left edge, else to the left from its right one.
    let isLeading: Bool

    /// The cell above a finger that is at `x` and came down at `start`, both from the key's left edge; 0 is the first
    /// one, above the key. A finger that rests stays with that one, wherever on the key it came down. One that is past
    /// the last cell stays with the last.
    func index(at x: CGFloat, from start: CGFloat) -> Int {
        guard abs(x - start) >= Self.restingDistance else { return 0 }
        let cell = min(keyWidth - 2 * inset, Self.maxWidth)
        guard cell > 0 else { return 0 }
        let way = isLeading ? x - inset : keyWidth - inset - x
        return min(max(Int(way / cell), 0), count - 1)
    }

    /// A place, from the key's left edge, where KeyboardKit picks the cell `index` with its `dragIndexScaleFactor` at
    /// `scale`: the middle of its own step there.
    func place(picking index: Int, scale: CGFloat) -> CGFloat {
        let step = max(Self.minStep, scale * min(keyWidth, Self.maxWidth))
        let way = (CGFloat(index) + 0.5) * step
        // To the left it counts from one step beside the key's left edge.
        return isLeading ? way : step - way
    }
}
