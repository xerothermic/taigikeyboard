@testable import TaigiKeyboard
import XCTest

/// Which emoji the words of a search find in the lines of `emoji_search.txt`, and which of them come first.
final class EmojiSearchIndexTests: XCTestCase {
    /// `lines`: emoji and skin tones, English name, other English words, Hanji: the name and its Taigi words, `||`, the
    /// keywords, `||` and the Taigi words of those. `first`: what means an emoji first, each word behind its place.
    private func index(
        _ lines: [(emoji: String, name: String, words: String, hanji: String)],
        first: [String: String] = [:],
    ) -> EmojiSearchIndex {
        let text = lines.map { line in
            "\(line.emoji)\t\(line.name)|\(line.words)\t\(line.hanji)" + (first[line.emoji].map { "\t\($0)" } ?? "") + "\n"
        }.joined()
        return EmojiSearchIndex(bytes: Data(("# the first lines are comments\n# 🐶\tdog|dog\t狗\n" + text).utf8))
    }

    private func english(_ words: String...) -> EmojiSearchTerms {
        EmojiSearchTerms(english: words, isEnglishMode: true)
    }

    private func hanji(_ words: String...) -> EmojiSearchTerms {
        EmojiSearchTerms(hanji: words)
    }

    // MARK: - What a word means first

    /// Whatever else has the word, and in the order of the list, not of the keyboard.
    func testFirst_comesBeforeTheNameOfAnother_inItsOwnOrder() {
        let index = index(
            [
                ("🚋", "car", "", "車"),
                ("🚙", "sport utility vehicle", "", "休旅車"),
                ("🚗", "automobile", "", "汽車"),
                ("🃏", "card", "", "車票"),
            ],
            first: ["🚗": "0car|0車", "🚙": "0suv|1car|1車"],
        )
        XCTAssertEqual(index.emoji(for: english("car"), limit: 9).map(\.emoji), ["🚗", "🚙", "🚋", "🃏"])
        XCTAssertEqual(index.emoji(for: hanji("車"), limit: 9).map(\.emoji), ["🚗", "🚙", "🚋", "🃏"])
        XCTAssertEqual(index.emoji(for: english("cars"), limit: 9).map(\.emoji), ["🚗", "🚙", "🚋"])
        XCTAssertEqual(index.emoji(for: english("su"), limit: 9).map(\.emoji), ["🚙"], "the beginning of it")
    }

    func testFirst_mayBeSeveralWords() {
        let index = index(
            [("🎉", "party popper", "", "拉炮"), ("🎂", "birthday cake", "", "生日蛋糕")],
            first: ["🎉": "0happy new year|1happy birthday", "🎂": "0happy birthday"],
        )
        XCTAssertEqual(index.emoji(for: english("happy", "birthday"), limit: 9).map(\.emoji), ["🎂", "🎉"])
        XCTAssertEqual(index.emoji(for: english("happy", "n"), limit: 9).map(\.emoji), ["🎉"])
        XCTAssertEqual(index.emoji(for: english("new", "year"), limit: 9), [], "what is in the middle of it does not count")
    }

    // MARK: - English

    /// What ends the name says what the emoji is, and less before it is nearer.
    func testWordOfTheName_lastWordFirst_andTheShortestName() {
        let index = index([
            ("😍", "smiling face with heart eyes", "", "花痴"),
            ("🫶", "heart hands", "", "雙手心形"),
            ("🖤", "black heart", "", "黑心"),
            ("❤️", "red heart", "", "紅心"),
        ])
        XCTAssertEqual(index.emoji(for: english("heart"), limit: 9).map(\.emoji), ["❤️", "🖤", "🫶", "😍"])
    }

    func testFillers_areNotLookedFor_unlessThereIsNothingElse() {
        let index = index([
            ("💌", "love letter", "", "情書"),
            ("🤟", "love you gesture", "", "愛你手勢"),
            ("🫵", "index pointing at the viewer", "you", "你"),
        ])
        XCTAssertEqual(index.emoji(for: english("i", "love", "you"), limit: 9).map(\.emoji), ["💌", "🤟"])
        XCTAssertEqual(index.emoji(for: english("love", "you", "gesture"), limit: 9).map(\.emoji), ["🤟"])
        XCTAssertEqual(index.emoji(for: english("you"), limit: 9).map(\.emoji), ["🤟", "🫵"])
    }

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

