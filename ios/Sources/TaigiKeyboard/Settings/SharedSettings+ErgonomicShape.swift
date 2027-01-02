// Ergonomic layouts (iOS only, not for upstream): a shape as the settings keep it, its mode and, for the
// arc, its hand, which is the one-handed side.

import CoreGraphics

/// All write only what changes: every App Group write also fires `didChangeNotification` → `syncSettings()`.
extension SharedSettings {
    /// The shape by the name that it is picked by.
    var ergonomicShapeChoice: ErgonomicShapeChoice {
        ErgonomicShapeChoice.current(mode: ergonomicLayoutMode, oneHandedMode: oneHandedMode)
    }

    /// The Split Keyboard switch of the keyboard's own settings. The keys cannot be split and bent: on, it ends a shape,
    /// as a shape picked on the keyboard ends a split (`KeyboardViewController.selectErgonomicShape(_:)`).
    func selectSplitKeyboard(_ isOn: Bool) {
        guard isSplitKeyboardEnabled != isOn else { return }
        if isOn, ergonomicLayoutMode != .off {
            selectErgonomicShape(.normal)
        }
        isSplitKeyboardEnabled = isOn
    }

    /// `choice` was picked by name.
    func selectErgonomicShape(_ choice: ErgonomicShapeChoice) {
        if oneHandedMode != choice.side {
            oneHandedMode = choice.side
        }
        if ergonomicLayoutMode != choice.mode {
            ergonomicLayoutMode = choice.mode
        }
    }

    /// Two fingers let go of the keys, which had `shape` before they took hold of them (nil: the normal
    /// keyboard). Where that is the shape they still have, Auto stays Auto, and so does the hand of its arc.
    func keepErgonomicShape(_ outcome: ErgonomicShapeGesture.Outcome, insteadOf shape: ErgonomicLayout.Shape?) {
        if let curvature = outcome.curvature, ergonomicSmileCurvature != curvature {
            ergonomicSmileCurvature = curvature
        }
        let choice = outcome.choice
        if choice.shape != shape || choice.shape == .oneHandArc, oneHandedMode != choice.side {
            oneHandedMode = choice.side
        }
        if choice.shape != shape, ergonomicLayoutMode != choice.mode {
            ergonomicLayoutMode = choice.mode
        }
    }
}
