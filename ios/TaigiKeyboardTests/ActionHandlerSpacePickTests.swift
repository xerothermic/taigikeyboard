import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// Space Picks First Candidate: what Space, a mark and an emoji write over a composition, with the
/// real engine and the bundled dictionary (`taigi` → 台語, tâi-gí). Each key is a main-thread turn of
/// its own, whose writes the host gets merged (`HostTextWriter`).
@MainActor
final class ActionHandlerSpacePickTests: KeyGestureTestCase {
    private let settings = SharedSettings.shared
    private var restoreCandidateSettings: () -> Void = {}

    override func setUp() async throws {
        let isHanjiFirst = settings.storedIsHanjiFirst
        let candidateDisplayMode = settings.candidateDisplayMode
        let isLiteralRomanCandidateEnabled = settings.isLiteralRomanCandidateEnabled
        let syllableSeparator = settings.syllableSeparator
        restoreCandidateSettings = { [settings] in
            settings.storedIsHanjiFirst = isHanjiFirst
            settings.candidateDisplayMode = candidateDisplayMode
            settings.isLiteralRomanCandidateEnabled = isLiteralRomanCandidateEnabled
            settings.syllableSeparator = syllableSeparator
        }
        settings.candidateDisplayMode = .sideBySide
        settings.storedIsHanjiFirst = true
        settings.isLiteralRomanCandidateEnabled = false
        settings.syllableSeparator = .hyphen
        try await super.setUp()
        settings.isSpacePickEnabled = true
    }

    override func tearDown() async throws {
        try await super.tearDown()
        restoreCandidateSettings()
    }

    private func inOneTurn(_ body: () -> Void) {
        proxy.mergesTurn = true
        body()
        proxy.endTurn()
        handler.hostText.flushDeferredWrite()
    }

    /// An empty document, with no word before it: after 台語 the engine reads `taigig` as 台 and `gig`.
    private func startOver() {
        proxy.reset()
        handler.clearSpaceMarks()
        handler.composingManager.bumpGeneration()
        handler.nextWordController.resetAndClearUI()
        controller.autocompleteRequests = []
    }

    /// The document after `letters` and `action`, from an empty one.
    private func document(afterTyping letters: String, then action: KeyboardAction) -> String {
        startOver()
        type(letters)
        inOneTurn { tap(action) }
        return proxy.fullDocument
    }

    private func setRomanizationFirst(autoSpace: Bool) {
        settings.storedIsHanjiFirst = false
        settings.isAutoSpaceEnabled = autoSpace
    }

    // MARK: - Space

    func testSpace_writesTheFirstCandidate() {
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "台語", "Hanji stands without a space")
        XCTAssertFalse(handler.composingManager.isComposing)

