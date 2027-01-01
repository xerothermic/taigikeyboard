// ActionHandler extension: D and J held together shape the keyboard instead of typing (ergonomic
// layouts, iOS only, not for upstream).

import Foundation
import KeyboardKit

extension ActionHandler {
    /// D and J are both down and neither is typed.
    var isShapingPairHeld: Bool {
        shapingPair.postponedKey != nil && shapingPair.keys.contains(where: heldKeys.isWaiting)
    }

    /// The two fingers on D and J shape the keyboard from now on: their keys type nothing, and no callout stays open.
    func beginShaping() {
        _ = shapingPair.takePostponedKey()
        shapingPair.keys.forEach { heldKeys.settle($0) }
        closeCallouts()
    }

    /// The first key of the pair is a letter like any other after all: its text goes in ahead of what comes next.
    func typePostponedKey() {
        guard let key = shapingPair.takePostponedKey() else { return }
        performRelease(of: key)
    }
}
