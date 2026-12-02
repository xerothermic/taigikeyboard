// Space-bar flick: starts and stops the touch watcher with its setting (on by default), and
// switches the input mode when a flick is made. With the setting off nothing is installed — no
// recogniser, no space-bar frame measuring.

import KeyboardKit
import UIKit

extension KeyboardViewController {
    /// Follows the setting: called on every settings sync (`syncSettings()`), a no-op when nothing changed.
    func refreshSpaceFlickIfNeeded() {
        guard !isCleanedUp else { return }
        let isEnabled = keyboardSettings.isSpaceFlickEnabled
        if isEnabled, spaceFlick == nil {
            let controller = SpaceFlickController(
                surface: swipeTypingSurface,
                dependencies: SpaceFlickController.Dependencies(
                    isAllowed: { [weak self] in self?.isSpaceFlickAllowedNow ?? false },
                    actionHandler: { [weak self] in self?.actionHandler },
                    onFlick: { [weak self] _ in self?.switchInputModeForSpaceFlick() },
                ),
            )
            controller.install(in: view)
            spaceFlick = controller
        } else if !isEnabled, spaceFlick != nil {
            tearDownSpaceFlick()
        }
    }

    /// Removes the touch watcher. Safe from `deinit`: it never touches `view`.
    func tearDownSpaceFlick() {
        spaceFlick?.uninstall()
        spaceFlick = nil
    }

    /// The emoji keyboard has no space bar (its frame may be a stale one from the page before);
    /// panels are the keyboard view's to report (`SwipeTypingSurface.isPanelOpen`).
    private var isSpaceFlickAllowedNow: Bool {
        guard let handler = actionHandler, state.keyboardContext.keyboardType != .emojis else { return false }
        return SpaceFlick.isAllowed(
            isPanelOpen: swipeTypingSurface.isPanelOpen,
            isComposing: handler.composingManager.isComposing,
        )
    }

    /// English ↔ the Taigi mode used last, through the same write as the toolbar's mode buttons:
    /// `syncSettings()` then swaps the autocomplete service and the keyboard view re-renders.
    private func switchInputModeForSpaceFlick() {
        // A long press that began in the meantime owns the touch: it moved the cursor.
        guard !isCleanedUp, !state.keyboardContext.isSpacebarDragGestureActive else { return }
        let target = SpaceFlick.toggledMode(
            from: keyboardSettings.inputMode,
            lastTaigi: keyboardSettings.lastTaigiInputMode,
        )
        // Before the write: the keyboard view reads it on the settings change the write posts.
        swipeTypingSurface.needsInputModeSync = true
        keyboardSettings.inputMode = target
    }
}
