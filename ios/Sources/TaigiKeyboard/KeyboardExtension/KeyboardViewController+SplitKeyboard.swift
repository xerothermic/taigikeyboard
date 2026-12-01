// Split keyboard on a wide screen: reads what the extension can observe about its size, and
// re-renders the keys when the split decision flips (fold / unfold, rotation, a settings change).
//
// Whether to split never depends on a fold API: Automatic uses sizes only
// (`SplitKeyboardTrigger`), Always uses nothing. Where iOS 27.1 reports the fold as a reserved
// region, `activeFoldSpan()` uses it only to widen the gap over the fold.

import KeyboardKit
import UIKit

private let splitLogger = DebugLogger(category: "KeyboardViewController+SplitKeyboard")

extension KeyboardViewController {
    /// What `SplitKeyboardTrigger` decides from. Before the first layout the view has no width
    /// yet; a keyboard spans its screen, so the screen width stands in until it does.
    var splitKeyboardMetrics: SplitKeyboardTrigger.Metrics {
        let screenSize = UIScreen.main.bounds.size
        let viewWidth = view.bounds.width
        return SplitKeyboardTrigger.Metrics(
            keyboardWidth: viewWidth > 0 ? viewWidth : screenSize.width,
            screenSize: screenSize,
            isPhone: UIDevice.current.userInterfaceIdiom == .phone,
        )
    }

    /// The gap of the split keyboard now, or nil when the rows stay whole. Read live: the setting
    /// is in the App Group, the size changes with the fold.
    var currentSplitGapFraction: CGFloat? {
        let metrics = splitKeyboardMetrics
        guard keyboardSettings.splitKeyboardMode.isSplit(for: metrics) else { return nil }
        return SplitKeyboardLayout.gapFraction(foldSpan: activeFoldSpan(), keyboardWidth: metrics.keyboardWidth)
    }

    /// Re-renders the keys when the split decision or its gap changed since the last call. Same
    /// path as a custom-layout switch (`KeyboardContext.notifyDisplayChange()`): the layout is
    /// rebuilt in place, so the keyboard stays up and the composing text and candidates are kept.
    /// Called on every size or size-class change and on a settings sync; a no-op when nothing changed.
    func refreshSplitKeyboardIfNeeded() {
        guard !isCleanedUp else { return }
        let gapFraction = currentSplitGapFraction
        guard lastSplitGapFraction != gapFraction else { return }
        splitLogger.debug("[SPLIT] gap \(lastSplitGapFraction.map { "\($0)" } ?? "none") -> \(gapFraction.map { "\($0)" } ?? "none") width=\(view.bounds.width)")
        lastSplitGapFraction = gapFraction
        state.keyboardContext.notifyDisplayChange()
    }

    /// Size classes change with the window's shape (compact on a foldable's outer screen, regular
    /// width on the inner one). The width check in `viewDidLayoutSubviews` already covers that;
    /// this catches a trait change that arrives without a new layout pass.
    /// API: `UITraitChangeObservable.registerForTraitChanges(_:handler:)`, iOS 17.
    func observeSizeClassChangesForSplitKeyboard() {
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
            (controller: KeyboardViewController, _: UITraitCollection) in
            controller.refreshSplitKeyboardIfNeeded()
        }
    }

    /// Where the fold crosses the keyboard, left to right in the keyboard view's points (margins
    /// included), when the system reports one; nil otherwise.
    ///
    /// The only fold API this file touches. UIKit (iOS 27.1+) reports the fold of iPhone Duo as an
    /// active `.division` reserved region, only while the device is partly open, with no hinge
    /// angle or posture. Its docs (`UIView.reservedRegions(kind:options:)`, `UIView.ReservedRegion`)
    /// neither allow nor forbid it in app extensions, so this is UNVERIFIED inside a keyboard
    /// extension: it may always return nil there, which leaves the default gap. Only a region taller
    /// than wide counts — a fold across the keyboard (device turned so the hinge is level) has
    /// nothing for a left/right gap to cover.
    func activeFoldSpan() -> ClosedRange<CGFloat>? {
        guard #available(iOS 27.1, *) else { return nil }
        let fold = view.reservedRegions(kind: .division)
            .map(\.frame)
            .filter { $0.height > $0.width && $0.maxX > 0 && $0.minX < view.bounds.width }
            .max { $0.width < $1.width }
        return fold.map { $0.minX ... $0.maxX }
    }
}