    func testHanji_taigiWordOfTheName_thenKeyword_thenTaigiWordOfAKeyword() {
        let index = index([
            ("🥳", "partying face", "", "派對臉||帽子||帽仔"),
            ("🧢", "billed cap", "", "棒球帽||帽仔"),
            ("👒", "hat", "", "帽子|帽仔"),
        ])
        XCTAssertEqual(index.emoji(for: hanji("帽仔"), limit: 9).map(\.emoji), ["👒", "🧢", "🥳"])
    }

    /// The beginning of a name and the end of another word cost the same: the order of the keyboard decides.
    func testHanji_nameFirst_thenWord_thenEndOfName_thenBeginningOfName_thenPartsOfWords() {
        let index = index([
            ("🛣️", "motorway", "", "高速公路||車道"),
            ("🎫", "ticket", "", "車票"),
            ("🚦", "light", "", "紅綠燈||塞車"),
            ("🚑", "ambulance", "", "救護車"),
            ("🚗", "car", "", "汽車"),
            ("🚙", "suv", "", "休旅車||車"),
            ("🚘", "oncoming", "", "車"),
        ])
        XCTAssertEqual(
            index.emoji(for: hanji("車"), limit: 9).map(\.emoji),
            ["🚘", "🚙", "🚗", "🚑", "🎫", "🚦", "🛣️"],
        )
    }

    /// The Taigi word for a small or everyday thing often ends in 仔, which Mandarin leaves out.
    func testHanjiWithFinalA_findsTheWordWithoutIt() {
        let index = index([("🐕", "dog", "", "狗"), ("🐈", "cat", "", "貓||貓仔")])
        XCTAssertEqual(index.emoji(for: hanji("狗仔"), limit: 9).map(\.emoji), ["🐕"])
        XCTAssertEqual(index.emoji(for: hanji("貓仔"), limit: 9).map(\.emoji), ["🐈"])
        XCTAssertEqual(index.emoji(for: hanji("仔"), limit: 9).map(\.emoji), ["🐈"])
    }

    /// 花 and 火 are both `hue`: the many flowers leave a place for the fire.
    func testManyEmojiOfOneWord_leaveRoomForTheNextWord() throws {
        let flowers = (1 ... 20).map { ("\($0)", "flower \($0)", "", "花\($0)||花") }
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

    /// In English mode `hi` does not begin with a fish, though 魚 is its name, and the fish is found all the same.
    func testWholeWordOfTheLanguageTyped_comesBeforeTheNameInTheOther() {
        let index = index([("🐟", "fish", "", "魚"), ("🚄", "high speed train", "", "高鐵"), ("👋", "waving hand", "hi", "揮手")])
        for (isEnglishMode, expected) in [(true, ["👋", "🚄", "🐟"]), (false, ["🐟", "👋", "🚄"])] {
            let terms = EmojiSearchTerms(english: ["hi"], hanji: ["魚"], isEnglishMode: isEnglishMode)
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

    /// The name of an emoji finds it, and nothing comes before it but emoji of the same name, unless the name is a word
    /// that means others first. Of the names a few dozen, from all over the file: a search takes its time without the
    /// optimizer.
    func testBundledFile_emojiAreFoundByTheirNames() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "emoji_search", withExtension: "txt"))
        let index = EmojiSearchIndex(bundle: .main)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("# ") }
        XCTAssertGreaterThan(lines.count, 1800)
        let first = Set(lines.flatMap { line in
            line.split(separator: "\t").dropFirst(3).flatMap { $0.split(separator: "|") }.map { String($0.dropFirst()) }
        })
        XCTAssertGreaterThan(first.count, 200)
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
                where place.isMultiple(of: 97) && !first.contains(name)
            {
                XCTAssertEqual(Set(index.emoji(for: terms(name), limit: emoji.count).map(\.emoji)), emoji, name)
            }
        }
    }
}
