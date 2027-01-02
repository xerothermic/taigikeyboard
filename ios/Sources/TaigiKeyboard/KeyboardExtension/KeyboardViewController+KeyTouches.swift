// Touches on the letter keys: starts and stops the watcher with what needs it, swipe typing
// (experimental) and the words read by where the fingers came down, in English and, where the user
// wants it, in Taigi, and has the engine load what they are read with. Where nothing needs it, this
// recogniser is not installed and no word data is loaded.

import KeyboardKit
import SwiftUI
import UIKit

extension KeyboardViewController {
    /// Follows the settings, the input mode and the dictionary switches: called on every settings
    /// sync (`syncSettings()`), next to nothing when none of them changed.
    func refreshKeyTouchesIfNeeded() {
        guard !isCleanedUp else { return }
        let isSwipeTypingEnabled = keyboardSettings.isSwipeTypingEnabled
        let isNeeded = KeyTouchSurface.isNeeded(
            inputMode: keyboardSettings.inputMode,
            isSwipeTypingEnabled: isSwipeTypingEnabled,
            isEnglishInTaigiEnabled: keyboardSettings.isEnglishInTaigiEnabled,
            isTaigiAutocorrectEnabled: keyboardSettings.isTaigiAutocorrectEnabled,
        )
        guard isNeeded else {
            tearDownKeyTouches()
            return
        }
        TouchReadingData.load(
            for: SharedSettings.shared.current,
            readsSwipes: isSwipeTypingEnabled,
            whenReady: { [weak self] in
                guard let self, keyboardSettings.inputMode == .english || actionHandler?.composingManager.isComposing == true
                else { return }
                // The strip of a word that was there before its language was.
                performAutocomplete()
            },
        )
        guard keyTouches == nil else { return }
        let controller = KeyTouchController(
            surface: keyTouchSurface,
            dependencies: KeyTouchController.Dependencies(
                isSwipeAllowed: { [weak self] in self?.isSwipeAllowedNow ?? false },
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
        keyTouches = controller
    }

    /// Removes the touch watcher and the trail. Safe from `deinit`: it never touches `view`.
    func tearDownKeyTouches() {
        keyTouches?.uninstall()
        keyTouches = nil
    }

    /// Swipes write Latin letters: a Tâi-lô / Pe̍h-ōe-jī / English letter page. Panels are the
    /// keyboard view's to report (`KeyTouchSurface.isPanelOpen`).
    private var isSwipeAllowedNow: Bool {
        keyboardSettings.isSwipeTypingEnabled && SwipeTypingKeys.isAllowed(
            inputMode: keyboardSettings.inputMode,
            isAlphabeticPage: state.keyboardContext.keyboardType == .alphabetic,
            isPanelOpen: keyTouchSurface.isPanelOpen,
        )
    }

    /// The theme's key-text colour (adaptive label colour when the theme sets none), as on the keys.
    private var swipeTrailColor: UIColor {
        keyboardSettings.snapshot(for: state.keyboardContext.colorScheme)
            .colorSettings.keyTextColor
            .map { UIColor($0.color) } ?? .label
    }
}
