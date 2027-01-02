@testable import TaigiKeyboard
import XCTest

/// Which emoji the words of a search find in the lines of `emoji_search.txt`, and which of them come first.
final class EmojiSearchIndexTests: XCTestCase {
    /// `lines`: emoji and skin tones, English name, other English words, Hanji with the name first.
    private func index(_ lines: [(emoji: String, name: String, words: String, hanji: String)]) -> EmojiSearchIndex {
        let text = lines.map { "\($0.emoji)\t\($0.name)|\($0.words)\t\($0.hanji)\n" }.joined()
        return EmojiSearchIndex(bytes: Data(("# the first lines are comments\n# 🐶\tdog|dog\t狗\n" + text).utf8))
    }

    private func english(_ words: String...) -> EmojiSearchTerms {
        EmojiSearchTerms(english: words, isEnglishMode: true)
    }

    private func hanji(_ words: String...) -> EmojiSearchTerms {
        EmojiSearchTerms(hanji: words)
    }

    // MARK: - English

    func testEnglishWord_nameFirst_thenWordOfName_thenOtherWord_thenBeginnings() {
        let index = index([
            ("🌭", "hot dog", "frankfurter dogs", "熱狗"),
            ("🐕‍🦺", "service animal", "dog", "服務犬"),
            ("🎃", "pumpkin", "dogfight", "南瓜"),
            ("🦮", "doghouse", "", "狗屋"),
            ("🐕", "dog", "pet", "狗"),
            ("🐈", "cat", "pet", "貓"),
        ])
        XCTAssertEqual(index.emoji(for: english("dog"), limit: 9).map(\.emoji), ["🐕", "🌭", "🐕‍🦺", "🦮", "🎃"])
    }

    /// The word nearest to what is typed so far comes before the order of the keyboard.
    func testBeginningOfEnglishWord_shortestRestFirst() {
        let index = index([
            ("🍱", "bento box", "catering", "便當"),
            ("🐛", "caterpillar", "", "毛蟲"),
            ("🐈", "cats", "", "貓"),
        ])
        XCTAssertEqual(index.emoji(for: english("cat"), limit: 9).map(\.emoji), ["🐈", "🐛", "🍱"])
    }

    /// Most words of the emoji are in the singular.
    func testPlural_findsWhatTheWordFinds_butBehindTheWordItself() {
        let index = index([
            ("🆕", "new button", "", "新"),
            ("📰", "newspaper", "news", "報紙"),
            ("😺", "grinning cat", "", "笑貓"),
            ("🐾", "paw prints", "cat", "掌印"),
            ("🐈", "cat", "", "貓"),
            ("🥊", "boxing glove", "box", "拳擊手套"),
            ("👶", "baby", "", "嬰兒"),
            ("🚗", "car", "i", "汽車"),
        ])
        for (query, expected) in [
            ("cats", ["🐈", "😺", "🐾"]), ("news", ["📰", "🆕"]), ("boxes", ["🥊"]), ("babies", ["👶"]),
            ("cares", []), ("babys", ["👶"]), ("is", []), ("s", []),
        ] {
            XCTAssertEqual(index.emoji(for: english(query), limit: 9).map(\.emoji), expected, query)
        }
        XCTAssertEqual(index.emoji(for: english("grinning", "cats"), limit: 9).map(\.emoji), ["😺"])
    }

    func testEnglishWords_haveToBeThereAll() {
        let index = index([
            ("❤️", "red heart", "love", "紅心"),
            ("💙", "blue heart", "love", "藍心"),
            ("🟥", "red square", "", "紅色方塊"),
        ])
        XCTAssertEqual(index.emoji(for: english("heart", "red"), limit: 9).map(\.emoji), ["❤️"])
        XCTAssertEqual(index.emoji(for: english("blue", "h"), limit: 9).map(\.emoji), ["💙"])
        XCTAssertEqual(index.emoji(for: english("red", "love", "blue"), limit: 9), [])
    }

    func testNothingToLookFor_findsNothing() {
        XCTAssertEqual(index([("🐕", "dog", "", "狗")]).emoji(for: english(), limit: 9), [])
    }

    // MARK: - Hanji

    /// The beginning of a name and the end of another word cost the same: the order of the keyboard decides.
    func testHanji_nameFirst_thenWord_thenEndOfName_thenBeginningOfName_thenPartsOfWords() {
        let index = index([
            ("🛣️", "motorway", "", "高速公路|車道"),
            ("🎫", "ticket", "", "車票"),
            ("🚦", "light", "", "紅綠燈|塞車"),
            ("🚑", "ambulance", "", "救護車"),
            ("🚗", "car", "", "汽車"),
            ("🚙", "suv", "", "休旅車|車"),
            ("🚘", "oncoming", "", "車"),
        ])
        XCTAssertEqual(
            index.emoji(for: hanji("車"), limit: 9).map(\.emoji),
            ["🚘", "🚙", "🚗", "🚑", "🎫", "🚦", "🛣️"],
        )
    }

