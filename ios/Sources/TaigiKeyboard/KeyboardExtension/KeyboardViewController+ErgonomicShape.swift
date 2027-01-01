// Ergonomic layouts (iOS only, not for upstream): reads from the settings and the size of the keyboard how the keys
// stand, and has the two fingers watched that shape them (`ErgonomicShapeTrigger`).

import KeyboardKit
import UIKit

extension KeyboardViewController {
    /// How the settings have the keys on a keyboard of this size; nil: in the straight rows of the normal keyboard.
    /// Read live, like the split (`resolveSplitKeyboardState()`), which an ergonomic shape takes the place of.
    func resolveErgonomicForm() -> ErgonomicForm? {
        let metrics = splitKeyboardMetrics
        return ErgonomicLayout.shape(
            for: keyboardSettings.ergonomicLayoutMode,
            keyboardWidth: metrics.keyboardWidth,
            screenSize: metrics.screenSize,
        ).map { shape in
            ErgonomicForm.at(
                shape,
                side: keyboardSettings.oneHandedMode == .left ? .left : .right,
                curvature: SharedSettings.shared.ergonomicSmileCurvature,
            )
        }
    }

    /// Tells the action handler about the keys of `layout`: which two shape the keyboard, and whether some are there
    /// twice.
    func noteErgonomicKeys(of layout: KeyboardLayout, in form: ErgonomicForm?) {
        let isWholeKeyboard = lastSplitKeyboardState.geometry == nil && keyboardSettings.oneHandedMode == .off
        let canTakeShape = state.keyboardContext.keyboardType == .alphabetic && (form != nil || isWholeKeyboard)
        actionHandler?.shapingPair.keys = canTakeShape ? ErgonomicPage(layout.itemRows).shapingKeys : []
        actionHandler?.hasTwinKeys = form?.shape == .fanSplit
    }

    /// The callout's tap on a shape.
    func selectErgonomicShape(_ choice: ErgonomicShapeChoice) {
        endSplitKeyboard()
        SharedSettings.shared.selectErgonomicShape(choice)
        state.keyboardContext.notifyDisplayChange()
    }

    /// Called on every settings sync (`syncSettings()`); nothing once the watcher is there.
    func refreshErgonomicShapeTriggerIfNeeded() {
        guard !isCleanedUp, ergonomicShapeTrigger == nil else { return }
        let session = ergonomicShapeSession
        let trigger = ErgonomicShapeTrigger(dependencies: ErgonomicShapeTrigger.Dependencies(
            isPairHeld: { [weak self] in
                session.canTakeHold && self?.actionHandler?.isShapingPairHeld == true
            },
            source: { session.source },
            begin: { [weak self] in
                self?.actionHandler?.beginShaping()
                self?.keyTouches?.forgetTouch()
            },
            follow: { session.follow($0) },
            tick: { [weak self] in
                guard let handler = self?.actionHandler, handler.feedbackContext.settings.isHapticFeedbackEnabled
                else { return }
                handler.triggerHapticFeedback(.selectionChanged)
            },
            end: { [weak self] outcome in self?.letGoOfKeys(keeping: outcome) },
        ))
        trigger.install(in: view)
        ergonomicShapeTrigger = trigger
    }

    /// Removes the watcher. Safe from `deinit`: it never touches `view`.
    func tearDownErgonomicShapeTrigger() {
        ergonomicShapeTrigger?.uninstall()
        ergonomicShapeTrigger = nil
    }

    /// The two fingers let go of the keys; `outcome` is what they had them in, nil when the system took them away.
    private func letGoOfKeys(keeping outcome: ErgonomicShapeGesture.Outcome?) {
        if let outcome {
            if outcome.choice == .normal {
                endSplitKeyboard()
            }
            SharedSettings.shared.keepErgonomicShape(outcome, insteadOf: resolveErgonomicForm()?.shape)
        }
        // The keys go where they belong now, before the settings are back with the view.
        ergonomicShapeSession.letGo(settlingIn: resolveErgonomicForm() ?? .straight)
        refreshSplitKeyboardIfNeeded()
    }
}
