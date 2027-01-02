import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// English typed key by key on an iPhone's letter page and read with what the app bundles: what the strip
/// offers, and what Space, marks, Return and Backspace do to the word before the caret.
@MainActor
final class EnglishTypingTests: KeyGestureTestCase {
    private var service: EnglishAutocompleteService!

    override func setUp() async throws {
        try await super.setUp()
        let settings = StubEngineSettings(inputMode: .english)
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        SharedSettings.shared.isEnglishAutocorrectEnabled = true
        SharedSettings.shared.isSpacePickEnabled = true
        startEnglish()
        // The keyboard makes a service of its own a moment after the input mode changed.
        try await Task.sleep(nanoseconds: 20_000_000)
        service = EnglishAutocompleteService(settings: StubEngineSettingsProvider(settings))
        service.typing = handler
        service.swipeAlternatives = handler.swipeAlternatives
        handler.englishService = service
    }

    override func tearDown() async throws {
        service.setUserLexicon(.empty)
        controller.state.keyboardContext.textInputType = .text
        service = nil
        try await super.tearDown()
    }

    /// Types `text` with the finger in the middle of each letter key, or `offset` points right of it, and
    /// with Shift before each capital.
    private func typeOnKeys(_ text: String, right offset: CGFloat = 0) {
        for character in text {
            if character.isUppercase {
                controller.state.keyboardContext.keyboardCase = .uppercased
            }
            if let key = DrawnSwipe.qwerty.first(where: { $0.letter == character.lowercased() }) {
                let center = DrawnSwipe.center(of: Character(key.letter))
                let point = CGPoint(x: center.x + offset, y: center.y)
                handler.typedTouches.fingerCameDown(on: key, at: point, of: DrawnSwipe.qwerty)
            }
            tap(action(for: character))
        }
    }

    private func action(for character: Character) -> KeyboardAction {
        switch character {
        case " ": .space
        case "\n": .primary(.return)
        default: .character(String(character))
        }
    }

    /// The document after `text` is typed into an empty field.
    private func document(after text: String) -> String {
        startEnglish()
        typeOnKeys(text)
        return proxy.fullDocument
    }

    private func strip() async throws -> [AutocompleteSuggestion] {
        let text = proxy.documentContextBeforeInput ?? ""
        return try await service.autocomplete(text: text, in: Locale(identifier: "en")).suggestions
    }

    private func titles() async throws -> [String] {
        try await strip().map(\.title)
    }

    private func highlighted() async throws -> [String] {
        try await strip().filter { EnglishStrip.role(of: $0) == .chosen }.map(\.text)
    }

    // MARK: - Space

