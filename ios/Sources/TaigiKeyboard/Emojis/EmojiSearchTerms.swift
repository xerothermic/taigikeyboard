// Emoji search, pure: the words that a query looks for. Foundation only.

import Foundation

/// What a query looks for among the words of the emoji (`EmojiSearchIndex`).
struct EmojiSearchTerms: Equatable {
    /// Words of small letters and digits. An emoji has to have all of them, in the singular or with more behind them too.
    var english: [String] = []
    /// Words of Hanji, the likeliest first. An emoji has to have one of them, or a word that begins or ends with it.
    var hanji: [String] = []
    /// Whether the keyboard types English, whose words then count for more than the Hanji; else for less.
    var isEnglishMode = false
}

extension EmojiSearchTerms {
    /// Something the lexicon has for the query.
    struct LexiconWord {
        let hanji: String
        let romanization: String
    }

    /// English words that say nothing of what is looked for, as in `i love you` and `i'm sorry`, unless there are no others.
    static let fillers: Set<String> = [
        "a", "am", "an", "and", "are", "be", "d", "for", "i", "im", "in", "is", "it", "ll", "m", "me", "much", "my", "of", "on",
        "our", "re", "s", "so", "t", "that", "the", "this", "to", "u", "ur", "ve", "very", "we", "with", "you", "your",
    ]

    /// As many Hanji as a syllable typed without its tone commonly stands for. With more of them every search takes
    /// longer, and finds more that is not meant.
    private static let mostHanji = 10

    /// `words`: what the lexicon has for `query`, those in common use first.
    init(query: String, words: [LexiconWord], isEnglishMode: Bool) {
        self.init(
            english: Self.englishWords(of: query),
            hanji: Self.hanji(of: words),
            isEnglishMode: isEnglishMode,
        )
    }

    /// The words of `query` as `ios/tools/build_emoji_search.py` writes those of the emoji: in small letters, without
    /// accents, split at everything else.
    private static func englishWords(of query: String) -> [String] {
        query.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.properties.canonicalCombiningClass == .notReordered }
            .split { !("a" ... "z").contains($0) && !("0" ... "9").contains($0) }
            .map { String($0) }
    }

    /// The Hanji of `words`, each once. Those with the fewest letters come first: they are what was typed, and the
    /// others only begin with it.
    private static func hanji(of words: [LexiconWord]) -> [String] {
        let words = words.map { (hanji: $0.hanji, letters: $0.romanization.count(where: \.isLetter)) }
        let fewest = words.map(\.letters).min()
        let (whole, longer) = (words.filter { $0.letters == fewest }, words.filter { $0.letters != fewest })
        var hanji: [String] = []
        for word in whole + longer where hanji.count < mostHanji && !hanji.contains(word.hanji) {
            hanji.append(word.hanji)
        }
        return hanji
    }
}
