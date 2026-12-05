// English mode, pure: the bundled word frequency list as a source of the words a typo likely meant.

import Foundation

/// The common English words and how common each is, read from the list swipe typing decodes
/// with (`swipe_words_english.txt`, about 12 000 words; `ios/tools/build_swipe_lexicons.py`).
///
/// `UITextChecker` knows which words exist but not which are likely: its guesses come without
/// a frequency and only for a whole word. This list adds the likely words a slip of a finger
/// away (`corrections`), the likely words a typed beginning leads to (`completions`), also when
/// the beginning itself has a slip in it (`continuations`), and the rarity `EnglishTypoModel`
/// ranks every guess with. The list holds words of plain letters and the contractions as they
/// are written (`don't`, `I'm`), which a word typed without its apostrophe is a cheap slip of;
/// lowercase but for the words always written with a capital (`Monday`, `Arizona`, `English`),
/// which a word typed in lower case is spelled as (`capitalizedSpelling`). A few of the words
/// are misspellings: the caller keeps the words the checker accepts.
struct EnglishWordFrequencies {
    static let empty = EnglishWordFrequencies(countedLines: "")

    static let resourceName = "swipe_words_english"

    /// The bundled list, read once, on first use.
    static let bundled = read(from: .main)

    /// The list in `bundle`; empty when the resource is missing.
    static func read(from bundle: Bundle) -> EnglishWordFrequencies {
        guard let url = bundle.url(forResource: resourceName, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            return .empty
        }
        return EnglishWordFrequencies(countedLines: text)
    }

    /// Shortest typed word that may be two slips (`longWordCost`) from the word it meant.
    static let longWordLength = 6
    static let shortWordCost = 1.0
    static let longWordCost = 1.5
    /// How many letters longer or shorter than the typed word a correction may be.
    static let lengthSlack = 2
    /// Shortest beginning `continuations` reads: fewer letters begin too many words.
    static let continuationMinimumLength = 3

    private struct Entry {
        /// As the list writes it (`I'm`).
        let word: String
        /// Lowercased, the apostrophe included.
        let letters: [Character]
        /// 0 for the most common word of the list to 1 for the rarest, on a log scale.
        let rarity: Double
    }

    /// Most common first.
    private let entries: [Entry]
    private let rarities: [String: Double]
    /// The words written with a capital, keyed by the word lowercased.
    private let capitalized: [String: String]
    /// The contractions as written, most common first, keyed by their letters lowercased
    /// without the apostrophe (`its` → `it's`, `id` → `I'd`).
    private let contractionsByLetters: [String: [String]]

    var isEmpty: Bool {
        entries.isEmpty
    }

    /// A list read from `word<TAB>count` lines; `#` lines are comments, lines that do not
    /// parse are left out, and a word listed twice (whatever its case) keeps its higher count.
    init(countedLines text: String) {
        var counted: [(word: String, count: Double)] = []
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let count = Double(fields[1]), count > 0 else { continue }
            counted.append((word: String(fields[0]), count: count))
        }
        counted.sort { $0.count > $1.count }
        var listed: Set<String> = []
        counted = counted.filter { listed.insert($0.word.lowercased()).inserted }
        let top = counted.first?.count ?? 1
        let span = log(top / (counted.last?.count ?? 1))

