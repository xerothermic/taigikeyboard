// ActionHandler extension: D and J held together shape the keyboard instead of typing (ergonomic
// layouts, iOS only, not for upstream).

import Foundation
import KeyboardKit

extension ActionHandler {
    /// The keys of the pair that are down and not typed, oldest first. The first one is postponed for the second one,
    /// or waits like it: a finger that rested for long is not typed for another (`HeldKeys.silenceLimit`).
    private var untypedPairKeys: [KeyboardAction] {
        [shapingPair.postponedKey].compactMap(\.self) + heldKeys.waitingKeys.filter(shapingPair.keys.contains)
    }

    /// D and J are both down and neither is typed, nor picks from its callout.
    var isShapingPairHeld: Bool {
        let keys = untypedPairKeys
        return keys.count == 2 && Set(keys) == shapingPair.keys && !isCalloutOpen
    }

    /// The two fingers on D and J have hold of the keyboard from now on: their keys type nothing before they let go of
    /// it (`endShaping`), and no callout opens.
    func beginShaping() {
        shapingPair.takeHold(with: untypedPairKeys, at: uptime())
        shapingPair.keys.forEach { heldKeys.settle($0) }
        closeCallouts()
    }

    /// The fingers let go of the keyboard. `hasShaped`: they had moved its keys, or the system took them away.
    func endShaping(hasShaped: Bool) {
        shapingPair.letGo(havingShaped: hasShaped, at: uptime()).forEach { performRelease(of: $0) }
    }

    /// A finger went down on `key`. True if it does nothing until it lifts: two others have moved the keys, and it sees
    /// them where they are not (`ErgonomicShapeHold`). If these two have moved none, they let go of the keyboard, and all
    /// three type. KeyboardKit may report the key before the trigger hears of the finger.
    func swallowsPressWhileShaping(of key: KeyboardAction) -> Bool {
        guard shapingPair.isHeld else { return false }
        guard shapingPair.hasShaped else {
            endShaping(hasShaped: false)
            return false
        }
        _ = heldKeys.press(key, isText: true, hasTwin: true, on: keyPage, at: uptime())
        heldKeys.settle(key)
        return true
    }

    /// The first key of the pair is a letter like any other after all: its text goes in ahead of what comes next.
    func typePostponedKey() {
        guard let key = shapingPair.takePostponedKey() else { return }
        performRelease(of: key)
    }
}
