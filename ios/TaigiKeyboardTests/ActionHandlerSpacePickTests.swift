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

    /// What the strip lists first now.
    private var firstCandidate: String? {
        handler.composingManager.fetchContinuousCandidates().first?.displayText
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

    /// Swiped words are one composition: Space, or a mark, writes the whole sentence.
    /// trace (`dictionary.bin`): 我 is the cheapest `gua` at 4372; 欲 behind 我 (1942 of 86585 pairs), 食 behind
    /// 欲 (477 of 42687) and 飯 behind 食 (87 of 9927) each cost less than any word costs without a pair.
    func testSpace_afterSwipedWords_writesTheSentence() {
        for (key, mark) in [(KeyboardAction.space, ""), (.character("，"), "，")] {
            startOver()
            for word in ["gua", "beh", "tsiah", "png"] {
                inOneTurn { handler.writeSwipedWords([RustEngineBridge.TouchReading(word: word, probability: 1)]) }
            }
            XCTAssertEqual(handler.composingManager.rawInput, "gua beh tsiah png")
            inOneTurn { tap(key) }
            XCTAssertEqual(proxy.fullDocument, "我欲食飯" + mark)
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    /// A tone that no word of the swiped reading has: a word of another reading leads (`behavioral-invariants.md`
    /// §68), and Space and a mark write it as any other, though its text is the shorter one.
    /// trace (`dictionary.bin`): no word is read `tshiau8`, and 食 at 6371 is the cheapest `tsiah8`.
    func testSpace_onAnotherReadingOfASwipe_writesItsWord() {
        for (key, mark) in [(KeyboardAction.space, ""), (.character("，"), "，")] {
            startOver()
            inOneTurn {
                handler.writeSwipedWords(
                    ["tshiau", "tsiah"].map { RustEngineBridge.TouchReading(word: $0, probability: 0.5) },
                )
            }
            inOneTurn { tap(.character("8")) }
            XCTAssertEqual(handler.composingManager.rawInput, "tshiau8")
            inOneTurn { tap(key) }
            XCTAssertEqual(proxy.fullDocument, "食" + mark)
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    /// The next words of 台語 make way for a swiped word as for a typed one.
    func testSwipe_clearsTheNextWords() async throws {
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "台語")
        for _ in 0 ..< 200 where !handler.nextWordController.isShowing {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(handler.nextWordController.isShowing)
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "bun", probability: 1)])
        XCTAssertFalse(handler.nextWordController.isShowing)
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

    /// 真 makes 濟 the likelier word for `tsue`, for ten seconds (§56). The strip lists the candidates of the
    /// moment the last letter was typed, and that is what Space picks, however long the user looks at them.
    func testSpace_afterAPause_writesTheCandidateOnScreen() throws {
        startOver()
        type("tsin")
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "真")
        type("tsue")
        let shown = try XCTUnwrap(firstCandidate)

        handler.composingManager.currentTimeMs = { Int64(Date().timeIntervalSince1970 * 1000) + 11000 }
        XCTAssertEqual(firstCandidate, shown)
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "真" + shown)
    }

    /// The letters of an address mean themselves.
    func testSpaceAndMarks_inAnAddressField_writeTheLettersAsTyped() {
        let context = controller.state.keyboardContext
        defer { context.textInputType = .text }
        for field in [Keyboard.TextInputType.emailAddress, .url] {
            context.textInputType = field
            XCTAssertEqual(document(afterTyping: "taigi", then: .space), "taigi ")
            for mark in ["@", ".", "/"] {
                XCTAssertEqual(document(afterTyping: "taigi", then: .character(mark)), "taigi" + mark)
            }
        }
    }

    /// An address may be typed there as well as a word.
    func testWebSearch_onlySpacePicks() {
        let context = controller.state.keyboardContext
        context.textInputType = .webSearch
        defer { context.textInputType = .text }
        XCTAssertEqual(document(afterTyping: "taigi", then: .space), "台語")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character(".")), "taigi.")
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
        for mark in ["，", "。", "？", "!", "（", "/"] {
            XCTAssertEqual(document(afterTyping: "taigi", then: .character(mark)), "台語" + mark)
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    /// What stands before `@` is a name, in any field.
    func testAt_writesTheLettersAsTyped() {
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("@")), "taigi@")
    }

    func testMark_isSpacedAsAfterAPickedCandidate() {
        setRomanizationFirst(autoSpace: true)
        XCTAssertEqual(document(afterTyping: "taigi", then: .character(",")), "tâi-gí, ")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("，")), "tâi-gí，")
        XCTAssertEqual(document(afterTyping: "taigi", then: .character("(")), "tâi-gí (")

        setRomanizationFirst(autoSpace: false)
        XCTAssertEqual(document(afterTyping: "taigi", then: .character(",")), "tâi-gí,")
    }

    /// The mark ends the composition. A slip or a word of another language, of which a candidate takes in the
    /// first letters only, stays as it is: half of it in Hanji could not be looked at again.
    func testMark_onAWordThatLeavesLetters_writesTheLettersAsTyped() {
        for word in ["taigig", "hello"] {
            XCTAssertEqual(document(afterTyping: word, then: .character("，")), word + "，")
            XCTAssertFalse(handler.composingManager.isComposing)
        }
    }

    /// The letters a Space left over are a composition of their own, and the mark picks for them.
    func testMark_afterASpaceThatLeftLetters_picksForThoseLetters() {
        startOver()
        type("taigig")
        inOneTurn { tap(.space) }
        XCTAssertEqual(proxy.fullDocument, "台語g")
        inOneTurn { tap(.character("，")) }
        XCTAssertEqual(proxy.fullDocument.count, 4, proxy.fullDocument)
        XCTAssertFalse(proxy.fullDocument.contains("g"), proxy.fullDocument)
    }

    /// The grid picks itself: what its candidate leaves over goes in as typed.
    func testGridMark_picksNothingBesideTheGridsOwnCandidate() throws {
        startOver()
        type("taigig")
        let candidates = handler.composingManager.fetchContinuousCandidates()
        let suggestion = try XCTUnwrap(TaigiAutocompleteService.buildContinuousSuggestions(from: candidates).first)
        inOneTurn { handler.insertGridMark("，", committing: suggestion) }
        XCTAssertEqual(proxy.fullDocument, "台語g，")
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

    /// A full stop from the panel ends the sentence as one typed on a key does (§40): the word before it says
    /// nothing about the next one, and no pair is learned across it.
    func testPanelFullStop_endsTheSentenceForTheNextWord() throws {
        startOver()
        type("tsue")
        let alone = try XCTUnwrap(firstCandidate)

        startOver()
        type("tsin")
        inOneTurn { handler.insertExternalText("。") }
        XCTAssertEqual(proxy.fullDocument, "真。")
        type("tsue")
        XCTAssertEqual(firstCandidate, alone)

        startOver()
        type("tsin")
        inOneTurn { tap(.space) }
        inOneTurn { handler.insertExternalText("。") }
        type("tsue")
        XCTAssertEqual(firstCandidate, alone, "behind a word that is written already")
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
