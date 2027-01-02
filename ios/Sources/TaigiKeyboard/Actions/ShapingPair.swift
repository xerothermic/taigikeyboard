// Ergonomic layouts (iOS only, not for upstream): the two keys that shape the keyboard when they are
// held together. Pure value logic.

import Foundation
import KeyboardKit

/// The keys in D's and J's places, whatever they type. Held together and still they shape the keyboard
/// (`ErgonomicShapeTrigger`), and then neither may have typed. `HeldKeys` has the first one typed as soon as the
/// second one goes down; its text waits here until the two have shown which of both they are.
struct ShapingPair: Equatable {
    private struct Hold: Equatable {
        /// What the two fingers went down on, oldest first.
        let keys: [KeyboardAction]
        let startTime: TimeInterval
        var hasShaped = false
    }

    /// Two fingers that only type slowly have one of them lifted this soon after they took hold of the keyboard, in
    /// seconds: nobody answers the name that shows then any faster.
    static let slowTypingLimit: TimeInterval = 0.25

    /// Fewer than two where holding them shapes nothing.
    var keys: Set<KeyboardAction> = []
    /// The first one, as long as its text waits.
    private(set) var postponedKey: KeyboardAction?
    /// Nil unless two fingers shape the keyboard.
    private var hold: Hold?

    /// Whether two fingers shape the keyboard.
    var isHeld: Bool {
        hold != nil
    }

    /// Whether they have moved its keys, so that nobody sees these where they are touched.
    var hasShaped: Bool {
        hold?.hasShaped == true
    }

    /// The second key of the pair went down as `pressed`, and `overtaken` are the keys typed for it. Whether
    /// that text has to wait.
    mutating func postpones(_ overtaken: [KeyboardAction], for pressed: KeyboardAction) -> Bool {
        guard keys.count == 2, overtaken.count == 1, Set(overtaken + [pressed]) == keys else { return false }
        postponedKey = overtaken[0]
        return true
    }

    /// The key whose text waited, which no longer does.
    mutating func takePostponedKey() -> KeyboardAction? {
        defer { postponedKey = nil }
        return postponedKey
    }

    /// The fingers on `keys`, oldest first, shape the keyboard from now on.
    mutating func takeHold(with keys: [KeyboardAction], at time: TimeInterval) {
        postponedKey = nil
        hold = Hold(keys: keys, startTime: time)
    }

    /// The fingers that shape the keyboard have moved its keys.
    mutating func shape() {
        hold?.hasShaped = true
    }

    /// The fingers let go of the keyboard. Returns the keys that are typed after all, oldest first: those of fingers
    /// that were quick and have shaped nothing.
    mutating func letGo(havingShaped hasShaped: Bool, at time: TimeInterval) -> [KeyboardAction] {
        defer { hold = nil }
        guard let hold, !hasShaped, time - hold.startTime <= Self.slowTypingLimit else { return [] }
        return hold.keys
    }
}