        setRomanizationFirst(autoSpace: false)
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "tâi-gí ", "the space that was pressed")
    }

    /// The next Space is an ordinary one.
    func testSpace_afterTheWord_writesASpace() {
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "台語")
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "台語 ")
    }

    /// Auto-Space adds no second space, and its own is still one a mark takes the place of.
    func testSpace_withAutoSpace_writesOneSpace() {
        setRomanizationFirst(autoSpace: true)
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "tâi-gí ")
        inOneTurn { tap(.character(",")) }
        XCTAssertEqual(proxy.fullDocument, "tâi-gí, ")
    }

    /// The press that picked the word is the first of a double space.
    func testSpace_twiceQuickly_endsTheSentence() {
        for autoSpace in [false, true] {
            setRomanizationFirst(autoSpace: autoSpace)
            XCTAssertEqual(document(afterTyping: "taigi", then: .space), "tâi-gí ")
            inOneTurn { tap(.space) }
            XCTAssertEqual(proxy.fullDocument, "tâi-gí. ", "Auto-Space \(autoSpace)")
        }
    }

    /// The space behind the word was asked for, so a later Space is another one.
    func testSpace_twiceSlowly_writesTwoSpaces() async throws {
        setRomanizationFirst(autoSpace: true)
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "tâi-gí ")
        try await Task.sleep(for: .milliseconds(600))
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "tâi-gí  ")
    }

    func testSpace_withAnnotateInBrackets_writesOneSpace() {
        settings.storedIsOutputBothScripts = true
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "台語 (tâi-gí) ")
    }

    /// `taigig`: 台語 covers all but the `g`, which goes on composing for the next Space.
    func testSpace_onAWordThatLeavesLetters_picksOn() {
        XCTAssertEqual(document(afterTyping: "taigig", then: .space), "台語g")
        XCTAssertTrue(handler.composingManager.isComposing)
        XCTAssertEqual(handler.composingManager.rawInput, "g")

        inOneTurn { tap(.space) }
        XCTAssertFalse(handler.composingManager.isComposing)
        XCTAssertTrue(proxy.fullDocument.hasPrefix("台語"))
        XCTAssertEqual(proxy.fullDocument.count, 3, proxy.fullDocument)
        XCTAssertFalse(proxy.fullDocument.contains("g"), proxy.fullDocument)
    }

    func testSpace_withoutACandidate_writesTheLettersAsTyped() {
        XCTAssertEqual(document(afterTyping: "xyz", then: .space), "xyz ")
    }

    /// The strip's first cell is then the text as typed, and so is what Space picks.
    func testSpace_withShowTypedTextFirst_writesTheTypedText() {
        settings.isLiteralRomanCandidateEnabled = true
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "taigi ")
    }

    /// In TPS Space is the mark of the first tone before it picks: `ㄒㄧ`, tone 1, then 詩.
    func testSpace_inTPS_isTheToneFirst() {
        settings.inputMode = .tps
        _ = document(afterTyping: "ㄒㄧ", then: .space)
        XCTAssertTrue(handler.composingManager.isComposing)
        XCTAssertEqual(handler.composingManager.rawInput, "ㄒㄧ ")

        inOneTurn { tap(.space) }
        XCTAssertFalse(handler.composingManager.isComposing)
        XCTAssertEqual(proxy.fullDocument.count, 1, proxy.fullDocument)
        XCTAssertFalse(proxy.fullDocument.contains("ㄒ"), proxy.fullDocument)
    }

    func testSpace_inEnglish_isASpace() {
        startEnglish()
        type("taigi ")
        XCTAssertEqual(proxy.fullDocument, "taigi ")
    }

    /// A request for candidates would take the next words away; letters that go on composing have
    /// theirs asked for by the engine.
    func testSpace_leavesTheStripToTheNextWords() {
        type("taigi")
        controller.autocompleteRequests = []
        inOneTurn { tap(.space) }
        XCTAssertEqual(controller.autocompleteRequests, [])

        startOver()
        type("taigig")
        controller.autocompleteRequests = []
        inOneTurn { tap(.space) }
        XCTAssertEqual(controller.autocompleteRequests, ["g"])
    }

    // MARK: - Marks, symbols and emoji

    func testMark_writesTheFirstCandidateInFrontOfItself() {
        for mark in ["，", "。", "？", "!", "（", "@"] {
            XCTAssertEqual(document(afterTyping: "taigi", then: .character(mark)), "台語" + mark)
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    func testMark_isSpacedAsAfterAPickedCandidate() {
        setRomanizationFirst(autoSpace: true)
        XCTAssertEqual(document(afterTyping: "taigi", then: .character(",")), "tâi-gí, ")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("，")), "tâi-gí，")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("(")), "tâi-gí (")

        setRomanizationFirst(autoSpace: false)
        XCTAssertEqual(document(afterTyping: "taigi", then: .character(",")), "tâi-gí,")
    }

    /// What the candidate leaves over goes in as typed: the mark ends the composition.
    func testMark_onAWordThatLeavesLetters_writesThemAsTyped() {
        XCTAssertEqual(document(afterTyping: "taigig", then: .character("，")), "台語g，")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    func testMark_withoutACandidate_writesTheLettersAsTyped() {
        XCTAssertEqual(document(afterTyping: "xyz", then: .character("，")), "xyz，")
    }

    func testPanelPick_writesTheFirstCandidateInFrontOfItself() {
        for pick in ["😀", "→"] {
            proxy.reset()
            type("taigi")
            inOneTurn { handler.insertExternalText(pick) }
            XCTAssertEqual(proxy.fullDocument, "台語" + pick)
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    // MARK: - What stays

    func testReturn_writesTheLettersAsTyped() {
        XCTAssertEqual(document(afterTyping: "taigi", then: .primary(.return)), "taigi")
    }

    func testSettingOff_writesTheLettersAsTyped() {
        settings.isSpacePickEnabled = false
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "taigi ")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("，")), "taigi，")

        proxy.reset()
        type("taigi")
        inOneTurn { handler.insertExternalText("😀") }
        XCTAssertEqual(proxy.fullDocument, "taigi😀")
    }
}
