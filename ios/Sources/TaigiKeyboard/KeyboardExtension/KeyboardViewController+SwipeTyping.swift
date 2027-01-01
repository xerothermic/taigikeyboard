// Swipe typing (experimental): starts and stops the touch watcher with the
// Swipe Typing setting, and has the engine load what swipes are read with. With the setting off
// nothing is installed or loaded — no recogniser, no trail view, no key-frame measuring, no word
// data — so the keyboard is exactly what it was.

import KeyboardKit
import SwiftUI
import UIKit

extension KeyboardViewController {
    /// Follows the setting, the input mode and the dictionary switches: called on every settings
    /// sync (`syncSettings()`), next to nothing when none of them changed.
    func refreshSwipeTypingIfNeeded() {
        guard !isCleanedUp else { return }
        let isEnabled = keyboardSettings.isSwipeTypingEnabled
        if isEnabled {
            SwipeReadingData.load(for: SharedSettings.shared.current)
        }
        if isEnabled, swipeTyping == nil {
            let controller = SwipeTypingController(
                surface: swipeTypingSurface,
                dependencies: SwipeTypingController.Dependencies(
                    isAllowed: { [weak self] in self?.isSwipeTypingAllowedNow ?? false },
                    // `secondaryActions` is public to read and filled while KeyboardKit's long-press
                    // callout is up (KeyboardKit 11.3.2, `KeyboardCalloutContext`).
                    isCalloutOpen: { [weak self] in
                        self?.state.calloutContext.secondaryActions.isEmpty == false
                    },
                    actionHandler: { [weak self] in self?.actionHandler },
                    trailColor: { [weak self] in self?.swipeTrailColor ?? .label },
                ),
            )
            controller.install(in: view)
            swipeTyping = controller
        } else if !isEnabled, swipeTyping != nil {
            tearDownSwipeTyping()
        }
    }

    /// Removes the touch watcher and the trail. Safe from `deinit`: it never touches `view`.
    func tearDownSwipeTyping() {
        swipeTyping?.uninstall()
        swipeTyping = nil
    }

    /// Swipes write Latin letters: a Tâi-lô / Pe̍h-ōe-jī / English letter page. Panels are the
    /// keyboard view's to report (`SwipeTypingSurface.isPanelOpen`).
    private var isSwipeTypingAllowedNow: Bool {
        SwipeTypingKeys.isAllowed(
            inputMode: keyboardSettings.inputMode,
            isAlphabeticPage: state.keyboardContext.keyboardType == .alphabetic,
            isPanelOpen: swipeTypingSurface.isPanelOpen,
        )
    }

    /// The theme's key-text colour (adaptive label colour when the theme sets none), as on the keys.
    private var swipeTrailColor: UIColor {
        keyboardSettings.snapshot(for: state.keyboardContext.colorScheme)
            .colorSettings.keyTextColor
            .map { UIColor($0.color) } ?? .label
    }
}
