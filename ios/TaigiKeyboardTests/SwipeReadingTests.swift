import Foundation
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Swipes drawn on an iPhone's letter page, read by the engine with what the app bundles: the
/// network, the English word data and the dictionary.
@MainActor
final class SwipeReadingTests: KeyGestureTestCase {
    private func prepare(_ inputMode: InputMode) throws {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: inputMode)))
    }

    private func read(
        _ letters: String,
        in inputMode: InputMode,
        on keys: [SwipePath.Key] = DrawnSwipe.qwerty,
        after previousWord: String = "",
        takenBack: [String] = [],
        limit: Int = 5,
    ) -> [RustEngineBridge.TouchReading] {
        RustEngineBridge.readSwipe(
            RustEngineBridge.SwipeQuestion(
                path: DrawnSwipe.path(letters, on: keys),
                previousWord: previousWord,
                composition: "",
                takenBack: takenBack,
                limit: limit,
                config: RustEngineBridge.continuousAppConfig(StubEngineSettings(inputMode: inputMode)),
                generation: handler.composingManager.currentGeneration,
            ),
            // A word committed by another test is not the one before.
            nowMs: Int64(Date(timeIntervalSinceNow: 86400).timeIntervalSince1970 * 1000),
        )
    }

    private func swipe(_ letters: String) {
        handler.writeSwipe(DrawnSwipe.path(letters))
    }

    // MARK: - Which word

    func testEnglish_readsWordsAsTheyAreWritten() throws {
        try prepare(.english)
        let drawn = [
            "hello": "hello", "world": "world", "keyboard": "keyboard", "typing": "typing", "the": "the",
            "to": "to", "dont": "don't", "monday": "Monday",
        ]
        for (letters, word) in drawn {
            XCTAssertEqual(read(letters, in: .english).first?.word, word, letters)
        }
    }

    func testEnglish_likeliestFirstAndNoMoreThanAskedFor() throws {
        try prepare(.english)
        let readings = read("hello", in: .english)
        XCTAssertTrue((2 ... 5).contains(readings.count), "\(readings)")
        XCTAssertEqual(read("hello", in: .english, limit: 1), Array(readings.prefix(1)))
        XCTAssertEqual(readings.map(\.probability), readings.map(\.probability).sorted(by: >))
        XCTAssertLessThanOrEqual(readings.map(\.probability).reduce(0, +), 1.001)
        XCTAssertGreaterThan(readings[0].probability, 0.5)
    }

    /// `god` and `good` are drawn alike, and so are `of` and `off`.
    func testEnglish_theWordBeforeDecidesBetweenWordsDrawnAlike() throws {
        try prepare(.english)
        XCTAssertEqual(read("god", in: .english).first?.word, "good")
        XCTAssertEqual(read("good", in: .english, after: "thank").first?.word, "god")
        XCTAssertEqual(read("of", in: .english).first?.word, "of")
        XCTAssertEqual(read("of", in: .english, after: "turn").first?.word, "off")
    }

    func testEnglish_aWordTakenBackGivesWayToTheNext() throws {
        try prepare(.english)
        let readings = read("hello", in: .english).map(\.word)
        let next = try XCTUnwrap(readings.dropFirst().first)
        XCTAssertEqual(read("hello", in: .english, takenBack: ["hello"]).first?.word, next)
    }

    func testTaigi_readsTheDictionarysWordsInTheSpellingOfTheMode() throws {
        try prepare(.tl)
        for letters in ["taigi", "taiuan", "tsiah", "png", "gua", "lang"] {
            XCTAssertEqual(read(letters, in: .tl).first?.word, letters)
        }
        try prepare(.poj)
        for letters in ["taigi", "taioan", "chiah", "png", "goa", "lang"] {
            XCTAssertEqual(read(letters, in: .poj).first?.word, letters)
        }
    }

    func testPOJ_theODotKeyWritesOo() throws {
        try prepare(.poj)
        XCTAssertEqual(read("ho\u{0358}", in: .poj, on: DrawnSwipe.qwertyPOJ).first?.word, "hoo")
    }

    // MARK: - From the finger to the text

    func testEnglish_writesASentence() throws {
        try prepare(.english)
        startEnglish()
        for word in ["hello", "the", "world"] {
            swipe(word)
        }
        XCTAssertEqual(proxy.fullDocument, "hello the world ")
    }

    func testEnglish_drawnAgainAfterBackspaceWritesAnotherWord() throws {
        try prepare(.english)
        startEnglish()
        swipe("hello")
        XCTAssertEqual(proxy.fullDocument, "hello ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "")
        swipe("hello")
        XCTAssertFalse(proxy.fullDocument.isEmpty)
        XCTAssertNotEqual(proxy.fullDocument, "hello ")
    }

    /// `hó` and `hōo` are drawn alike; after `tsin` the first is meant.
    func testTaigi_theWordBeforeItInThePreeditCounts() throws {
        try prepare(.tl)
        XCTAssertEqual(read("ho", in: .tl).first?.word, "hoo")
        type("tsin")
        swipe("ho")
        XCTAssertEqual(handler.composingManager.rawInput, "tsin ho")
    }

    // INVARIANT_ENGLISH_IN_TAIGI (behavioral-invariants.md §70)
    /// English Words in Taigi: the words of both languages, each in its own spelling.
    func testTaigi_readsEnglishWordsAmongThem() throws {
        func words(_ letters: String, isEnglishInTaigiEnabled: Bool) throws -> [RustEngineBridge.TouchReading] {
            let settings = StubEngineSettings(inputMode: .tl, isEnglishInTaigiEnabled: isEnglishInTaigiEnabled)
            XCTAssertTrue(TouchReadingData.loadNow(for: settings))
            let question = RustEngineBridge.SwipeQuestion(
                path: DrawnSwipe.path(letters),
                previousWord: "",
                composition: "",
                takenBack: [],
                limit: 5,
                config: RustEngineBridge.continuousAppConfig(settings),
                generation: handler.composingManager.currentGeneration,
            )
            return RustEngineBridge.readSwipe(question, nowMs: 0)
        }
        let friday = try words("friday", isEnglishInTaigiEnabled: true)
        XCTAssertEqual(friday.first?.word, "Friday")
        XCTAssertEqual(friday.first?.isEnglish, true)
        let taigi = try words("taigi", isEnglishInTaigiEnabled: true)
        XCTAssertEqual(taigi.first?.word, "taigi")
        XCTAssertEqual(taigi.first?.isEnglish, false)
        XCTAssertFalse(try words("friday", isEnglishInTaigiEnabled: false).contains(where: \.isEnglish))
    }

    /// The words stay apart in the pre-edit (`behavioral-invariants.md` §67).
    func testTaigi_writesASentence() throws {
        try prepare(.tl)
        for word in ["gua", "beh", "tsiah", "png"] {
            swipe(word)
        }
        XCTAssertEqual(handler.composingManager.rawInput, "gua beh tsiah png")
        XCTAssertEqual(proxy.fullDocument, "gua beh tsiah png")
    }
}
