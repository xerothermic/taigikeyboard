// Split keyboard on a wide screen: reads what the extension can observe about its size, and
// re-renders the keys when the split state changes (fold / unfold, rotation, a settings change,
// one-handed mode on or off).
//
// Whether to split never depends on a fold API (`SplitKeyboardTrigger`): iOS has none for
// keyboard extensions.

import KeyboardKit
import UIKit

private let splitLogger = DebugLogger(category: "KeyboardViewController+SplitKeyboard")

extension KeyboardViewController {
    /// What `SplitKeyboardTrigger` decides from: the keyboard view's own width, the screen its
    /// window is on and the device idiom. Before the view is in a window it has neither width nor
    /// screen; a keyboard spans its screen, so the main screen stands in until the first layout
    /// pass, which re-checks (`viewDidLayoutSubviews`).
    var splitKeyboardMetrics: SplitKeyboardTrigger.Metrics {
        let screenSize = (view.window?.screen ?? UIScreen.main).bounds.size
        let viewWidth = view.bounds.width
        return SplitKeyboardTrigger.Metrics(
            keyboardWidth: viewWidth > 0 ? viewWidth : screenSize.width,
            screenSize: screenSize,
            isPhone: UIDevice.current.userInterfaceIdiom == .phone,
        )
    }

    /// The split state now. Read live: the settings are in the App Group, the size changes with
    /// the fold.
    var currentSplitKeyboardState: SplitKeyboardTrigger.State {
        SplitKeyboardTrigger.resolve(
            metrics: splitKeyboardMetrics,
            isEnabled: keyboardSettings.isSplitKeyboardEnabled,
            oneHandedMode: keyboardSettings.oneHandedMode,
        )
    }

    /// Re-renders the keys when the split state changed since the layout was last built. Same
    /// path as a custom-layout switch (`KeyboardContext.notifyDisplayChange()`): the layout is
    /// rebuilt in place, so the keyboard stays up and the composing text and candidates are kept.
    /// Called on every layout pass (fold / unfold and rotation resize the view) and on a settings
    /// sync; a no-op when nothing changed.
    func refreshSplitKeyboardIfNeeded() {
        guard !isCleanedUp else { return }
        let split = currentSplitKeyboardState
        guard lastSplitKeyboardState != split else { return }
        splitLogger.debug("[SPLIT] eligible=\(split.isEligible) gap=\(split.geometry.map { "\($0.gapWidth)" } ?? "none") width=\(view.bounds.width)")
        lastSplitKeyboardState = split
        state.keyboardContext.notifyDisplayChange()
    }
}
