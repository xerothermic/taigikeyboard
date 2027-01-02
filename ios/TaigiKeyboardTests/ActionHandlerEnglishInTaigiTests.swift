import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

// INVARIANT_ENGLISH_IN_TAIGI (behavioral-invariants.md §70)

/// English Words in Taigi: what Space, a mark, a tap, a swipe and Backspace make of letters that are an English
/// word, with the real engine, the bundled dictionary and the bundled English words. Each key is a main-thread
/// turn of its own. Starts in Tâi-lô with Hanji first and Space Picks First Candidate on, in an empty document.
@MainActor
final class ActionHandlerEnglishInTaigiTests: KeyGestureTestCase {
    private let settings = SharedSettings.shared
    private var restoreCandidateSettings: () -> Void = {}

    override func setUp() async throws {
        let isHanjiFirst = settings.storedIsHanjiFirst
        let candidateDisplayMode = settings.candidateDisplayMode
        let isLiteralRomanCandidateEnabled = settings.isLiteralRomanCandidateEnabled
        restoreCandidateSettings = { [settings] in
            settings.storedIsHanjiFirst = isHanjiFirst
            settings.candidateDisplayMode = candidateDisplayMode
            settings.isLiteralRomanCandidateEnabled = isLiteralRomanCandidateEnabled
        }
        try await super.setUp()
        settings.isEnglishInTaigiEnabled = true
        settings.isSpacePickEnabled = true
        settings.storedIsHanjiFirst = true
        settings.candidateDisplayMode = .sideBySide
        settings.isLiteralRomanCandidateEnabled = false
        read(in: .tl)
    }

    /// Changes to `mode` and has the engine load what it reads the letters with, as the keyboard does after the
    /// change (`refreshKeyTouchesIfNeeded`): of Taigi it holds one input mode at a time.
    private func read(in mode: InputMode) {
        settings.inputMode = mode
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
    }

    override func tearDown() async throws {
        controller.state.keyboardContext.textInputType = .text
        try await super.tearDown()
        restoreCandidateSettings()
    }

    // MARK: - Typing

    private func inOneTurn(_ body: () -> Void) {
        proxy.mergesTurn = true
        body()
        proxy.endTurn()
        handler.hostText.flushDeferredWrite()
    }

    private func write(_ text: String) {
        for character in text {
            inOneTurn { typeOnKeys(String(character)) }
        }
    }

    private func startOver(in mode: InputMode = .tl, with text: String = "") {
        if settings.inputMode != mode {
            read(in: mode)
        }
        proxy.reset()
        proxy.insertText(text)
        handler.clearSpaceMarks()
        handler.composingManager.reset()
        handler.composingManager.bumpGeneration()
        handler.nextWordController.resetAndClearUI()
    }

    /// The document after `text` is typed into an empty one.
    private func document(after text: String, in mode: InputMode = .tl) -> String {
        startOver(in: mode)
        write(text)
        return proxy.fullDocument
    }

    private var strip: [AutocompleteSuggestion] {
        TaigiAutocompleteService.buildContinuousSuggestions(
            from: handler.composingManager.fetchContinuousCandidates(),
        )
    }

    private func englishCell(_ word: String) throws -> AutocompleteSuggestion {
        try XCTUnwrap(
            strip.first { $0.text == word && CandidateCellScript.marker(for: $0) == CandidateCellScript.english },
            "\(word) is not in the strip",
        )
    }

    // MARK: - Space

    /// Letters that no Taigi word takes in, and those far likelier to be English.
    func testSpace_writesTheEnglishWord() {
        for mode in [InputMode.tl, .poj] {
            for word in ["hello", "Hello", "HELLO", "send", "good", "email", "app", "ok", "typing", "mp3"] {
                XCTAssertEqual(document(after: word + " ", in: mode), word + " ")
                XCTAssertFalse(handler.composingManager.isComposing)
            }
            XCTAssertEqual(document(after: "google ", in: mode), "Google ", "a name has its capital")
            XCTAssertEqual(document(after: "iphone ", in: mode), "iPhone ")
        }
    }

    func testSpace_writesTheTaigiWord() {
        XCTAssertEqual(document(after: "taigi "), "台語")
        XCTAssertEqual(document(after: "line "), "恁的", "a Taigi word as well")
    }