    /// The Taigi word for a small or everyday thing often ends in 仔, which Mandarin leaves out.
    func testHanjiWithFinalA_findsTheWordWithoutIt() {
        let index = index([("🐕", "dog", "", "狗"), ("🐈", "cat", "", "貓|貓仔")])
        XCTAssertEqual(index.emoji(for: hanji("狗仔"), limit: 9).map(\.emoji), ["🐕"])
        XCTAssertEqual(index.emoji(for: hanji("貓仔"), limit: 9).map(\.emoji), ["🐈"])
        XCTAssertEqual(index.emoji(for: hanji("仔"), limit: 9).map(\.emoji), ["🐈"])
    }

    /// 花 and 火 are both `hue`: the many flowers leave a place for the fire.
    func testManyEmojiOfOneWord_leaveRoomForTheNextWord() throws {
        let flowers = (1 ... 20).map { ("\($0)", "flower \($0)", "", "花\($0)|花") }
        let index = index(flowers + [("🔥", "fire", "", "火")])
        let found = index.emoji(for: hanji("花", "火"), limit: 9).map(\.emoji)
        XCTAssertEqual(found.first, "🔥", "its name is the word")
        XCTAssertEqual(Array(found.dropFirst()), (1 ... 8).map(String.init))
        let second = index.emoji(for: hanji("花", "x", "火"), limit: 30).map(\.emoji)
        XCTAssertEqual(second.count, 21)
        XCTAssertLessThan(try XCTUnwrap(second.firstIndex(of: "🔥")), 4)
    }

    // MARK: - Both

    func testLanguageOfTheKeyboard_comesFirst() {
        let index = index([("👟", "shoe", "", "鞋子"), ("🐟", "fish", "", "魚")])
        for (isEnglishMode, expected) in [(true, ["👟", "🐟"]), (false, ["🐟", "👟"])] {
            let terms = EmojiSearchTerms(english: ["shoe"], hanji: ["魚"], isEnglishMode: isEnglishMode)
            XCTAssertEqual(index.emoji(for: terms, limit: 9).map(\.emoji), expected, "English mode: \(isEnglishMode)")
        }
    }

    func testFound_hasTheSkinTones_andNoneThatCannotBeDrawn() {
        let index = index([
            ("👋 👋🏻 👋🏿", "waving hand", "", "揮手"),
            ("🫆", "waving fingerprint", "", "指紋"),
            ("🌊", "waving water", "", "波浪"),
        ])
        XCTAssertEqual(
            index.emoji(for: english("waving"), limit: 2) { !["🫆", "👋🏿"].contains($0) },
            [FoundEmoji(emoji: "👋", skinTones: ["👋🏻"]), FoundEmoji(emoji: "🌊", skinTones: [])],
            "what is left out does not count for the limit",
        )
    }

    /// The comments begin with `# `, the keycap with the same character.
    func testKeycapOfTheHash_isNoComment() {
        let index = index([("#️⃣", "hash sign", "pound", "井字號")])
        XCTAssertEqual(index.emoji(for: english("pound"), limit: 9).map(\.emoji), ["#️⃣"])
    }

    // MARK: - The file of the keyboard

    /// The name of an emoji finds it, and nothing comes before it but emoji of the same name. Of the names a few dozen,
    /// from all over the file: a search takes its time without the optimizer.
    func testBundledFile_emojiAreFoundByTheirNames() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "emoji_search", withExtension: "txt"))
        let index = EmojiSearchIndex(bundle: .main)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("# ") }
        XCTAssertGreaterThan(lines.count, 1800)
        for (column, terms) in [
            (1, { (name: String) in EmojiSearchTerms(english: name.split(separator: " ").map(String.init)) }),
            (2, { (name: String) in EmojiSearchTerms(hanji: [name]) }),
        ] {
            var emojiByName: [String: Set<String>] = [:]
            for line in lines {
                let parts = line.split(separator: "\t")
                let emoji = try XCTUnwrap(parts[0].split(separator: " ").first)
                let name = try XCTUnwrap(parts[column].split(separator: "|").first)
                emojiByName[String(name), default: []].insert(String(emoji))
            }
            for (place, (name, emoji)) in emojiByName.sorted(by: { $0.key < $1.key }).enumerated()
                where place.isMultiple(of: 97)
            {
                XCTAssertEqual(Set(index.emoji(for: terms(name), limit: emoji.count).map(\.emoji)), emoji, name)
            }
        }
    }
}
