// English mode, pure: how likely a typed word is a slip of a spelling guess, and what the strip shows.

import Foundation

/// Ranks `UITextChecker`'s spelling guesses by how the typed word would come out of them on a
/// QWERTY keyboard, and lays out the English strip.
///
/// `UITextChecker` knows the dictionary but not the keyboard: its guesses come in its own order,
/// with a neighbouring-key slip (`thr` for `the`) and a swapped pair (`teh`) weighed like any
/// other edit. The cost here is an edit distance (optimal string alignment) whose steps are
/// cheaper when a finger explains them.
enum EnglishTypoModel {
    /// A correction this cheap is one slip of a finger: shown ahead of completions.
    static let confidentCost = 0.5

    // MARK: - Strip

    /// The words the strip shows for `typed`, best first, at most `limit`.
    ///
    /// - `expansion`: the text replacement or contact spelling of `typed` itself.
    /// - `names`: user-lexicon entries `typed` begins.
    /// - `completions`: dictionary words `typed` begins.
    /// - `guesses`: spelling guesses, empty when `typed` is spelled right or not to be corrected.
    ///
    /// A word still being typed is mostly an unfinished word, so completions lead and only a
    /// one-slip correction goes ahead of them; a guess that merely continues the word is a
    /// completion, not a correction. Once whitespace follows the word (`isWordFinished`) only
    /// corrections are left to offer. Corrections and completions take the typed word's case;
    /// the user's own entries are written as stored.
    static func suggestions(
        typed: String,
        isWordFinished: Bool,
        expansion: String?,
        names: [String],
        completions: [String],
        guesses: [String],
        limit: Int = 3,
    ) -> [String] {
        let typedKey = typed.lowercased()
        let ranked = rank(guesses, typed: typed)
        var corrections = ranked.filter { !$0.word.lowercased().hasPrefix(typedKey) }
        if typed == "i" {
            corrections.insert((word: "I", cost: 0), at: 0)
        }
        let cased: (String) -> String = { EnglishWordEdit.matchingCase($0, typed: typed) }

        var words: [String] = []
        if let expansion {
            words.append(expansion)
        }
        if isWordFinished {
            words += corrections.map { cased($0.word) }
        } else {
            words += corrections.filter { $0.cost <= confidentCost }.prefix(1).map { cased($0.word) }
            words += names
            words += completions.map(cased)
            // What is left when few words continue the typed one: every guess, likeliest first.
            words += ranked.map { cased($0.word) }
        }

        var seen: Set<String> = [typed]
        return Array(words.filter { seen.insert($0).inserted }.prefix(limit))
    }

    /// Whether a spelling correction may be offered for `word`: two letters or more, plain
    /// ASCII letters and apostrophes, and all lowercase, Capitalised or ALL CAPS. A word with a
    /// digit, a hyphen, a diacritic (romanized Taigi) or inner capitals (`iPhone`, `camelCase`)
    /// is the user's own spelling.
    static func isCorrectable(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        guard letters.count >= 2,
              word.allSatisfy({ ($0.isASCII && $0.isLetter) || isApostrophe($0) })
        else {
            return false
        }
        return letters.dropFirst().allSatisfy(\.isLowercase) || letters.allSatisfy(\.isUppercase)
    }

    // MARK: - Auto-correction

    /// How much cheaper than the next guess a guess must be to be applied on its own account.
    static let clearLead = 0.25

    /// The word Space writes in place of `typed`, or nil to leave it as typed. Only an obvious
    /// slip is corrected: the cheapest guess is one finger slip away (`confidentCost`), and it
    /// is either clearly ahead of the next guess (`clearLead`) or the checker's own first
    /// choice. A guess that only continues the typed word is never applied unasked. `guesses`
    /// is empty for a word spelled right or not to be corrected (`isCorrectable`).
    static func autocorrection(typed: String, guesses: [String]) -> String? {
        if typed == "i" {
            return "I"
        }
        let typedKey = typed.lowercased()
        let ranked = rank(guesses, typed: typed).filter { !$0.word.lowercased().hasPrefix(typedKey) }
        guard let best = ranked.first, best.cost <= confidentCost else { return nil }
        let isAlone = ranked.dropFirst().first.map { $0.cost >= best.cost + clearLead } ?? true
        guard isAlone || best.word == guesses.first else { return nil }
        let corrected = EnglishWordEdit.matchingCase(best.word, typed: typed)
        return corrected == typed ? nil : corrected
    }

    // MARK: - Ranking

