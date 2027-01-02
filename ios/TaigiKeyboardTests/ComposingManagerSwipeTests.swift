@testable import TaigiKeyboard
import XCTest

/// Swiped words in a composition: the space that keeps each one apart from its neighbours, and how long a
/// pick of what else the last swipe may mean still counts (`ComposingManager.appendSwipedWord`,
/// `SwipedTail`). The words such readings put in the strip need the dictionary:
/// `ActionHandlerSwipeTypingTests`.
final class ComposingManagerSwipeTests: XCTestCase {
    private final class DelegateSpy: ComposingDelegate {
        private(set) var document = ""

        func execute(_ effect: RustEngineBridge.ComposingTransition.Effect) {
            if case let .commitTextReplacingPreedit(text) = effect {
                document += text
            }
        }
    }

    private var manager: ComposingManager!
    private var spy: DelegateSpy!

    override class func setUp() {
        super.setUp()
        RustEngineBridge.install()
    }

    override func setUp() {
        super.setUp()
        startOver()
    }

    override func tearDown() {
        manager = nil
        spy = nil
        super.tearDown()
    }

    /// Nothing composed (the engine is one per process), Hanji first.
    private func startOver(inputMode: InputMode = .tl) {
        let settings = StubEngineSettings(inputMode: inputMode, isHanjiFirst: true)
        manager = ComposingManager(settingsProvider: StubEngineSettingsProvider(settings))
        spy = DelegateSpy()
        manager.delegate = spy
        manager.reset()
    }

    private func swipe(_ word: String, or otherWords: String...) {
        manager.appendSwipedWord(readings([word] + otherWords))
    }

    private func readings(_ words: [String]) -> [RustEngineBridge.TouchReading] {
        words.map { RustEngineBridge.TouchReading(word: $0, probability: 0) }
    }

    private func type(_ letters: String) {
        for letter in letters {
            manager.appendCharacter(String(letter))
        }
    }

    /// 兜 `tau` at the end of `pendingRaw`, what another reading of the swiped `tai` makes of the text.
    private func pickOfTau(in pendingRaw: String) -> RustEngineBridge.ContinuousPick {
        RustEngineBridge.ContinuousPick(
            script: .lead,
            roman: "tau",
            canonicalText: "兜",
            associationTl: "tau",
            hanji: "兜",
            consumedBytes: UInt32(pendingRaw.utf8.count),
            syllableCount: 1,
            pendingRaw: pendingRaw,
        )
    }

    // MARK: - Words apart

    // INVARIANT_TL_POJ_WORD_SPACE (behavioral-invariants.md §67)
    func testSwipedWords_areASpaceApart() {
        swipe("tshi", or: "tsi")
        swipe("phah")
        swipe("taigi")
        XCTAssertEqual(manager.rawInput, "tshi phah taigi")
    }

    func testSwipedWord_isASpaceApartFromTypedLetters_onEitherSide() {
        type("gua")
        swipe("tai")
        type("gi")
        XCTAssertEqual(manager.rawInput, "gua tai gi", "one space in front of the letters, not one each")
    }

    /// A tone typed behind the word is the word's, and the next letter is not.
    func testToneBehindASwipedWord_staysWithIt() {
        swipe("tai")
        type("5")
        XCTAssertEqual(manager.rawInput, "tai5")
        type("gi2")
        XCTAssertEqual(manager.rawInput, "tai5 gi2")
    }

    func testNasalMarkBehindASwipedWord_staysWithIt() {
        startOver(inputMode: .poj)
        swipe("sia")
        manager.appendCharacter("\u{207F}")
        XCTAssertEqual(manager.rawInput, "sia\u{207F}")

        startOver()
        swipe("sia")
        manager.appendCharacter("nn")
        swipe("im")
        XCTAssertEqual(manager.rawInput, "siann im")
    }