    func testSentenceOfBothLanguages_isTypedInOneGo() {
        XCTAssertEqual(document(after: "taigi  typing in English "), "台語 typing in English ")

        settings.storedIsHanjiFirst = false
        XCTAssertEqual(document(after: "taigi typing in English "), "tâi-gí typing in English ")

        settings.isAutoSpaceEnabled = true
        XCTAssertEqual(document(after: "taigi typing in English "), "tâi-gí typing in English ")

        settings.storedIsHanjiFirst = true
        settings.isHanLoAutoSpaceEnabled = true
        XCTAssertEqual(document(after: "taigi typing in English "), "台語 typing in English ")
        XCTAssertEqual(document(after: "typing in taigi "), "typing in 台語")
    }

    /// The space is the one that was pressed: Auto-Space has none of its own there for Hanji to take up.
    func testSpace_staysBetweenTheEnglishWordAndHanji() {
        for (isAutoSpaceEnabled, isHanLoAutoSpaceEnabled) in [(false, false), (true, false), (true, true)] {
            settings.isAutoSpaceEnabled = isAutoSpaceEnabled
            settings.isHanLoAutoSpaceEnabled = isHanLoAutoSpaceEnabled
            XCTAssertEqual(document(after: "check taigi "), "check 台語")
            XCTAssertEqual(document(after: "good- hello "), "good- hello ", "behind a hyphen too")
        }
    }

    /// Letters typed right behind others go on with their word.
    func testLettersBehindLetters_goInAsTyped() {
        for isSpacePickEnabled in [true, false] {
            settings.isSpacePickEnabled = isSpacePickEnabled
            for mode in [InputMode.tl, .poj] {
                startOver(in: mode)
                write("check ")
                tap(.backspace)
                write("ed ")
                XCTAssertEqual(proxy.fullDocument, "checked ", "and not the name Ed")

                startOver(in: mode)
                write("helli ")
                tap(.backspace)
                tap(.backspace)
                write("o ")
                XCTAssertEqual(proxy.fullDocument, "hello ", "and not 奧")
            }
        }
        settings.isSpacePickEnabled = true
        startOver()
        write("hello ")
        tap(.backspace)
        write("gua ")
        XCTAssertEqual(proxy.fullDocument, "hello我", "a Taigi word right behind an English one")
    }

    /// Behind a word picked from the strip the letters go on with that one, and no longer with what is in front of it.
    func testLettersBehindAPick_beginAWord() throws {
        for (front, deletions) in [("helli ", 2), ("check ", 1)] {
            for (letters, written) in [("gua ", "我"), ("google ", "Google ")] {
                startOver()
                write(front)
                (0 ..< deletions).forEach { _ in tap(.backspace) }
                let word = proxy.fullDocument
                write("taigi" + letters.dropLast())
                let cell = try XCTUnwrap(strip.first { $0.additionalInfo["hanji"] == "台語" })
                inOneTurn { handler.handle(cell) }
                XCTAssertEqual(handler.composingManager.rawInput + " ", letters)
                write(" ")
                XCTAssertEqual(proxy.fullDocument, word + "台語" + written)
            }
        }
    }

    /// An English word is what was typed, as Space leaves the letters with that setting off.
    func testSpacePicksOff_writesTheEnglishWordAndLeavesTaigiLetters() {
        settings.isSpacePickEnabled = false
        XCTAssertEqual(document(after: "google "), "Google ")
        XCTAssertEqual(document(after: "good ", in: .poj), "good ", "and not go͘d")
        XCTAssertEqual(document(after: "taigi "), "taigi ")
    }

    func testSettingOff_changesNothing() {
        settings.isEnglishInTaigiEnabled = false
        XCTAssertEqual(document(after: "send "), "細nd")
        XCTAssertTrue(handler.composingManager.isComposing, "the letters left over wait for the next pick")
        XCTAssertFalse(strip.contains { CandidateCellScript.marker(for: $0) != nil })
    }

    /// Where an address goes, and with Return, the letters stay as they were typed.
    func testAddressAndReturn_leaveTheLetters() {
        XCTAssertEqual(document(after: "google\n"), "google")
        controller.state.keyboardContext.textInputType = .url
        XCTAssertEqual(document(after: "google "), "google ")
    }