    /// A word need not be spelled out: Space writes the one the strip highlights.
    func testSpace_finishesAWord() async throws {
        typeOnKeys("see you tomor")
        let strip = try await strip()
        XCTAssertEqual(strip.prefix(2).map(\.title), ["\u{201C}tomor\u{201D}", "tomorrow"])
        XCTAssertEqual(strip.prefix(2).map { EnglishStrip.role(of: $0) }, [.typed, .chosen])
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "see you tomorrow ")
        typeOnKeys("bye")
        XCTAssertEqual(proxy.fullDocument, "see you tomorrow bye")
    }

    func testSpace_correctsAWord() async throws {
        typeOnKeys("say teh")
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, ["the"])
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "say the ")
    }

    /// The written word follows the capitals of the typed letters.
    func testSpace_keepsTheCase() {
        XCTAssertEqual(document(after: "Tomor "), "Tomorrow ")
        XCTAssertEqual(document(after: "TEH "), "THE ")
        XCTAssertEqual(document(after: "Ipho "), "iPhone ", "a word with a capital further on gets none in front")
    }

    /// A word is never gone on with as it stands, nor are letters that could begin many.
    func testSpace_leavesAWordAsItStands() async throws {
        for text in ["to", "the", "can", "good", "t", "sh"] {
            XCTAssertEqual(document(after: text + " "), text + " ")
        }
        startEnglish()
        typeOnKeys("good")
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, [])
    }

    /// Each of the two settings covers its own.
    func testSpace_withOneOfTheSettingsOff() async throws {
        SharedSettings.shared.isSpacePickEnabled = false
        XCTAssertEqual(document(after: "tomor "), "tomor ")
        XCTAssertEqual(document(after: "teh "), "the ")

        SharedSettings.shared.isSpacePickEnabled = true
        SharedSettings.shared.isEnglishAutocorrectEnabled = false
        XCTAssertEqual(document(after: "tomor "), "tomorrow ")
        XCTAssertEqual(document(after: "teh "), "teh ")

        SharedSettings.shared.isSpacePickEnabled = false
        XCTAssertEqual(document(after: "tomor "), "tomor ")
        startEnglish()
        typeOnKeys("tomor")
        let strip = try await strip()
        XCTAssertEqual(strip.first?.text, "tomorrow", "still offered, to be tapped")
        XCTAssertEqual(strip.compactMap { EnglishStrip.role(of: $0) }, [])
    }

    /// The caret was put behind a word that stood there, or a pick wrote it: it is meant as it is.
    func testSpace_leavesAWordThatWasNotJustTyped() async throws {
        startEnglish(with: "say teh")
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, [])
        tap(.space)
        XCTAssertEqual(proxy.fullDocument, "say teh ")
    }

    /// An accent takes a long press, so a word with one is meant as it is, `cafe` or not.
    func testSpace_leavesAWordWithAnAccent() async throws {
        typeOnKeys("my caf")
        let key = KeyboardAction.character("e")
        press(key)
        longPress(key)
        lift(key, picking: .character("é"))
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, [])
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "my café ")
    }

    /// Inside a word the caret ends none.
    func testSpace_leavesTheLettersInsideAWord() {
        startEnglish(with: "rrow")
        for _ in "rrow" {
            proxy.adjustTextPosition(byCharacterOffset: -1)
        }
        typeOnKeys("tomor ")
        XCTAssertEqual(proxy.fullDocument, "tomor rrow")
    }

    // MARK: - Where the fingers came down

    /// `gome`, its first letter hit on the side of `h` or on the side of `f`.
    func testStrip_theTouchesCount() throws {
        func probabilityOfHome(firstLetterRight offset: CGFloat) -> Double {
            startEnglish()
            typeOnKeys("g", right: offset)
            typeOnKeys("ome")
            let word = handler.typedTouches.word("gome")
            XCTAssertEqual(word.points.compactMap(\.self).count, 4)
            let readings = RustEngineBridge.readTaps(
                word,
                previousWord: "",
                isFinished: false,
                mayFinish: false,
                knownAs: nil,
                limit: 8,
                settings: StubEngineSettings(inputMode: .english),
            )
            return readings.words.first { $0.word == "home" }?.probability ?? 0
        }
        XCTAssertGreaterThan(probabilityOfHome(firstLetterRight: 17), 0.5)
        XCTAssertLessThan(probabilityOfHome(firstLetterRight: -17), 0.5)
    }

    /// The word before counts as well.
    func testSpace_theWordBeforeCounts() {
        XCTAssertEqual(document(after: "happy birthd "), "happy birthday ")
    }

    // MARK: - Marks, Return and picks

    func testMarks_writeTheHighlightedWordToo() {
        for mark in [",", ".", "!", "?", ")", ":"] {
            XCTAssertEqual(document(after: "tomor" + mark), "tomorrow" + mark)
            XCTAssertEqual(document(after: "teh" + mark), "the" + mark)
        }
    }

    /// An emoji or a symbol ends the word as well.
    func testEmoji_writesTheHighlightedWordToo() {
        typeOnKeys("tomor")
        handler.insertExternalText("😀")
        XCTAssertEqual(proxy.fullDocument, "tomorrow😀")
    }

    /// What goes on with an address or a word ends none.
    func testMarks_thatEndNoWord() {
        for text in ["tomor-", "tomor'", "tomor@", "tomor/", "tomor_", "tomor1", "tomor("] {
            XCTAssertEqual(document(after: text), text)
        }
        XCTAssertEqual(document(after: "me@tomor "), "me@tomor ")
        XCTAssertEqual(document(after: "www.tomor "), "www.tomor ")
    }

    /// `i` is a word in front of any mark, but behind `i.` a letter shows that it was none.
    func testMarks_afterALoneI() {
        for mark in [" ", ",", ".", "?", "!", "\n"] {
            XCTAssertEqual(document(after: "so do i" + mark), "so do I" + mark)
        }
        XCTAssertEqual(document(after: "milk, i.e."), "milk, i.e.")
        XCTAssertEqual(document(after: "milk, i.e., i "), "milk, i.e., I ", "the next one is a word again")
    }

    /// A web search may be an address, but one with a space in it is none.
    func testMarks_inTheFieldOfAWebSearch() {
        controller.state.keyboardContext.textInputType = .webSearch
        XCTAssertEqual(document(after: "tomor."), "tomor.")
        XCTAssertEqual(document(after: "tomor "), "tomorrow ")
    }

    /// Return may send the message: it corrects, and writes no more than was typed.
    func testReturn_correctsAndFinishesNothing() async throws {
        XCTAssertEqual(document(after: "teh\n"), "the\n")
        let roles = try await strip().compactMap { EnglishStrip.role(of: $0) }
        XCTAssertEqual(roles, [])
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "the", "nothing is taken back")

        XCTAssertEqual(document(after: "tomor\n"), "tomor\n")
    }

    /// The swipe writes the space that ends the typed word, and its Backspace takes back the swipe alone.
    func testSwipe_endsTheTypedWord() {
        typeOnKeys("see you tomor")
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "morning", probability: 1)])
        XCTAssertEqual(proxy.fullDocument, "see you tomorrow morning ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "see you tomorrow")
    }

    // MARK: - Taking it back

    /// A word finished too soon goes back to its letters, to type on from, and is then left alone.
    func testBackspace_takesAFinishedWordBackToItsLetters() {
        typeOnKeys("tomor ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "tomor")
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "tomor ")
        typeOnKeys("Tomor ")
        XCTAssertEqual(proxy.fullDocument, "tomor Tomor ")
    }

    /// A corrected word comes back as it was typed, with what ended it.
    func testBackspace_takesACorrectionBack() {
        for (typed, ending) in [("teh", " "), ("thw", ",")] {
            XCTAssertEqual(document(after: typed + ending), "the" + ending)
            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, typed + ending)
            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, typed)
            tap(.space)
            XCTAssertEqual(proxy.fullDocument, typed + " ", "left alone from then on")
        }
    }

    /// Only the key right after the word takes it back.
    func testBackspace_laterDeletesALetter() {
        typeOnKeys("teh a")
        tap(.backspace)
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "the")
    }

    /// The quoted letters before Space: a tap keeps them, and they are left alone from then on.
    func testQuotedLetters_keepTheWord() async throws {
        typeOnKeys("tomor")
        let strip = try await strip()
        try handler.handle(XCTUnwrap(strip.first))
        XCTAssertEqual(proxy.fullDocument, "tomor ")
        typeOnKeys("tomor")
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, [])
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "tomor tomor ")
    }

    /// The quoted letters after Space: a tap brings them back behind their space.
    func testQuotedLetters_bringTheWordBack() async throws {
        typeOnKeys("tomor ")
        let strip = try await strip()
        XCTAssertEqual(strip.first?.title, "\u{201C}tomor\u{201D}")
        XCTAssertEqual(strip.first.flatMap { EnglishStrip.role(of: $0) }, .replaced)
        try handler.handle(XCTUnwrap(strip.first))
        XCTAssertEqual(proxy.fullDocument, "tomor ")
        typeOnKeys("x")
        XCTAssertEqual(proxy.fullDocument, "tomor x")
    }

    /// Beside them stand the words likely to follow the one that was written.
    func testNextWords_followTheWrittenWord() async throws {
        service.isNextWordEnabled = { true }
        typeOnKeys("happy birthd ")
        let titles = try await titles()
        XCTAssertEqual(titles.first, "\u{201C}birthd\u{201D}")
        XCTAssertEqual(
            Array(titles.dropFirst()),
            EnglishNextWords.bundled.next(after: "birthday", limit: 2),
        )
    }

    // MARK: - A tap on a word

    func testPick_writesOverTheTypedLetters() async throws {
        typeOnKeys("say tomor")
        let strip = try await strip()
        let other = try XCTUnwrap(strip.first { EnglishStrip.role(of: $0) == nil })
        handler.handle(other)
        XCTAssertEqual(proxy.fullDocument, "say \(other.text) ")
    }

    /// A word just finished is offered others when it is none.
    func testStrip_ofAFinishedWord() async throws {
        SharedSettings.shared.isEnglishAutocorrectEnabled = false
        typeOnKeys("teh ")
        let titles = try await titles()
        XCTAssertEqual(titles.first, "the")
        typeOnKeys("good ")
        let after = try await strip()
        XCTAssertEqual(after, [], "`good` is a word, and the next words are off")
    }

    // MARK: - The user's own words

    func testTextReplacement_isWrittenBySpaceAsItReads() async throws {
        service.setUserLexicon(.init(entries: [.init(userInput: "omw", documentText: "On my way!")]))
        typeOnKeys("omw")
        let highlighted = try await highlighted()
        XCTAssertEqual(highlighted, ["On my way!"])
        typeOnKeys(" ")
        XCTAssertEqual(proxy.fullDocument, "On my way! ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "omw ")
    }

    /// A name of the user's contacts is a word: written with its capital, and not corrected.
    func testNames_areWords() {
        XCTAssertNotEqual(document(after: "wozkal "), "Wozkal ")
        service.setUserLexicon(.init(entries: [.init(userInput: "Wozkal", documentText: "Wozkal")]))
        XCTAssertEqual(document(after: "wozkal "), "Wozkal ")
    }
}