    /// Who types a hyphen joins the words.
    func testHyphenBehindASwipedWord_joinsTheNext() {
        swipe("tai")
        manager.appendHyphen()
        swipe("gi")
        XCTAssertEqual(manager.rawInput, "tai-gi")
        manager.appendHyphen()
        type("bun")
        XCTAssertEqual(manager.rawInput, "tai-gi-bun")
    }

    // MARK: - Backspace

    func testBackspace_takesTheSpaceWithTheLetterBehindIt() {
        swipe("tai")
        type("gi")
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "tai g")
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "tai")
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "ta")
        type("u")
        XCTAssertEqual(manager.rawInput, "tau", "what is left of the word is typed on")
    }

    /// 台 picked in front of `gi` stands for `tai `: taken back, the word comes without its space.
    func testBackspace_overAPick_bringsTheWordBackWithoutItsSpace() {
        swipe("tai")
        swipe("gi")
        let tai = RustEngineBridge.ContinuousPick(
            script: .lead,
            roman: "tâi",
            canonicalText: "台",
            associationTl: "tâi",
            hanji: "台",
            consumedBytes: UInt32("tai ".utf8.count),
            syllableCount: 1,
        )
        XCTAssertEqual(manager.commitContinuous(tai), .nailed)
        XCTAssertEqual(manager.rawInput, "gi")
        manager.deleteBackward()
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "")
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "tai")
    }

    /// Under TPS the space is a key, the mark of a tone: it goes by a Backspace of its own.
    func testBackspaceUnderTps_leavesTheTypedSpace() {
        startOver(inputMode: .tps)
        for key in ["ㄉ", "ㄞ", " ", "ㄍ"] {
            manager.tpsKey(key)
        }
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "ㄉㄞ ")
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "ㄉㄞ")
    }

    // MARK: - Other readings

    // INVARIANT_REPLACE_PENDING (behavioral-invariants.md §69)
    func testPickOfAnotherReading_writesItsWord() {
        swipe("tai", or: "tau")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau")) else {
            return XCTFail("the pick reads the whole text")
        }
        XCTAssertEqual(spy.document, "兜")
        XCTAssertFalse(manager.isComposing)
    }

    func testPickOfAnotherReading_withAMarkBehindIt_writesBoth() {
        swipe("tai", or: "tau")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau"), thenInsert: "，") else {
            return XCTFail("a mark ends the composition")
        }
        XCTAssertEqual(spy.document, "兜，")
    }

    /// A strip drawn before the last key may still show the other readings: a tap there changes nothing.
    func testPickOfAnotherReading_onceSomethingElseEndsTheText_isIgnored() {
        for key in ["g", "5", "-"] {
            startOver()
            swipe("tai", or: "tau")
            type(key)
            let rawInput = manager.rawInput
            XCTAssertEqual(manager.commitContinuous(pickOfTau(in: "tau")), .ignored, key)
            XCTAssertEqual(manager.commitContinuous(pickOfTau(in: "tau"), thenInsert: "，"), .ignored, key)
            XCTAssertEqual(manager.rawInput, rawInput)
            XCTAssertEqual(spy.document, "")
        }
    }

    /// The tone is theirs too.
    func testPickOfAnotherReading_behindATone_readsItWithTheTone() {
        swipe("tai", or: "tau")
        type("1")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau1")) else {
            return XCTFail("`tau1` is the other reading now")
        }
        XCTAssertEqual(spy.document, "兜")
    }

    func testBackspace_downToTheSwipedWord_offersItsOtherReadingsAgain() {
        swipe("tai", or: "tau")
        type("5")
        swipe("gi", or: "ki")
        for _ in 0 ..< 3 {
            manager.deleteBackward()
        }
        XCTAssertEqual(manager.rawInput, "tai")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau")) else {
            return XCTFail("the swiped word ends the text again")
        }
        XCTAssertEqual(spy.document, "兜")
    }

    /// The other thumb has gone on with the word.
    func testWordInPlaceOfAnother_bringsItsOtherReadings() {
        swipe("ta", or: "tsa")
        manager.replaceEnd("ta", withSwipedWord: readings(["tai", "tau"]))
        XCTAssertEqual(manager.rawInput, "tai")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau")) else {
            return XCTFail("`tau` is what both thumbs may mean as well")
        }
        XCTAssertEqual(spy.document, "兜")
    }

    func testWordInPlaceOfAnother_leavesTheWordInFrontOfItItsOtherReadings() {
        swipe("tai", or: "tau")
        swipe("se", or: "tse")
        manager.replaceEnd("se", withSwipedWord: readings(["seh", "tseh"]))
        XCTAssertEqual(manager.rawInput, "tai seh")
        for _ in 0 ..< 3 {
            manager.deleteBackward()
        }
        XCTAssertEqual(manager.rawInput, "tai")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau")) else {
            return XCTFail("the first word ends the text again")
        }
        XCTAssertEqual(spy.document, "兜")
    }

    /// What is left of the longer word is not the shorter one.
    func testWordThatGaveWay_takesItsOtherReadingsAlong() {
        swipe("ta", or: "tau")
        manager.replaceEnd("ta", withSwipedWord: readings(["tai"]))
        manager.deleteBackward()
        XCTAssertEqual(manager.rawInput, "ta")
        XCTAssertEqual(manager.commitContinuous(pickOfTau(in: "tau")), .ignored)
    }

    /// What a pick at the front leaves composing is the swiped word still.
    func testPickInFrontOfASwipedWord_leavesItItsOtherReadings() {
        swipe("gua")
        swipe("tai", or: "tau")
        let gua = RustEngineBridge.ContinuousPick(
            script: .lead,
            roman: "guá",
            canonicalText: "我",
            associationTl: "guá",
            hanji: "我",
            consumedBytes: UInt32("gua ".utf8.count),
            syllableCount: 1,
        )
        XCTAssertEqual(manager.commitContinuous(gua), .nailed)
        XCTAssertEqual(manager.rawInput, "tai")
        guard case .finalized = manager.commitContinuous(pickOfTau(in: "tau")) else {
            return XCTFail("`tau` is what the swipe may mean as well")
        }
        XCTAssertEqual(spy.document, "我兜")
    }

    /// A cell drawn before the next word was written ends with its letters. The space behind them goes along
    /// all the same: none stands between the Hanji and what is left.
    func testPickDrawnBeforeTheNextWord_takesTheSpaceBehindItsWord() {
        let tai = RustEngineBridge.ContinuousPick(
            script: .lead,
            roman: "tâi",
            canonicalText: "台",
            associationTl: "tâi",
            hanji: "台",
            consumedBytes: UInt32("tai".utf8.count),
            syllableCount: 1,
        )
        for addWord in [{ self.swipe("gi") }, { self.type("gi") }] {
            startOver()
            swipe("tai", or: "tau")
            addWord()
            XCTAssertEqual(manager.commitContinuous(tai), .nailed)
            XCTAssertEqual(manager.rawInput, "gi")
            manager.commitComposition()
            XCTAssertEqual(spy.document, "台gi")
        }
    }

    /// Letters typed inside the text, where the cursor key of the GoodTaigi grid put the caret, are typed as
    /// they are.
    func testCaretInsideASwipedWord_typesIntoIt() {
        swipe("tai", or: "tau")
        manager.moveCaret(.left)
        type("o")
        XCTAssertEqual(manager.rawInput, "taoi")
        XCTAssertEqual(manager.commitContinuous(pickOfTau(in: "tau")), .ignored)
    }

    /// The next field starts with a word, not with the space behind the one left in the last.
    func testFieldSwitch_leavesNothingToKeepApartFrom() {
        swipe("tai", or: "tau")
        manager.bumpGeneration()
        swipe("gi")
        XCTAssertEqual(manager.rawInput, "gi")
    }
}
