// When the split keyboard turns on. Mirrors Android `SplitKeyboardPolicy.isSplitEligible` /
// `resolveSplitSpec`, minus the fold: iOS gives a keyboard extension no fold, hinge or posture
// state, so eligibility rests only on sizes the extension can observe. If Apple adds a fold API
// that extensions may read, it joins `isEligible(_:)` and nothing else changes.

import CoreGraphics

enum SplitKeyboardTrigger {
    /// What the keyboard extension can observe about where it is shown.
    struct Metrics: Equatable {
        /// Width of the keyboard's own view, in points.
        var keyboardWidth: CGFloat
        /// Size of the screen the keyboard is on, in points (orientation-dependent).
        var screenSize: CGSize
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

    /// Whether the window could split: a keyboard at least 600 pt wide on a screen whose smaller
    /// side is at least 600 pt. Android also accepts a smaller screen when a vertical fold is
    /// present; iOS cannot see one, so the screen-size test alone decides. No near-square check is
    /// needed for an unfolded foldable phone: its smaller side is well over 600 pt (an 8-inch
    /// inner screen is about 700 pt across), and a phone in landscape, wide enough to pass the
    /// width test, fails the smaller-side test. An iPad passes, like an Android tablet.
    static func isEligible(_ metrics: Metrics) -> Bool {
        let smallestSide = min(metrics.screenSize.width, metrics.screenSize.height)
        return metrics.keyboardWidth >= minimumKeyboardWidth && smallestSide >= minimumScreenSmallestSide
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