    /// What is typed to sign in with, and in a field that takes no correction, gets no capitals of its own.
    func testFieldWithoutCorrection_leavesTheLetters() {
        let field = TraitsProxy()
        controller.state.controllerContext.textInputProxy = field
        for (correction, contentType) in [(UITextAutocorrectionType.no, nil), (.default, .username)]
            as [(UITextAutocorrectionType, UITextContentType?)]
        {
            field.autocorrectionType = correction
            field.textContentType = contentType
            for isSpacePickEnabled in [true, false] {
                settings.isSpacePickEnabled = isSpacePickEnabled
                for text in ["paul.smith", "iphone_15", "monday ", "github/"] {
                    field.reset()
                    startOver()
                    typeOnKeys(text)
                    handler.hostText.flushDeferredWrite()
                    XCTAssertEqual(field.fullDocument, text)
                }
            }
        }
    }

    // MARK: - Marks

    func testMark_writesTheEnglishWordInFrontOfItself() {
        for isSpacePickEnabled in [true, false] {
            settings.isSpacePickEnabled = isSpacePickEnabled
            XCTAssertEqual(document(after: "google,"), "Google,")
            XCTAssertEqual(document(after: "good,", in: .poj), "good,")
            XCTAssertEqual(document(after: "google@"), "google@", "part of an address")
        }
        settings.isAutoSpaceEnabled = true
        XCTAssertEqual(document(after: "google,"), "Google, ")
        for text in ["\"hello\"", "“hello”", "hello/", "q&a", "rock&roll", "hello+", "#hello#", "send‧"] {
            XCTAssertEqual(document(after: text), text, "no space in front of the mark")
        }
    }

    func testGridMark_takesThePlaceOfTheWordsOwnSpace() {
        for isAutoSpaceEnabled in [false, true] {
            settings.isAutoSpaceEnabled = isAutoSpaceEnabled
            for (mark, written) in [(",", isAutoSpaceEnabled ? "no, " : "no,"), ("，", "no，")] {
                startOver()
                write("no")
                let cell = strip[0]
                XCTAssertEqual(CandidateCellScript.marker(for: cell), CandidateCellScript.english)
                inOneTurn { handler.insertGridMark(mark, committing: cell) }
                XCTAssertEqual(proxy.fullDocument, written)
            }
        }
    }

