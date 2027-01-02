import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

// INVARIANT_KEYS_HIT_BESIDE (behavioral-invariants.md §71)

/// Auto-Correction (Taigi): what Space, a mark, Return, a tap and a swipe make of letters whose keys were hit beside
/// the ones meant, with the real engine and the bundled dictionary. Each key is a main-thread turn of its own. Starts
/// in Tâi-lô with Hanji first and Space Picks First Candidate on, in an empty document.
@MainActor
final class ActionHandlerTaigiAutocorrectTests: KeyGestureTestCase {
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
        settings.isTaigiAutocorrectEnabled = true
        settings.isSpacePickEnabled = true
        settings.storedIsHanjiFirst = true
        settings.candidateDisplayMode = .sideBySide
        settings.isLiteralRomanCandidateEnabled = false
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
    }

    override func tearDown() async throws {
        controller.state.keyboardContext.textInputType = .text
        try await super.tearDown()
        restoreCandidateSettings()
    }

    // MARK: - Typing

    /// A finger this many points right of the middle of R is almost on the line between it and T, whose middle is
    /// 39.3 pt away.
    private let nearT: CGFloat = 17.7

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

    /// Types `taigi` with the finger beside the T: the letters are `raigi`.
    private func writeTaigiBesideT() {
        inOneTurn { typeOnKeys("r", right: nearT) }
        write("aigi")
    }

    private func startOver() {
        proxy.reset()
        handler.clearSpaceMarks()
        handler.composingManager.reset()
        handler.composingManager.bumpGeneration()
        handler.nextWordController.resetAndClearUI()
    }

    /// The document after the slip and `text` are typed into an empty one.
    private func documentAfterSlip(and text: String) -> String {
        startOver()
        writeTaigiBesideT()
        write(text)
        return proxy.fullDocument
    }

    private func document(after text: String) -> String {
        startOver()
        write(text)
        return proxy.fullDocument
    }

    private var rawInput: String {
        handler.composingManager.rawInput
    }

    private var strip: [AutocompleteSuggestion] {
        TaigiAutocompleteService.buildContinuousSuggestions(
            from: handler.composingManager.fetchContinuousCandidates(),
        )
    }

    private func swipeTaigi(_ word: String, isEnglish: Bool = false) {
        inOneTurn {
            handler.writeSwipedWords([RustEngineBridge.TouchReading(word: word, probability: 0.9, isEnglish: isEnglish)])
        }
    }

    // MARK: - Space, marks and Return

    func testSpace_writesWhatWasMeant() {
        for mode in [InputMode.tl, .poj] {
            settings.inputMode = mode
            XCTAssertTrue(TouchReadingData.loadNow(for: settings))
            startOver()
            writeTaigiBesideT()
            XCTAssertEqual(rawInput, "raigi", "the letters stay as typed until then")
            XCTAssertEqual(strip.first?.additionalInfo["hanji"], "台語", "\(mode)")
            write(" ")
            XCTAssertEqual(proxy.fullDocument, "台語", "\(mode)")
            XCTAssertFalse(handler.composingManager.isComposing)
        }
        settings.inputMode = .tl
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        settings.storedIsHanjiFirst = false
        XCTAssertEqual(documentAfterSlip(and: " "), "tâi-gí ")
    }

    func testMark_writesWhatWasMeantInFrontOfItself() {
        XCTAssertEqual(documentAfterSlip(and: ","), "台語,")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    func testReturn_writesTheLettersAsTyped() {
        for isSpacePickEnabled in [true, false] {
            settings.isSpacePickEnabled = isSpacePickEnabled
            XCTAssertEqual(documentAfterSlip(and: "\n"), "raigi")
        }
    }

    /// Whoever hits the keys in their middle gets what they typed, and so does everybody with the setting off.
    func testLettersHitInTheMiddle_areReadAsTyped() {
        let texts = ["taigi ", "raigi ", "gua ", "tsit "]
        let read = texts.map(document(after:))
        let slip = documentAfterSlip(and: " ")
        settings.isTaigiAutocorrectEnabled = false
        XCTAssertEqual(texts.map(document(after:)), read)
        XCTAssertEqual(read.first, "台語")
        XCTAssertEqual(slip, "台語")
        XCTAssertEqual(documentAfterSlip(and: " "), read[1])
        XCTAssertNotEqual(read[1], "台語")
    }

    /// `john` has no candidate, and 講 is not that much likelier to have been meant: the letters stay in front of it.
    func testLettersWithoutACandidate_areWrittenAsTyped() {
        for hasEnglish in [false, true] {
            settings.isEnglishInTaigiEnabled = hasEnglish
            XCTAssertTrue(TouchReadingData.loadNow(for: settings))
            for isSpacePickEnabled in [true, false] {
                settings.isSpacePickEnabled = isSpacePickEnabled
                startOver()
                write("jo")
                inOneTurn { typeOnKeys("h", right: -12) }
                write("n")
                // English gives the name its capital.
                let word = hasEnglish ? "John" : "john"
                XCTAssertEqual(strip.first?.text, word)
                XCTAssertTrue(strip.contains { $0.additionalInfo["hanji"] == "講" })
                write(" ")
                XCTAssertEqual(proxy.fullDocument, word + " ")
                XCTAssertFalse(handler.composingManager.isComposing)
            }
        }
    }

    /// As in English: a field that takes no corrections, for code or a name to sign in with.
    func testFieldWithoutCorrections_leavesTheLetters() {
        let field = FieldTakingNoCorrections()
        controller.state.controllerContext.originalTextDocumentProxy = field
        controller.state.controllerContext.textInputProxy = field
        writeTaigiBesideT()
        XCTAssertEqual(rawInput, "raigi")
        XCTAssertFalse(strip.contains { $0.additionalInfo["pendingRaw"] != nil })
    }

    // MARK: - Space Picks First Candidate off

    /// Nothing is picked then; the letters are written as they were meant.
    func testSpacePicksOff_writesTheLettersAsMeant() {
        settings.isSpacePickEnabled = false
        XCTAssertEqual(documentAfterSlip(and: " "), "taigi ")
        XCTAssertFalse(handler.composingManager.isComposing)
        XCTAssertEqual(documentAfterSlip(and: ","), "taigi,")
        XCTAssertEqual(document(after: "raigi "), "raigi ", "hit in the middle")
        XCTAssertEqual(documentAfterSlip(and: "@"), "raigi@", "part of an address")
        controller.state.keyboardContext.textInputType = .webSearch
        XCTAssertEqual(documentAfterSlip(and: "."), "raigi.")
        controller.state.keyboardContext.textInputType = .text
        settings.isTaigiAutocorrectEnabled = false
        XCTAssertEqual(documentAfterSlip(and: " "), "raigi ")
    }

    /// The symbol and the emoji panel write the same as a key.
    func testMarkOfAPanel_writesTheLettersAsMeant() {
        settings.isSpacePickEnabled = false
        for mark in ["，", ",", "😀"] {
            startOver()
            writeTaigiBesideT()
            inOneTurn { handler.insertExternalText(mark) }
            XCTAssertEqual(proxy.fullDocument, "taigi" + mark)
        }
    }

    /// The `o͘` has a key of its own in POJ; `oo` would show in place of it with Double-tap oo → o͘ off.
    func testODot_staysOne() {
        settings.isSpacePickEnabled = false
        let isDoubleTapOOEnabled = settings.isDoubleTapOOEnabled
        defer { settings.isDoubleTapOOEnabled = isDoubleTapOOEnabled }
        settings.isDoubleTapOOEnabled = false
        settings.inputMode = .poj
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        for (offset, text) in [(0, "rho\u{0358} "), (nearT, "tho\u{0358} ")] {
            startOver()
            inOneTurn { typeOnKeys("r", right: offset) }
            write("h")
            inOneTurn { tap(.character("o\u{0358}")) }
            write(" ")
            XCTAssertEqual(proxy.fullDocument, text)
        }
    }

    // MARK: - A tap on the cell

    func testTap_writesTheWordThatWasMeant() throws {
        startOver()
        writeTaigiBesideT()
        let cell = try XCTUnwrap(strip.first)
        XCTAssertEqual(cell.additionalInfo["pendingRaw"], "taigi")
        inOneTurn { handler.handle(cell) }
        XCTAssertEqual(proxy.fullDocument, "台語")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// It would take the letter typed since with it.
    func testTap_onACellOfOtherLetters_writesNothing() throws {
        startOver()
        writeTaigiBesideT()
        let cell = try XCTUnwrap(strip.first)
        write("s")
        inOneTurn { handler.handle(cell) }
        XCTAssertEqual(rawInput, "raigis")
        XCTAssertEqual(handler.composingManager.composingText, "raigis")
    }

    /// The letters behind it are still there, and still read by their touches.
    func testTap_onTheFirstOfTwoWords_leavesTheOther() throws {
        startOver()
        writeTaigiBesideT()
        write("gua")
        let cell = try XCTUnwrap(strip.first {
            $0.additionalInfo["hanji"] == "台語" && $0.additionalInfo["pendingRaw"] == "taigigua"
        })
        inOneTurn { handler.handle(cell) }
        XCTAssertEqual(rawInput, "gua")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語我")
    }

    /// The letters that stay are the same as those that went, but not their touches.
    func testTap_onTheFirstOfTwoEqualWords_leavesTheOtherAsTyped() throws {
        let word = document(after: "tsuah ")
        startOver()
        write("ts")
        inOneTurn { typeOnKeys("u", right: nearT) }
        write("ahtsuah")
        let words = handler.composingManager.fetchContinuousCandidates().filter {
            $0.consumedSpanEnd == "tsuah".count && $0.pendingRaw == nil
        }
        let cell = try XCTUnwrap(TaigiAutocompleteService.buildContinuousSuggestions(from: words).first)
        inOneTurn { handler.handle(cell) }
        XCTAssertEqual(rawInput, "tsuah")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, try XCTUnwrap(cell.additionalInfo["hanji"]) + word)
    }

    // MARK: - A word behind the letters

    /// Their touches are not read behind a swiped word.
    func testSwipe_behindTheLetters_writesThemAsMeant() {
        startOver()
        writeTaigiBesideT()
        swipeTaigi("beh")
        XCTAssertEqual(rawInput, "taigi beh")

        settings.isEnglishInTaigiEnabled = true
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        startOver()
        writeTaigiBesideT()
        swipeTaigi("typing", isEnglish: true)
        XCTAssertEqual(rawInput, "typing", "台語 is picked, as by Space")
        write(" ")
        XCTAssertEqual(proxy.fullDocument, "台語typing ")
    }

    /// An English word is no slip in Taigi, and the other way round.
    func testBothLanguages_areReadSideBySide() {
        settings.isEnglishInTaigiEnabled = true
        XCTAssertTrue(TouchReadingData.loadNow(for: settings))
        XCTAssertEqual(document(after: "hello "), "hello ")
        XCTAssertEqual(documentAfterSlip(and: " "), "台語")
        XCTAssertEqual(documentAfterSlip(and: " typing "), "台語typing ")
    }
}

/// A field that turned auto-correction off.
private final class FieldTakingNoCorrections: StatefulTextDocumentProxy {
    @objc var autocorrectionType = UITextAutocorrectionType.no
}