        var entries: [Entry] = []
        var rarities: [String: Double] = [:]
        var capitalized: [String: String] = [:]
        var contractionsByLetters: [String: [String]] = [:]
        for item in counted {
            let rarity = span > 0 ? log(top / item.count) / span : 0
            let key = item.word.lowercased()
            entries.append(Entry(word: item.word, letters: Array(key), rarity: rarity))
            rarities[key] = rarity
            if key != item.word {
                capitalized[key] = item.word
            }
            let letters = key.filter { !Self.isApostrophe($0) }
            if letters != key {
                contractionsByLetters[letters, default: []].append(item.word)
            }
        }
        self.entries = entries
        self.rarities = rarities
        self.capitalized = capitalized
        self.contractionsByLetters = contractionsByLetters
    }

    /// The contractions `typed` spells without its apostrophe, as the list writes them, most
    /// common first: `its` → `it's`, `lets` → `let's`, `id` → `I'd`, `well` → `we'll`. Offered
    /// also when `typed` is a word of its own, which is never corrected (`EnglishTypoModel`).
    func contractions(of typed: String) -> [String] {
        let key = typed.lowercased()
        guard !key.contains(where: Self.isApostrophe) else { return [] }
        return contractionsByLetters[key] ?? []
    }

    /// How the list writes `typed` when it writes the word with a capital (`monday` → `Monday`,
    /// `arizona` → `Arizona`, `i'm` → `I'm`), for a word typed all in lower case; nil for a
    /// word the list writes in lower case, or one typed with a capital of its own (the user's
    /// case, kept as typed).
    func capitalizedSpelling(of typed: String) -> String? {
        guard !typed.contains(where: \.isUppercase) else { return nil }
        return capitalized[typed]
    }

    /// How rare `word` is, whatever its case: 0 for the most common word to 1 for the rarest;
    /// nil for a word not in the list.
    func rarity(of word: String) -> Double? {
        rarities[word.lowercased()]
    }

    /// The words `prefix` begins and does not finish, most common first.
    func completions(of prefix: String, limit: Int) -> [String] {
        let key = Array(prefix.lowercased())
        guard !key.isEmpty, limit > 0 else { return [] }
        var result: [String] = []
        for entry in entries where entry.letters.count > key.count && entry.letters.starts(with: key) {
            result.append(entry.word)
            if result.count == limit {
                break
            }
        }
        return result
    }

    /// The words `typed` is likely a slip of, likeliest first (`EnglishTypoModel.score`): at
    /// most one whole edit away, or a slip more for a typed word of `longWordLength` letters.
    /// Never `typed` itself.
    func corrections(for typed: String, limit: Int) -> [String] {
        let key = Array(typed.lowercased())
        guard key.count >= 2 else { return [] }
        let maxCost = key.count >= Self.longWordLength ? Self.longWordCost : Self.shortWordCost
        return likeliest(limit: limit) { entry in
            guard abs(entry.letters.count - key.count) <= Self.lengthSlack,
                  entry.letters != key,
                  Self.mayBegin(entry.letters, typedAs: key)
            else {
                return nil
            }
            let cost = EnglishTypoModel.editCost(from: key, to: entry.letters)
            return cost <= maxCost ? cost : nil
        }
    }

    /// The longer words whose beginning `typed` is one finger slip of (`keybp` → `keyboard`),
    /// likeliest first. Words `typed` begins as it stands are `completions`, not these.
    func continuations(ofMistyped typed: String, limit: Int) -> [String] {
        let key = Array(typed.lowercased())
        guard key.count >= Self.continuationMinimumLength else { return [] }
        return likeliest(limit: limit) { entry in
            guard entry.letters.count > key.count, Self.mayBegin(entry.letters, typedAs: key) else { return nil }
            let beginning = Array(entry.letters[..<key.count])
            guard beginning != key else { return nil }
            let cost = EnglishTypoModel.editCost(from: key, to: beginning)
            return cost <= EnglishTypoModel.confidentCost ? cost : nil
        }
    }

    // MARK: - Private

    private static func isApostrophe(_ character: Character) -> Bool {
        character == "'" || character == "\u{2019}"
    }

    /// The `limit` entries `cost` answers for, by `EnglishTypoModel.score`; ties go to the
    /// more common word.
    private func likeliest(limit: Int, cost: (Entry) -> Double?) -> [String] {
        var found: [(index: Int, score: Double)] = []
        for (index, entry) in entries.enumerated() {
            guard let edits = cost(entry) else { continue }
            found.append((index: index, score: EnglishTypoModel.score(cost: edits, rarity: entry.rarity)))
        }
        return found
            .sorted { ($0.score, $0.index) < ($1.score, $1.index) }
            .prefix(max(limit, 0))
            .map { entries[$0.index].word }
    }

    /// A cheap first look before the edit distance: a slip rarely changes how a word begins by
    /// more than a neighbouring key, a swapped pair, or one letter missing or extra.
    private static func mayBegin(_ word: [Character], typedAs typed: [Character]) -> Bool {
        guard let wanted = word.first, let hit = typed.first else { return false }
        if wanted == hit || EnglishTypoModel.areNeighbouringKeys(wanted, hit) {
            return true
        }
        return (word.count > 1 && word[1] == hit) || (typed.count > 1 && typed[1] == wanted)
    }
}
