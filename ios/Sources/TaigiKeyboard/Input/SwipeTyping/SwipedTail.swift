// Swipe typing, Taigi: a swiped word at the end of a composition, what else its swipe may mean, and the
// space that keeps it apart. Pure value logic — Foundation only.

import Foundation

/// The pending text of a composition (`ComposingManager.rawInput`) as a swipe left it, the swiped word at
/// its end.
///
/// A swiped word is a word of its own (`docs/architecture/behavioral-invariants.md` §67). The keyboard puts
/// a space in front of it, and one in front of the next letter, and a Backspace that takes such a letter
/// takes its space too. Nobody types one: the Space key ends the composition or picks a candidate.
struct SwipedTail: Equatable {
    /// The pending text, the swiped word at its end.
    let rawInput: String
    /// The same text with that word read otherwise, likeliest first. The engine lists their words along with
    /// those of `rawInput` (§68).
    let otherRawInputs: [String]
    /// All the swipe may mean, as `RustEngineBridge.readSwipe` had it, by which the engine lists the English
    /// words among them (English Words in Taigi).
    let readings: [RustEngineBridge.TouchReading]

    init(rawInput: String, otherRawInputs: [String], readings: [RustEngineBridge.TouchReading] = []) {
        self.rawInput = rawInput
        self.otherRawInputs = otherRawInputs
        self.readings = readings
    }

    /// `textBefore` with the likeliest of `readings` behind it, all that a swipe may mean; nil where it means nothing.
    init?(_ readings: [RustEngineBridge.TouchReading], behind textBefore: String) {
        guard let best = readings.first else { return nil }
        self.init(
            rawInput: textBefore + best.word,
            otherRawInputs: readings.dropFirst().filter { !$0.isEnglish }.map { textBefore + $0.word },
            readings: readings,
        )
    }

    /// What keeps a word apart from the pending text `rawInput` in front of it: a space, or nothing at the
    /// start and behind a hyphen, by which the user joins the two.
    static func separator(behind rawInput: String) -> String {
        guard let last = rawInput.last, last != "-", last != " " else { return "" }
        return " "
    }

    /// The tail once `key` is typed right behind the word, if that belongs to the word, whichever was meant:
    /// a tone digit, or the nasal mark (`ⁿ`, or the `nn` key). Nil for a letter: it begins the next word.
    func adding(_ key: String) -> SwipedTail? {
        let isTone = key.allSatisfy { ("0" ... "9").contains($0) }
        guard isTone || ["\u{207F}", "\u{1D3A}", "nn"].contains(key.lowercased()) else { return nil }
        return SwipedTail(rawInput: rawInput + key, otherRawInputs: otherRawInputs.map { $0 + key })
    }

    /// The tail once a pick has taken `front`, the text it begins with, out of it. Readings that begin
    /// otherwise are gone. Nil when nothing of the tail is left.
    func removing(front: String) -> SwipedTail? {
        guard rawInput != front, rawInput.hasPrefix(front) else { return nil }
        return SwipedTail(
            rawInput: String(rawInput.dropFirst(front.count)),
            otherRawInputs: otherRawInputs.filter { $0.hasPrefix(front) }.map { String($0.dropFirst(front.count)) },
            readings: readings,
        )
    }
}
