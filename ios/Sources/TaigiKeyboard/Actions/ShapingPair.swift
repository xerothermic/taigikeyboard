// Ergonomic layouts (iOS only, not for upstream): the two keys that shape the keyboard when they are
// held together. Pure value logic.

import KeyboardKit

/// The keys in D's and J's places, whatever they type. Held together and still they shape the keyboard
/// (`ErgonomicShapeTrigger`), and then neither may have typed. `HeldKeys` has the first one typed as soon as the
/// second one goes down; its text waits here until the two have shown which of both they are.
struct ShapingPair: Equatable {
    /// Fewer than two where holding them shapes nothing.
    var keys: Set<KeyboardAction> = []
    /// The first one, as long as its text waits.
    private(set) var postponedKey: KeyboardAction?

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
}