    /// `guesses` ordered by `cost`, cheapest first; equal costs keep the checker's order.
    static func rank(_ guesses: [String], typed: String) -> [(word: String, cost: Double)] {
        guesses.enumerated()
            .map { (offset: $0.offset, word: $0.element, cost: cost(typed: typed, candidate: $0.element)) }
            .sorted { ($0.cost, $0.offset) < ($1.cost, $1.offset) }
            .map { (word: $0.word, cost: $0.cost) }
    }

    /// What it costs to read `typed` as a slip of `candidate`; 0 when they differ in case only.
    ///
    /// | step | cost |
    /// |---|---|
    /// | a neighbouring key hit instead (`thr` → `the`) | 0.5 |
    /// | two letters swapped (`teh` → `the`) | 0.5 |
    /// | a letter typed twice (`thhe` → `the`) | 0.5 |
    /// | one of a double letter missing (`hapy` → `happy`) | 0.5 |
    /// | a missing apostrophe (`dont` → `don't`) | 0.1 |
    /// | a missing space (`alot` → `a lot`) | 0.6 |
    /// | any other letter wrong, extra or missing | 1 |
    static func cost(typed: String, candidate: String) -> Double {
        let from = Array(typed.lowercased())
        let to = Array(candidate.lowercased())
        guard !from.isEmpty else { return to.indices.reduce(0) { $0 + missingCost(to, at: $1) } }
        guard !to.isEmpty else { return Double(from.count) }

        var table = [[Double]](
            repeating: [Double](repeating: 0, count: to.count + 1),
            count: from.count + 1,
        )
        for row in 1 ... from.count {
            table[row][0] = table[row - 1][0] + extraCost(from, at: row - 1)
        }
        for column in 1 ... to.count {
            table[0][column] = table[0][column - 1] + missingCost(to, at: column - 1)
        }
        for row in 1 ... from.count {
            for column in 1 ... to.count {
                var best = min(
                    table[row - 1][column] + extraCost(from, at: row - 1),
                    table[row][column - 1] + missingCost(to, at: column - 1),
                    table[row - 1][column - 1] + substitutionCost(from[row - 1], to[column - 1]),
                )
                if row > 1, column > 1,
                   from[row - 1] == to[column - 2],
                   from[row - 2] == to[column - 1],
                   from[row - 1] != from[row - 2]
                {
                    best = min(best, table[row - 2][column - 2] + 0.5)
                }
                table[row][column] = best
            }
        }
        return table[from.count][to.count]
    }

    /// Whether two letter keys touch on the QWERTY layout, side by side or diagonally.
    static func areNeighbouringKeys(_ first: Character, _ second: Character) -> Bool {
        guard let one = keyPositions[first], let other = keyPositions[second] else { return false }
        let across = abs(one.column - other.column)
        switch abs(one.row - other.row) {
        case 0: return across == 1
        case 1: return across <= 1
        default: return false
        }
    }

    // MARK: - Private

    /// Key centres in key widths: each row is centred under the ten-key top row.
    private static let keyPositions: [Character: (row: Int, column: Double)] = {
        let rows: [(keys: String, inset: Double)] = [("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
        var positions: [Character: (row: Int, column: Double)] = [:]
        for (row, line) in rows.enumerated() {
            for (index, key) in line.keys.enumerated() {
                positions[key] = (row: row, column: Double(index) + line.inset)
            }
        }
        return positions
    }()

    private static func isApostrophe(_ character: Character) -> Bool {
        character == "'" || character == "\u{2019}"
    }

    private static func substitutionCost(_ typed: Character, _ wanted: Character) -> Double {
        if typed == wanted || (isApostrophe(typed) && isApostrophe(wanted)) {
            return 0
        }
        return areNeighbouringKeys(typed, wanted) ? 0.5 : 1
    }

    /// The typed word has a character the candidate lacks.
    private static func extraCost(_ typed: [Character], at index: Int) -> Double {
        let isRepeat = (index > 0 && typed[index - 1] == typed[index])
            || (index + 1 < typed.count && typed[index + 1] == typed[index])
        return isRepeat ? 0.5 : 1
    }

    /// The typed word lacks a character of the candidate.
    private static func missingCost(_ wanted: [Character], at index: Int) -> Double {
        let character = wanted[index]
        if isApostrophe(character) {
            return 0.1
        }
        if character == " " {
            return 0.6
        }
        let isDouble = (index > 0 && wanted[index - 1] == character)
            || (index + 1 < wanted.count && wanted[index + 1] == character)
        return isDouble ? 0.5 : 1
    }
}
