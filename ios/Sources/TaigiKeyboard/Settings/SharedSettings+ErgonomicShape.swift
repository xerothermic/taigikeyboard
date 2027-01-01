// Ergonomic layouts (iOS only, not for upstream): a shape as the settings keep it, its mode and, for the
// arc, its hand, which is the one-handed side.

import CoreGraphics

/// Both write only what changes: every App Group write also fires `didChangeNotification` → `syncSettings()`.
extension SharedSettings {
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
