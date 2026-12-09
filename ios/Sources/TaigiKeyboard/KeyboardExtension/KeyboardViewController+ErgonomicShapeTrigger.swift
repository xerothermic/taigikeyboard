// Ergonomic layout experiment (iOS only, not for upstream): installs the watcher for the F + H
// gesture on the normal keyboard (`ErgonomicShapeTrigger`). It only watches; the keyboard view
// says when a gesture may start (`ErgonomicShapeSession.isEligible`).

import UIKit

extension KeyboardViewController {
    /// Called on every settings sync (`syncSettings()`); a no-op once installed.
    func refreshErgonomicShapeTriggerIfNeeded() {
        guard !isCleanedUp, ergonomicShapeTrigger == nil else { return }
        let trigger = ErgonomicShapeTrigger(controller: self, session: ergonomicShapeSession)
        trigger.install(in: view)
        ergonomicShapeTrigger = trigger
    }

    /// Removes the watcher. Safe from `deinit`: it never touches `view`.
    func tearDownErgonomicShapeTrigger() {
        ergonomicShapeTrigger?.uninstall()
        ergonomicShapeTrigger = nil
    }
}
