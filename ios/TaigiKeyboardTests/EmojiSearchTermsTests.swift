@testable import TaigiKeyboard
import XCTest

/// The words that a query and what the lexicon has for it are a search for.
final class EmojiSearchTermsTests: XCTestCase {
    private func terms(_ query: String, _ words: [(hanji: String, romanization: String)] = []) -> EmojiSearchTerms {
        EmojiSearchTerms(
            query: query,
            words: words.map { .init(hanji: $0.hanji, romanization: $0.romanization) },
            isEnglishMode: false,
        )
    }

    func testEnglishWords_areSmallLettersWithoutAccents() {
        XCTAssertEqual(terms("dog").english, ["dog"])
        XCTAssertEqual(terms(" Red  heart ").english, ["red", "heart"])
        XCTAssertEqual(terms("piñata, 100%").english, ["pinata", "100"])
        XCTAssertEqual(terms("ㄍㄠ").english, [])
        XCTAssertEqual(terms("").english, [])
    }

    /// The rows for `kau`, in the order of the lexicon: 教會 is more common than 狗, but longer than what was typed.
    func testHanji_wordsAsLongAsTheQueryComeFirst() {
        let words = [("到", "kàu"), ("教會", "kàu-huē"), ("交", "kau"), ("狗", "káu"), ("狗仔", "káu-á")]
        XCTAssertEqual(terms("kau", words).hanji, ["到", "交", "狗", "教會", "狗仔"])
    }

    /// `o͘` and `a̍` are one letter, however many code points they take.
    func testHanji_letterWithMarksCountsOnce() {
        XCTAssertEqual(terms("lo", [("大路", "tōa-lō͘"), ("路", "lō͘"), ("羅", "lô")]).hanji, ["路", "羅", "大路"])
        XCTAssertEqual(terms("lak", [("六月", "la̍k-goe̍h"), ("六", "la̍k"), ("落", "lak")]).hanji, ["六", "落", "六月"])
    }

    func testHanji_eachOnce_andNoMoreThanTen() {
        let words = [("狗", "káu"), ("狗", "kâu"), ("猴", "kâu")] + (1 ... 20).map { ("\($0)", "kau") }
        XCTAssertEqual(terms("kau", words).hanji, ["狗", "猴", "1", "2", "3", "4", "5", "6", "7", "8"])
    }
}
