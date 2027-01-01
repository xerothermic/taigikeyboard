// English mode, pure: which words the strip offers for the one being typed, and what its cells stand for.

import Foundation
import KeyboardKit

/// The strip for an English word, in the order of its cells.
///
/// With a word that Space would write in place of the typed letters it reads as on the system keyboard:
/// the letters as typed in quotes, that word highlighted, and the next best one. Otherwise Space leaves the
/// letters, no cell is highlighted, and the strip has the words they may be or become.
enum EnglishStrip {
    /// `AutocompleteSuggestion.additionalInfo` key: what the cell stands for, where it is more than a word
    /// to pick.
    static let roleInfoKey = "englishRole"

    enum Role: String {
        /// The letters as they were typed, in quotes: a tap keeps them.
        case typed
        /// The keyboard's choice, highlighted: what Space writes in place of the letters, or the word the
        /// last swipe wrote.
        case chosen
        /// The letters that the keyboard has just written a word in place of, in quotes: a tap brings them
        /// back.
        case replaced
    }

    struct Cell: Equatable {
        let text: String
        let role: Role?
    }

    static let cellCount = 3

    /// A word less likely than this is no help, whatever room there is.
    private static let leastProbability = 0.005

    /// The cells for the letters `typed`, of which the engine makes `readings`; `pending` is what Space
    /// writes in their place.
    static func cells(
        for typed: String,
        pending: String?,
        readings: [RustEngineBridge.TouchReading],
    ) -> [Cell] {
        var shown = [Cell(text: typed, role: .typed)]
        if let pending {
            shown.append(Cell(text: pending, role: .chosen))
        }
        for reading in readings where reading.probability >= leastProbability {
            let word = EnglishWordEdit.matchingCase(reading.word, typed: typed)
            if !shown.contains(where: { $0.text == word }) {
                shown.append(Cell(text: word, role: nil))
            }
        }
        return Array(shown.dropFirst(pending == nil ? 1 : 0).prefix(cellCount))
    }

    /// What the cell of `suggestion` stands for; nil for a word to pick.
    static func role(of suggestion: AutocompleteSuggestion) -> Role? {
        suggestion.additionalInfo[roleInfoKey].flatMap(Role.init)
    }
}
