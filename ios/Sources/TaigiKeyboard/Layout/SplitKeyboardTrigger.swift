// When the split keyboard turns on. Mirrors Android `SplitKeyboardPolicy.isSplitEligible` /
// `resolveSplitSpec`. iOS gives a keyboard extension no fold, hinge or posture state, so where
// Android accepts a vertical fold, iOS accepts a near-square phone screen (what an unfolded
// foldable looks like from inside the extension). If Apple adds a fold API that extensions may
// read, it replaces that stand-in in `isEligible(_:)` and nothing else changes.

import CoreGraphics

enum SplitKeyboardTrigger {
    /// What the keyboard extension can observe about where it is shown.
    struct Metrics: Equatable {
        /// Width of the keyboard's own view, in points.
        var keyboardWidth: CGFloat
        /// Size of the screen the keyboard is on, in points (orientation-dependent).
        var screenSize: CGSize
        /// `UIUserInterfaceIdiom.phone`: only a phone gets the near-square stand-in for a fold.
        var isPhone: Bool
    }

    /// What the keyboard shows now. Equatable so the controller re-renders only on a change.
    struct State: Equatable {
        /// The window could split (`isEligible(_:)`): the in-keyboard settings panel and the
        /// toolbar callout offer the Split toggle only then.
        var isEligible: Bool
        /// The geometry the rows split with now, or nil when they stay whole.
        var geometry: SplitKeyboardLayout.Geometry?

        static let whole = State(isEligible: false, geometry: nil)
    }

    /// Narrowest keyboard that splits, and smallest screen side that counts as a large screen:
    /// Android's `MIN_SPLIT_CONTAINER_WIDTH_DP` and `LARGE_SCREEN_SW_DP` (600), points standing in
    /// for dp. Every iPhone so far is narrower than 600 pt in portrait and shorter in landscape.
    static let minimumKeyboardWidth: CGFloat = 600
    static let minimumScreenSmallestSide: CGFloat = 600

    /// Most oblong phone screen (long side / short side) that stands in for a vertical fold.
    /// Phones are about 2.17 (19.5:9; the iPhone SE 1.78), so a phone in landscape, wide enough
    /// to pass the width test, stays whole. An unfolded book-style foldable is close to square
    /// (about 1.2 to 1.45) and its smaller side can be under 600 pt.
    static let maximumFoldableAspectRatio: CGFloat = 1.6

    /// Whether the window could split: a keyboard at least 600 pt wide, on a large screen
    /// (smaller side at least 600 pt, like an Android tablet or an iPad) or on a near-square
    /// phone screen (iOS's stand-in for Android's vertical fold).
    static func isEligible(_ metrics: Metrics) -> Bool {
        guard metrics.keyboardWidth >= minimumKeyboardWidth else { return false }
        let longSide = max(metrics.screenSize.width, metrics.screenSize.height)
        let shortSide = min(metrics.screenSize.width, metrics.screenSize.height)
        guard shortSide > 0 else { return false }
        let isLargeScreen = shortSide >= minimumScreenSmallestSide
        let isNearSquarePhone = metrics.isPhone && longSide / shortSide <= maximumFoldableAspectRatio
        return isLargeScreen || isNearSquarePhone
    }

    /// The split state for `metrics` under the Split Keyboard setting and one-handed mode.
    /// One-handed mode takes precedence while on, without clearing the setting; a width whose
    /// halves cannot reach `SplitKeyboardLayout.minimumHalfWidth` stays whole. Which keyboard pages
    /// split is decided when the layout is built (`CustomLayoutService.isSplittable(_:)`).
    static func resolve(metrics: Metrics, isEnabled: Bool, oneHandedMode: OneHandedMode) -> State {
        guard isEligible(metrics) else { return .whole }
        guard isEnabled, oneHandedMode == .off else { return State(isEligible: true, geometry: nil) }
        return State(isEligible: true, geometry: SplitKeyboardLayout.geometry(keyboardWidth: metrics.keyboardWidth))
    }

    /// The Split callout cell's tap: split on turns it off; anything else (split off, or a
    /// one-handed side docked) leaves one-handed mode and turns split on.
    /// Mirrors Android `SplitKeyboardPolicy.nextSplitToggleState`.
    static func nextToggleState(
        oneHandedMode: OneHandedMode,
        isEnabled: Bool,
    ) -> (oneHandedMode: OneHandedMode, isEnabled: Bool) {
        if oneHandedMode == .off, isEnabled {
            return (.off, false)
        }
        return (.off, true)
    }
}
