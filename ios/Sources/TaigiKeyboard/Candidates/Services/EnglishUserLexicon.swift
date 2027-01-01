// English mode, pure: the words the system lexicon says are the user's own (contacts, text replacements).

import Foundation

/// The user's own words as `UILexicon` hands them to a keyboard: the names of their contacts and the
/// Text Replacement shortcuts of Settings. The names are words like any other, and a shortcut gives way
/// to its replacement.
struct EnglishUserLexicon {
    /// One `UILexiconEntry`: what the user types and what the document should read.
    struct Entry: Equatable {
        let userInput: String
        let documentText: String
    }

    static let empty = EnglishUserLexicon(entries: [])

    /// The entries that read as they are typed, but for capitals and accents, in the system's order.
    let names: [String]
    /// What stands for a shortcut, by the shortcut in lower case.
    private let replacements: [String: String]
    /// How the words of all entries are written, by the word in lower case.
    private let spellings: [String: String]

    /// The first entry for an input wins, as the system lists it first.
    init(entries: [Entry]) {
        var names: [String] = []
        var replacements: [String: String] = [:]
        var spellings: [String: String] = [:]
        for entry in entries where !entry.userInput.isEmpty && !entry.documentText.isEmpty {
            if Self.isSame(entry.userInput, entry.documentText) {
                names.append(entry.documentText)
            } else if replacements[entry.userInput.lowercased()] == nil {
                replacements[entry.userInput.lowercased()] = entry.documentText
            }
            for word in entry.documentText.split(whereSeparator: { !EnglishWordEdit.isWordCharacter($0) }) {
                if spellings[word.lowercased()] == nil {
                    spellings[word.lowercased()] = String(word)
                }
            }
        }
        self.names = names
        self.replacements = replacements
        self.spellings = spellings
    }

    /// What the system writes for the shortcut `word` (`omw` → `On my way!`); nil when it is none.
    func replacement(for word: String) -> String? {
        replacements[word.lowercased()]
    }

    /// How `word` is written in an entry, whatever its case (`gregory` → `Gregory`); nil when none has it.
    func spelling(of word: String) -> String? {
        spellings[word.lowercased()]
    }

    private static func isSame(_ input: String, _ text: String) -> Bool {
        input.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
