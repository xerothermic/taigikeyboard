@testable import TaigiKeyboard
import XCTest

/// The query of a search and what is found for it, with answers that come when the test says so.
final class EmojiSearchTests: XCTestCase {
    private struct Search {
        let query: String
        let work: DispatchWorkItem
        let answer: ([FoundEmoji]) -> Void
    }

    private var searches: [Search] = []
    private lazy var search = EmojiSearch { [unowned self] query, then in
        let work = DispatchWorkItem {}
        searches.append(Search(query: query, work: work, answer: then))
        return work
    }

    private func answer(_ index: Int, _ emoji: String...) {
        searches[index].answer(emoji.map { FoundEmoji(emoji: $0, skinTones: []) })
    }

    private var found: [String] {
        search.found.map(\.emoji)
    }

    override func setUp() {
        super.setUp()
        search.open()
    }

    func testEachLetter_looksForTheWholeQuery() {
        search.type("k")
        search.type("A")
        search.type("u")
        XCTAssertEqual(search.query, "kau")
        XCTAssertEqual(searches.map(\.query), ["k", "ka", "kau"])
        XCTAssertEqual(searches.map(\.work.isCancelled), [true, true, false])
    }

    func testAnswer_countsForTheQueryAsItStandsOnly() {
        search.type("do")
        answer(0, "🕊️")
        XCTAssertEqual(found, ["🕊️"])
        XCTAssertEqual(search.best?.emoji, "🕊️")

        search.type("g")
        XCTAssertEqual(found, ["🕊️"], "until there are new ones")
        XCTAssertNil(search.best, "but it is not what the query means")
        answer(0, "❌")
        XCTAssertEqual(found, ["🕊️"], "an answer to the query before")
        answer(1, "🐶", "🐕")
        XCTAssertEqual(found, ["🐶", "🐕"])
        XCTAssertEqual(search.best?.emoji, "🐶")
    }

    func testAnswer_withNothing() {
        XCTAssertFalse(search.hasFoundNothing, "nothing was looked for")
        search.type("x")
        XCTAssertTrue(search.isLooking)
        XCTAssertFalse(search.hasFoundNothing, "not yet")
        answer(0)
        XCTAssertFalse(search.isLooking)
        XCTAssertEqual(found, [])
        XCTAssertNil(search.best)
        XCTAssertTrue(search.hasFoundNothing)
        search.deleteBackward()
        XCTAssertFalse(search.hasFoundNothing)
    }

    func testSkinTones_areOfferedUntilTheQueryChanges() {
        let hand = FoundEmoji(emoji: "✋", skinTones: ["✋🏻", "✋🏿"])
        search.type("hand")
        searches[0].answer([FoundEmoji(emoji: "👋", skinTones: ["👋🏻"]), hand])
        search.showSkinTones(of: hand)
        XCTAssertEqual(search.toned, hand)
        XCTAssertEqual(search.best, hand, "the first of those offered")
        XCTAssertEqual(found, ["👋", "✋"])

        search.hideSkinTones()
        XCTAssertNil(search.toned)
        XCTAssertEqual(search.best?.emoji, "👋")

        search.showSkinTones(of: hand)
        search.type("s")
        XCTAssertNil(search.toned)
    }

    /// A space says nothing new, so what was found stays found.
    func testSpacesAround_areNoNewQuery() {
        search.type("red")
        answer(0, "🟥")
        search.type(" ")
        XCTAssertEqual(search.query, "red ")
        XCTAssertEqual(search.best?.emoji, "🟥")
        search.type("h")
        XCTAssertEqual(searches.map(\.query), ["red", "red h"])
    }

    func testEmptyQuery_findsNothing() {
        search.deleteBackward()
        search.type(" ")
        XCTAssertEqual(searches.count, 0)
        search.type("a")
        answer(0, "🅰️")
        search.deleteBackward()
        XCTAssertEqual(search.query, " ")
        XCTAssertEqual(found, [])
        XCTAssertFalse(search.isLooking)
        XCTAssertEqual(searches.count, 1)
    }

    func testClose_forgetsTheSearch_andWhatIsStillToCome() {
        search.type("dog")
        search.close()
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(search.query, "")
        XCTAssertTrue(searches[0].work.isCancelled)
        answer(0, "🐶")
        XCTAssertEqual(found, [])
        search.open()
        XCTAssertEqual(found, [])
    }

    func testSwipedWord_standsApart_andGoesBackAsAWhole() {
        search.addSwipedWord("Red")
        search.addSwipedWord("heart")
        XCTAssertEqual(search.query, "red heart")
        search.deleteBackward()
        XCTAssertEqual(search.query, "red")
        search.deleteBackward()
        XCTAssertEqual(search.query, "re", "a letter at a time from then on")

        search.type("d ")
        search.addSwipedWord("heart")
        search.type("s")
        search.deleteBackward()
        XCTAssertEqual(search.query, "red heart", "a letter was typed behind the word")
    }

    func testReplaceEnd() {
        search.type("red heart")
        search.replaceEnd(deleting: 5, inserting: "")
        XCTAssertEqual(search.query, "red ")
        search.replaceEnd(deleting: 0, inserting: "heart")
        XCTAssertEqual(search.query, "red heart")
        search.replaceEnd(deleting: 20, inserting: "")
        XCTAssertEqual(search.query, "")
    }
}