    func testApostrophe_goesOnWithAnEnglishWord() {
        for mode in [InputMode.tl, .poj] {
            XCTAssertEqual(document(after: "it's ", in: mode), "it's ")
            XCTAssertEqual(document(after: "don't ", in: mode), "don't ")
            XCTAssertEqual(document(after: "isn't ", in: mode), "isn't ")
            XCTAssertEqual(document(after: "i'm ", in: mode), "I'm ")
            XCTAssertEqual(document(after: "9 o'clock ", in: mode), "9 o'clock ")
            XCTAssertEqual(document(after: "c'mon ", in: mode), "c'mon ")
            XCTAssertEqual(document(after: "don’t ", in: mode), "don’t ", "the curly one stays")
        }
        XCTAssertEqual(document(after: "gua'"), "我'", "a mark behind a Taigi word")
        XCTAssertFalse(handler.composingManager.isComposing)
        settings.isEnglishInTaigiEnabled = false
        XCTAssertEqual(document(after: "it'"), "一'")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    // MARK: - A tap on the cell

    func testTap_writesTheEnglishWordWithASpaceOfItsOwn() throws {
        func tapLine(with text: String = "") throws {
            startOver(with: text)
            write("line")
            let cell = try englishCell("line")
            inOneTurn { handler.handle(cell) }
        }
        try tapLine()
        XCTAssertEqual(proxy.fullDocument, "line ")
        XCTAssertFalse(handler.composingManager.isComposing)
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "line ", "Space takes the keyboard's own space up")
        write("taigi ")
        XCTAssertEqual(proxy.fullDocument, "line 台語")

        try tapLine()
        inOneTurn { tap(.character(",")) }
        XCTAssertEqual(proxy.fullDocument, "line, ", "a mark takes the place of that space")

        settings.isAutoSpaceEnabled = true
        try tapLine()
        XCTAssertEqual(proxy.fullDocument, "line ", "one space, whoever writes it")
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "line ")
    }

    /// As in the English input mode.
    func testTap_whereTheLineGoesOn_writesNoSpace() throws {
        for (text, written) in [("()", "(line)"), ("( app)", "(line app)"), ("(\n)", "(line \n)")] {
            startOver(with: text)
            for _ in text.dropFirst() {
                proxy.adjustTextPosition(byCharacterOffset: -1)
            }
            write("line")
            let cell = try englishCell("line")
            inOneTurn { handler.handle(cell) }
            XCTAssertEqual(proxy.fullDocument, written)
        }
    }

    // MARK: - The word before

    /// trace: `in` is 𪜶 in Taigi, and after an English word the likelier of the two languages is English.
    func testLettersOfBothLanguages_followTheEnglishWordBeforeThem() {
        func isEnglishFirst(after text: String) -> Bool {
            startOver()
            write(text + "in")
            return strip.first.map { CandidateCellScript.marker(for: $0) } == CandidateCellScript.english
        }
        XCTAssertFalse(isEnglishFirst(after: ""))
        XCTAssertTrue(isEnglishFirst(after: "typing "))
        XCTAssertFalse(isEnglishFirst(after: "typing, "), "another clause")
        XCTAssertFalse(isEnglishFirst(after: "typing taigi "))
    }

    /// The host may show the text before the commit for a moment: the word is known all the same.
    func testWordBefore_isKnownBeforeTheHostReportsIt() {
        startOver()
        write("typing")
        proxy.mergesTurn = true
        typeOnKeys(" ")
        typeOnKeys("in")
        let first = strip.first.flatMap { CandidateCellScript.marker(for: $0) }
        proxy.endTurn()
        XCTAssertEqual(first, CandidateCellScript.english)
    }

    // MARK: - Slips

    /// trace: no Taigi word takes in `hwllo`, and a finger 15 pt right of the middle of W is 4.65 pt from E.
    func testSlip_isCorrectedWithAutoCorrectionOn() {
        func documentAfterSlip() -> String {
            startOver()
            write("h")
            inOneTurn { typeOnKeys("w", right: 15) }
            write("llo ")
            return proxy.fullDocument
        }
        settings.isEnglishAutocorrectEnabled = true
        XCTAssertEqual(documentAfterSlip(), "hello ")
        settings.isEnglishAutocorrectEnabled = false
        XCTAssertEqual(documentAfterSlip(), "hwllo ")
    }

    // MARK: - Backspace

    func testBackspace_behindTheWord_deletesCharacters() {
        XCTAssertEqual(document(after: "hello "), "hello ")
        inOneTurn { tap(.backspace) }
        XCTAssertEqual(proxy.fullDocument, "hello")
        inOneTurn { tap(.backspace) }
        XCTAssertEqual(proxy.fullDocument, "hell")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// A letter taken back takes its touch with it, and the word is read anew.
    func testBackspace_whileComposing_readsTheLettersThatAreLeft() throws {
        startOver()
        write("taigix")
        inOneTurn { tap(.backspace) }
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語")
    }

    // MARK: - Swipes

    /// Writes a swipe that may mean `english` or `taigi`, the likeliest first of whichever is given first.
    private func swipe(_ english: String, or taigi: String...) {
        write(swiped: [RustEngineBridge.TouchReading(word: english, probability: 0.6, isEnglish: true)]
            + taigi.map { RustEngineBridge.TouchReading(word: $0, probability: 0.2) })
    }

    private func swipeTaigi(_ word: String) {
        write(swiped: [RustEngineBridge.TouchReading(word: word, probability: 0.9)])
    }

    private func write(swiped readings: [RustEngineBridge.TouchReading]) {
        inOneTurn { handler.writeSwipedWords(readings) }
    }

    private var rawInput: String {
        handler.composingManager.rawInput
    }

    func testSwipe_composesTheEnglishWordAndSpaceWritesIt() {
        for mode in [InputMode.tl, .poj] {
            startOver(in: mode)
            swipe("good")
            XCTAssertEqual(rawInput, "good")
            write(" ")
            XCTAssertEqual(proxy.fullDocument, "good ")
            XCTAssertFalse(handler.composingManager.isComposing)
        }
        startOver()
        controller.state.keyboardContext.keyboardCase = .uppercased
        swipe("typing")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "Typing ")
    }

    /// Also behind a word that was picked in front of it.
    /// trace (`dictionary.bin`): 恁 is the cheapest word of `lin`.
    func testSwipe_listsTheTaigiWordsItMayMeanBesides() throws {
        for (letters, written) in [("", ""), ("taigi", "台語")] {
            startOver()
            write(letters)
            swipe("line", or: "lin")
            XCTAssertEqual(try strip.firstIndex(of: englishCell("line")), 0)
            let taigi = try XCTUnwrap(strip.first { $0.additionalInfo["pendingRaw"] == "lin" })
            XCTAssertEqual(taigi.additionalInfo["displayText"], "恁")
            inOneTurn { handler.handle(taigi) }
            XCTAssertEqual(proxy.fullDocument, written + "恁")
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    func testSwipes_ofBothLanguages_areOneSentence() {
        startOver()
        write("taigi")
        swipe("typing")
        XCTAssertEqual(rawInput, "typing", "台語 is picked, as by Space")
        swipe("in")
        XCTAssertEqual(rawInput, "in")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語typing in ", "the space between the scripts is Han-Lo spacing's")

        settings.isAutoSpaceEnabled = true
        settings.isHanLoAutoSpaceEnabled = true
        startOver()
        swipeTaigi("taigi")
        swipe("typing")
        swipe("in")
        swipeTaigi("taigi")
        XCTAssertEqual(rawInput, "taigi")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語 typing in 台語")
    }

    /// Taigi words wait together, for the candidates read them together.
    func testSwipe_ofTaigi_leavesTaigiLettersWaiting() {
        startOver()
        write("gua")
        swipeTaigi("beh")
        XCTAssertEqual(rawInput, "gua beh")
        write("tsiah")
        XCTAssertEqual(rawInput, "gua beh tsiah")
    }

    /// Nothing is picked for the user with that setting off but an English word.
    func testSwipe_withSpacePicksOff_leavesTaigiLettersWaiting() {
        settings.isSpacePickEnabled = false
        startOver()
        write("taigi")
        swipe("typing")
        XCTAssertEqual(rawInput, "taigi typing")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "taigi typing ")

        startOver()
        swipe("typing")
        swipeTaigi("taigi")
        XCTAssertEqual(rawInput, "taigi")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "typing taigi ")
    }

    func testLettersBehindASwipedEnglishWord_beginTheNextOne() {
        startOver()
        swipe("typing")
        write("in ")
        XCTAssertEqual(proxy.fullDocument, "typing in ")

        startOver()
        swipe("it")
        write("'s ")
        XCTAssertEqual(proxy.fullDocument, "it's ")

        startOver()
        swipe("check")
        write("-")
        swipe("in")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "check-in ")
    }

    func testBackspace_takesTheSwipedEnglishWordBack() {
        startOver()
        write("taigi")
        swipe("typing")
        inOneTurn { tap(.backspace) }
        XCTAssertEqual(rawInput, "")
        XCTAssertEqual(proxy.fullDocument, "台語")
        inOneTurn { tap(.backspace) }
        XCTAssertEqual(rawInput, "taigi", "the pick goes back as well")

        startOver()
        write("taigi")
        swipe("typing")
        inOneTurn { tap(.backspace) }
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語 ")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// What the engine is told of the word before the swipe: the composition it has itself.
    func testSwipeQuestion_tellsTheEnglishWordBefore() {
        func wordBefore() -> String {
            handler.swipeQuestion(about: DrawnSwipe.path("in")).previousWord
        }
        startOver()
        XCTAssertEqual(wordBefore(), "")
        write("typing")
        XCTAssertEqual(wordBefore(), "typing", "it is picked before the swiped one goes behind it")
        write(" ")
        XCTAssertEqual(wordBefore(), "typing")
        write(",")
        XCTAssertEqual(wordBefore(), "")
        XCTAssertEqual(document(after: "taigi"), "taigi")
        XCTAssertEqual(wordBefore(), "")

        settings.isEnglishInTaigiEnabled = false
        startOver()
        write("typing")
        XCTAssertEqual(wordBefore(), "")
    }

    func testSwipePreview_showsAnEnglishWordAsItIsWritten() {
        let isDoubleTapOOEnabled = settings.isDoubleTapOOEnabled
        defer { settings.isDoubleTapOOEnabled = isDoubleTapOOEnabled }
        settings.isDoubleTapOOEnabled = true
        startOver(in: .poj)
        let english = RustEngineBridge.TouchReading(word: "good", probability: 1, isEnglish: true)
        XCTAssertEqual(handler.shownSwipeWord(english, isFirst: true), "good")
        XCTAssertEqual(handler.shownSwipeWord(RustEngineBridge.TouchReading(word: "goo", probability: 1), isFirst: true), "go\u{0358}")
    }

    // MARK: - Next words

    func testEnglishWord_bringsNoTaigiNextWords() async throws {
        XCTAssertEqual(document(after: "taigi "), "台語")
        for _ in 0 ..< 200 where !handler.nextWordController.isShowing {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(handler.nextWordController.isShowing)
        write(" hello ")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(handler.nextWordController.isShowing)
    }
}
