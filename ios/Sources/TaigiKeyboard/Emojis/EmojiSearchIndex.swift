// Emoji search, pure: which emoji the words of a search find, and which of them come first. Foundation only.

import Foundation

/// An emoji that was found, and the skin tones it comes in.
struct FoundEmoji: Equatable {
    let emoji: String
    let skinTones: [String]
}

/// The names and keywords of every emoji, one line for each, in the order of the emoji keyboard:
/// `emoji_search.txt`, which `ios/tools/build_emoji_search.py` writes and describes.
///
/// A search goes through the bytes of the file, which takes a few milliseconds and no more memory than its 240 KB.
/// Read into strings it would take over a megabyte of the 64 that the keyboard extension may have.
struct EmojiSearchIndex {
    private static let resourceName = "emoji_search"

    private let bytes: Data

    /// The file in `bundle`. Missing there, `make ios-lexicons` was not run before the build, and nothing is found.
    init(bundle: Bundle) {
        guard let url = bundle.url(forResource: Self.resourceName, withExtension: "txt"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
        else {
            assertionFailure("[EMOJI] \(Self.resourceName).txt is not bundled: run `make ios-lexicons`")
            self.init(bytes: Data())
            return
        }
        self.init(bytes: bytes)
    }

    init(bytes: Data) {
        self.bytes = bytes
    }

    /// The emoji for `terms`, the best first and at most `limit`. An emoji or skin tone that `isShown` refuses is left
    /// out.
    ///
    /// An emoji costs how a word meets it (`Kind`), which of the Hanji words that is, and how many emoji the same word
    /// meets in the same way before it: those where less is left over (車 in 汽車, then in 救護車), then those before
    /// it on the emoji keyboard. So the many emoji of one word do not keep those of the next from the first places.
    func emoji(for terms: EmojiSearchTerms, limit: Int, isShown: (String) -> Bool = { _ in true }) -> [FoundEmoji] {
        bytes.withUnsafeBytes { buffer in
            let file = Lines(buffer)
            let english = EnglishWords(terms.english)
            let hanji = terms.hanji.map(HanjiWord.init)
            var englishMatches: [Match] = []
            var hanjiMatches = [[Match]](repeating: [], count: hanji.count)
            file.forEachEmoji { emoji in
                if let match = file.match(english, with: emoji) {
                    englishMatches.append(match)
                }
                file.match(hanji, with: emoji) { index, match in
                    hanjiMatches[index].append(match)
                }
            }

            var costs: [Int: Int] = [:]
            charge(englishMatches, from: terms.isEnglishMode ? 0 : Self.costOfOtherLanguage, to: &costs)
            for (place, matches) in hanjiMatches.enumerated() {
                charge(matches, from: place + (terms.isEnglishMode ? Self.costOfOtherLanguage : 0), to: &costs)
            }

            var found: [FoundEmoji] = []
            for (line, _) in costs.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }) where found.count < limit {
                let emoji = file.emoji(at: line)
                if isShown(emoji[0]) {
                    found.append(FoundEmoji(emoji: emoji[0], skinTones: emoji.dropFirst().filter(isShown)))
                }
            }
            return found
        }
    }

    /// What the words of the language that is not typed cost more: enough for every whole word of the other to come before
    /// them. 魚, the name of an emoji, is `hi`, but where English is typed 👋 is the first.
    private static let costOfOtherLanguage = 13

    /// Gives each emoji that one word meets its cost, by where its line begins, unless another word has given it less.
    private func charge(_ matches: [Match], from first: Int, to costs: inout [Int: Int]) {
        var met: [Kind: Int] = [:]
        for match in matches.sorted() {
            let before = met[match.kind, default: 0]
            met[match.kind] = before + 1
            let cost = first + match.kind.cost + before
            costs[match.line] = min(costs[match.line] ?? cost, cost)
        }
    }

    /// How a word meets an emoji, the best first. In Hanji the end of a word says what a thing is (a 救護車 is a 車), and
    /// its beginning what it has to do with.
    private enum Kind: Int, Comparable {
        /// The emoji is what people mean by it (`emoji/src/search_first.tsv`).
        case first
        /// It is the name; of several English words, all of them together are.
        case name
        /// It is a word of the English name, or a keyword in Hanji.
        case word
        /// It is one of the other English words, or a Taigi word for one of the keywords in Hanji.
        case keyword
        /// Without its final 仔 it is one of the words of Hanji: 狗仔.
        case wordWithoutA
        case endOfName
        /// Of what people mean by the emoji.
        case beginningOfFirst
        /// Of the name in Hanji, or of a word of the English name.
        case beginningOfName
        case endOfWord
        case beginningOfWord

        var cost: Int {
            switch self {
            case .first: 0
            case .name: 4
            case .word: 8
            case .keyword, .wordWithoutA, .endOfName: 12
            case .beginningOfFirst, .beginningOfName, .endOfWord: 16
            case .beginningOfWord: 20
            }
        }

        static func < (lhs: Kind, rhs: Kind) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    private struct Match: Comparable {
        let kind: Kind
        /// How many bytes longer the word of the emoji is, or shorter where it is the singular. For a word of an English
        /// name see `restOfName`, and for what people mean by an emoji `matchFirst`.
        let rest: Int
        /// Where the line of the emoji begins.
        let line: Int

        static func < (lhs: Match, rhs: Match) -> Bool {
            (lhs.kind, lhs.rest, lhs.line) < (rhs.kind, rhs.rest, rhs.line)
        }
    }

    private struct EnglishWords {
        /// An emoji has to have all of them: `love` of `i love you`.
        let each: [[UInt8]]
        /// The whole query, and those words of it alone.
        let phrases: [[UInt8]]

        init(_ words: [String]) {
            let telling = words.filter { !EmojiSearchTerms.fillers.contains($0) }
            let each = telling.isEmpty ? words : telling
            self.each = each.map { Array($0.utf8) }
            phrases = (each == words ? [words] : [words, each]).map { Array($0.joined(separator: " ").utf8) }
        }
    }

    private struct HanjiWord {
        let whole: [UInt8]
        /// Nil where it does not end in 仔, or is nothing else.
        let withoutA: [UInt8]?

        init(_ word: String) {
            whole = Array(word.utf8)
            withoutA = word.count > 1 && word.hasSuffix("仔") ? Array(word.dropLast().utf8) : nil
        }
    }

    /// The bytes of the file, and what a search asks about them.
    private struct Lines {
        /// Where the parts of a line are: `emoji skin-tone ...<TAB>name|word word ...<TAB>name|word|word ...`, and for an
        /// emoji that a word means first `<TAB>0word|1phrase of words ...`.
        struct Emoji {
            let line: Int
            let englishName: Range<Int>
            let englishWords: Range<Int>
            let hanji: Range<Int>
            /// The words that mean it first, each behind the place that the emoji has among those of the word.
            let first: Range<Int>
        }

        private let bytes: UnsafeRawBufferPointer

        init(_ bytes: UnsafeRawBufferPointer) {
            self.bytes = bytes
        }

        func forEachEmoji(_ body: (Emoji) -> Void) {
            forEachPart(of: bytes.indices, endingWith: .newline) { line in
                // A comment begins with `# `, which the emoji #️⃣ does not.
                guard !has([UInt8(ascii: "#"), .space], at: line.lowerBound, in: line) else { return }
                let english = end(of: line.lowerBound, in: line, at: .tab) + 1
                let englishWords = end(of: english, in: line, at: .bar) + 1
                let hanji = end(of: englishWords, in: line, at: .tab) + 1
                let hanjiEnd = end(of: hanji, in: line, at: .tab)
                body(Emoji(
                    line: line.lowerBound,
                    englishName: english ..< englishWords - 1,
                    englishWords: englishWords ..< hanji - 1,
                    hanji: hanji ..< hanjiEnd,
                    first: min(hanjiEnd + 1, line.upperBound) ..< line.upperBound,
                ))
            }
        }

        /// The emoji of the line that begins at `line`, and its skin tones.
        func emoji(at line: Int) -> [String] {
            String(decoding: bytes[line ..< end(of: line, in: bytes.indices, at: .tab)], as: UTF8.self)
                .split(separator: " ")
                .map(String.init)
        }

        /// How `words` meet the English of `emoji`: all of them together, or as the one that does worst.
        func match(_ words: EnglishWords, with emoji: Emoji) -> Match? {
            var best = matchEach(words, with: emoji)
            for phrase in words.phrases {
                if let first = matchFirst(phrase, with: emoji) {
                    best = Self.better(best, first)
                }
                if bytes[emoji.englishName].elementsEqual(phrase) {
                    best = Self.better(best, Match(kind: .name, rest: 0, line: emoji.line))
                } else if isPlural(phrase, of: emoji.englishName) {
                    best = Self.better(best, Match(kind: .word, rest: 0, line: emoji.line))
                }
            }
            return best
        }

        /// How `word` meets what people mean by `emoji`. Of several emoji for one word, each has its place among them.
        private func matchFirst(_ word: [UInt8], with emoji: Emoji) -> Match? {
            var best: Match?
            forEachPart(of: emoji.first, endingWith: .bar) { part in
                let place = Int(bytes[part.lowerBound] - UInt8(ascii: "0"))
                let first = part.dropFirst()
                let rest = first.count - word.count
                let kind: Kind? = if has(word, at: first.lowerBound, in: first) {
                    rest == 0 ? .first : .beginningOfFirst
                } else if isPlural(word, of: first) {
                    .name
                } else {
                    nil
                }
                if let kind {
                    best = Self.better(best, Match(kind: kind, rest: abs(rest) * 10 + place, line: emoji.line))
                }
            }
            return best
        }

        /// A plural counts for less than the word itself: `news` is in the newspaper before it is more than one thing
        /// that is new.
        private func matchEach(_ words: EnglishWords, with emoji: Emoji) -> Match? {
            var worst: Match?
            for word in words.each {
                var best: Match?
                for (words, whole, plural, beginning) in [
                    (emoji.englishName, Kind.word, Kind.keyword, Kind.beginningOfName),
                    (emoji.englishWords, Kind.keyword, Kind.beginningOfWord, Kind.beginningOfWord),
                ] {
                    forEachPart(of: words, endingWith: .space) { part in
                        let rest = part.count - word.count
                        let match: Match? = if has(word, at: part.lowerBound, in: part) {
                            if rest > 0 {
                                Match(kind: beginning, rest: rest, line: emoji.line)
                            } else if whole == .word {
                                Match(kind: whole, rest: restOfName(part, of: emoji), line: emoji.line)
                            } else {
                                Match(kind: whole, rest: 0, line: emoji.line)
                            }
                        } else if isPlural(word, of: part) {
                            Match(kind: plural, rest: abs(rest), line: emoji.line)
                        } else {
                            nil
                        }
                        if let match {
                            best = Self.better(best, match)
                        }
                    }
                }
                guard let best else { return nil }
                worst = worst.map { max($0, best) } ?? best
            }
            return worst
        }

        /// What the English name of `emoji` has besides `word`. Its last word says what it is: for `heart` the `red heart`
        /// comes before the `blue heart`, and both before the `heart hands`.
        private func restOfName(_ word: Range<Int>, of emoji: Emoji) -> Int {
            let isLast = word.upperBound == emoji.englishName.upperBound
            return emoji.englishName.count - word.count + (isLast ? 0 : Self.longerThanAnyName)
        }

        private static let longerThanAnyName = 1000

        /// Whether `word` is the plural of `part`: `dogs`, `boxes`, `babies`.
        private func isPlural(_ word: [UInt8], of part: Range<Int>) -> Bool {
            let singular = bytes[part]
            guard word.last == UInt8(ascii: "s"), singular.count > 1, singular.count < word.count, let end = singular.last
            else { return false }
            let stem = word.dropLast()
            if stem.elementsEqual(singular) {
                return true
            }
            guard stem.last == UInt8(ascii: "e") else { return false }
            return if end == UInt8(ascii: "y") {
                stem.dropLast().last == UInt8(ascii: "i") && stem.dropLast(2).elementsEqual(singular.dropLast())
            } else {
                "sxzho".utf8.contains(end) && stem.dropLast().elementsEqual(singular)
            }
        }

        /// Gives `body` each of `words` that meets the Hanji of `emoji`, by its index, and how: as the best of them. They
        /// are three groups with nothing between two bars after each: the name and the Taigi words for it, the keywords,
        /// and the Taigi words for those.
        func match(_ words: [HanjiWord], with emoji: Emoji, _ body: (Int, Match) -> Void) {
            var best = words.map { matchFirst($0.whole, with: emoji) }
            var whole = Kind.name
            forEachPart(of: emoji.hanji, endingWith: .bar) { part in
                guard !part.isEmpty else {
                    whole = whole == .name ? .word : .keyword
                    return
                }
                let isName = part.lowerBound == emoji.hanji.lowerBound
                for (index, word) in words.enumerated() {
                    if let match = match(word, with: part, isName: isName, whole: whole, line: emoji.line) {
                        best[index] = Self.better(best[index], match)
                    }
                }
            }
            for (index, match) in best.enumerated() {
                if let match {
                    body(index, match)
                }
            }
        }

        /// How `word` meets `part`, one of the Hanji words of an emoji, which counts as `whole` if it is the same.
        private func match(_ word: HanjiWord, with part: Range<Int>, isName: Bool, whole: Kind, line: Int) -> Match? {
            let rest = part.count - word.whole.count
            let kind: Kind? = if has(word.whole, at: part.upperBound - word.whole.count, in: part) {
                rest == 0 ? whole : isName ? .endOfName : .endOfWord
            } else if has(word.whole, at: part.lowerBound, in: part) {
                isName ? .beginningOfName : .beginningOfWord
            } else if let withoutA = word.withoutA, bytes[part].elementsEqual(withoutA) {
                .wordWithoutA
            } else {
                nil
            }
            return kind.map { Match(kind: $0, rest: max(rest, 0), line: line) }
        }

        private static func better(_ best: Match?, _ match: Match) -> Match {
            best.map { min($0, match) } ?? match
        }

        /// Where the part that begins at `start` ends: at the next `separator`, or with `range`.
        private func end(of start: Int, in range: Range<Int>, at separator: UInt8) -> Int {
            guard let base = bytes.baseAddress,
                  let found = memchr(base + start, Int32(separator), range.upperBound - start)
            else { return range.upperBound }
            return UnsafeRawPointer(found) - base
        }

        private func forEachPart(of range: Range<Int>, endingWith separator: UInt8, _ body: (Range<Int>) -> Void) {
            var start = range.lowerBound
            while start < range.upperBound {
                let end = end(of: start, in: range, at: separator)
                body(start ..< end)
                start = end + 1
            }
        }

        private func has(_ word: [UInt8], at start: Int, in range: Range<Int>) -> Bool {
            guard start >= range.lowerBound, start + word.count <= range.upperBound, let base = bytes.baseAddress
            else { return false }
            return memcmp(base + start, word, word.count) == 0
        }
    }
}

private extension UInt8 {
    static let newline = UInt8(ascii: "\n")
    static let tab = UInt8(ascii: "\t")
    static let space = UInt8(ascii: " ")
    static let bar = UInt8(ascii: "|")
}
