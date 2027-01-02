import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Which English words the keyboard hands to the engine to learn from, and how each is said to have come there.
/// What the engine makes of them: `engine/dispatch/tests/touch_learning.rs`.
@MainActor
final class EnglishLearningTests: EnglishTypingTestCase {
    /// What was handed over, in order.
    private var finished: [RustEngineBridge.FinishedWord] = []

    override func setUp() async throws {
        try await super.setUp()
        finished = []
        handler.learnEnglishWord = { [unowned self] in finished.append($0) }
    }

    private func words(_ finish: Taigi_Engine_WordFinish) -> [String] {
        finished.filter { $0.finish == finish }.map(\.word.text)
    }

    /// Types `text` into an empty field.
    private func start(typing text: String) {
        startEnglish()
        controller.state.keyboardContext.keyboardCase = .lowercased
        finished = []
        typeOnKeys(text)
    }

    private func leaveWordsAsTyped() {
        SharedSettings.shared.isEnglishAutocorrectEnabled = false
        SharedSettings.shared.isSpacePickEnabled = false
    }

    // MARK: - Typed

    /// A word counts once the next key has left it standing, with where the fingers came down for it.
    func testTyped_countsWhenTheNextKeyLeavesIt() throws {
        leaveWordsAsTyped()
        typeOnKeys("see xiulan")
        XCTAssertEqual(words(.typed), ["see"])
        typeOnKeys(" ")
        XCTAssertEqual(words(.typed), ["see"], "a Backspace may still come")
        typeOnKeys("i")
        XCTAssertEqual(words(.typed), ["see", "xiulan"])
        XCTAssertEqual(finished.count, 2)

        let last = try XCTUnwrap(finished.last)
        XCTAssertEqual(last.word.points, "xiulan".map { DrawnSwipe.center(of: $0) })
        XCTAssertEqual(last.word.keys, DrawnSwipe.qwerty)
        XCTAssertEqual(last.previousWord, "see")
        XCTAssertNil(last.knownAs)
    }

    /// A mark, Return and an emoji end a word as a space does, and so does a swipe.
    func testTyped_isEndedByWhateverEndsAWord() {
        leaveWordsAsTyped()
        for ending in [", ", ". ", "! ", ") ", "\n"] {
            start(typing: "xiulan" + ending)
            tap(.space)
            XCTAssertEqual(words(.typed), ["xiulan"], ending)
        }
        start(typing: "xiulan")
        handler.insertExternalText("😀")
        tap(.space)
        XCTAssertEqual(words(.typed), ["xiulan"])

        start(typing: "xiulan")
        handler.writeSwipedWords([.init(word: "morning", probability: 1)])
        tap(.space)
        XCTAssertEqual(words(.typed), ["xiulan"])
        XCTAssertEqual(words(.written), ["morning"])
    }

    /// A double space puts a full stop behind the word, which stands.
    func testTyped_isLeftStandingByADoubleSpace() {
        leaveWordsAsTyped()
        typeOnKeys("xiulan  ")
        XCTAssertEqual(proxy.fullDocument, "xiulan. ")
        XCTAssertEqual(words(.typed), ["xiulan"])
    }

    func testTyped_isNotLeftStandingByABackspace() {
        leaveWordsAsTyped()
        typeOnKeys("xiulan ")
        tap(.backspace)
        typeOnKeys("g")
        XCTAssertEqual(words(.typed), [])
        typeOnKeys(" a")
        XCTAssertEqual(words(.typed), ["xiulang"], "the word it became")
    }

    /// Shift and the page keys write nothing: the key after them decides.
    func testTyped_isNotLeftStandingByAKeyThatWritesNothing() {
        leaveWordsAsTyped()
        typeOnKeys("xiulan ")
        tap(.shift(.lowercased))
        XCTAssertEqual(words(.typed), [])
        tap(.backspace)
        XCTAssertEqual(words(.typed), [])

        start(typing: "xiulan ")
        tap(.shift(.lowercased))
        typeOnKeys("a")
        XCTAssertEqual(words(.typed), ["xiulan"])
    }

    /// Who selects the word to type over it, or moves the caret back into it, mends it.
    func testTyped_isNotLeftStandingByACaretThatComesBack() {
        leaveWordsAsTyped()
        let field = SelectingProxy()
        controller.state.controllerContext.textInputProxy = field
        for (back, selects) in [(7, true), (7, false), (4, false), (1, false)] {
            field.reset()
            handler.clearSpaceMarks()
            finished = []
            typeOnKeys("see xiulan ")
            field.moveCaret(back: back)
            field.selectedText = selects ? "xiulan" : nil
            typeOnKeys("x")
            XCTAssertEqual(words(.typed), ["see"], "\(back) characters back")
            field.selectedText = nil
        }

        // Anywhere else the word is left alone: in front of the word before it, and where text follows.
        for back in [0, 11] {
            field.reset()
            handler.clearSpaceMarks()
            finished = []
            field.insertText(" an")
            field.moveCaret(back: 3)
            typeOnKeys("see xiulan ")
            field.moveCaret(back: back)
            typeOnKeys("x")
            XCTAssertEqual(words(.typed), ["see", "xiulan"], "\(back) characters back")
        }
    }

    /// The field or the keyboard goes with the word in it.
    func testTyped_countsWhenTheFieldOrTheKeyboardGoes() {
        leaveWordsAsTyped()
        typeOnKeys("xiulan ")
        handler.clearSpaceMarks()
        XCTAssertEqual(words(.typed), ["xiulan"])

        start(typing: "xiulan ")
        controller.cleanupInputState()
        XCTAssertEqual(words(.typed), ["xiulan"])
    }

    /// The letters of an address are no words, whatever marks stand among them.
    func testTyped_notInAnAddress() {
        leaveWordsAsTyped()
        for address in ["xiulan.com ", "www.xiulan ", "me@xiulan ", "xiulan@me ", "xiulan/me ", "#xiulan "] {
            start(typing: address)
            typeOnKeys("a")
            XCTAssertFalse(words(.typed).contains("xiulan"), address)
        }
        controller.state.keyboardContext.textInputType = .webSearch
        start(typing: "xiulan. ")
        typeOnKeys("a")
        XCTAssertEqual(words(.typed), [], "a web search may be an address")
    }

    /// Only what keys typed from its first letter to its last.
    func testTyped_notWhatStoodThereBefore() {
        leaveWordsAsTyped()
        for (before, typed) in [("say xiulan", " "), ("say xiu", "lan ")] {
            startEnglish(with: before)
            typeOnKeys(typed + "a")
            XCTAssertEqual(proxy.fullDocument, "say xiulan a")
            XCTAssertEqual(finished.count, 0, before)
        }
        startEnglish(with: "xiulan")
        for _ in "lan" {
            proxy.adjustTextPosition(byCharacterOffset: -1)
        }
        typeOnKeys("x a")
        XCTAssertEqual(finished.count, 0, "inside a word")

        // A word put in front of another one is whole.
        startEnglish(with: "left")
        for _ in "left" {
            proxy.adjustTextPosition(byCharacterOffset: -1)
        }
        typeOnKeys("xiulan a")
        XCTAssertEqual(proxy.fullDocument, "xiulan aleft")
        XCTAssertEqual(words(.typed), ["xiulan"])
    }

    // MARK: - Chosen

    /// The quoted letters, before Space and after it: a tap on them counts at once.
    func testChosen_byATapOnTheQuotedLetters() async throws {
        for (previous, letters, ending) in [("you", "tomor", ""), ("happy", "birthd", " ")] {
            start(typing: "\(previous) \(letters)\(ending)")
            let strip = try await strip()
            XCTAssertEqual(strip.first?.title, "\u{201C}\(letters)\u{201D}")
            try handler.handle(XCTUnwrap(strip.first))
            XCTAssertEqual(proxy.fullDocument, "\(previous) \(letters) ")
            XCTAssertEqual(words(.chosen), [letters])
            XCTAssertEqual(finished.last?.previousWord, previous)
            typeOnKeys("a ")
            XCTAssertEqual(words(.chosen), [letters], "once")
            XCTAssertEqual(words(.written), [], "the longer word did not stay")
        }
    }

    /// Backspace right after a correction brings the letters back, which then stand. It may as well have been for
    /// the space, so that is less than a choice.
    func testTakenBack_byABackspaceBehindACorrection() {
        for (letters, ending) in [("teh", " "), ("thw", ",")] {
            start(typing: letters + ending)
            tap(.backspace)
            XCTAssertEqual(proxy.fullDocument, letters + ending)
            XCTAssertEqual(words(.takenBack), [])
            tap(.space)
            XCTAssertEqual(words(.takenBack), [letters])
            XCTAssertEqual(finished.count, 1)
        }
        start(typing: "thr ")
        tap(.backspace)
        tap(.backspace)
        typeOnKeys(" a")
        XCTAssertEqual(words(.takenBack), [], "deleted further")
    }

    /// A tap on the quoted letters behind a correction is a choice.
    func testChosen_byATapOnTheLettersBehindACorrection() async throws {
        start(typing: "see teh ")
        let strip = try await strip()
        XCTAssertEqual(strip.first?.title, "\u{201C}teh\u{201D}")
        try handler.handle(XCTUnwrap(strip.first))
        XCTAssertEqual(proxy.fullDocument, "see teh ")
        XCTAssertEqual(words(.chosen), ["teh"])
    }

    /// Behind a word finished too soon it brings back the letters to type on from: they are a word when they end
    /// there.
    func testChosen_byABackspaceBehindACompletion() {
        typeOnKeys("tomor ")
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "tomor")
        typeOnKeys(" a")
        XCTAssertEqual(words(.chosen), ["tomor"])

        start(typing: "birthd ")
        tap(.backspace)
        typeOnKeys("ays a")
        XCTAssertEqual(proxy.fullDocument, "birthdays a")
        XCTAssertEqual(words(.chosen), [])
        XCTAssertEqual(words(.typed), ["birthdays"])
    }

    // MARK: - Written by the keyboard

    func testWritten_aCorrectionACompletionAndAPick() async throws {
        typeOnKeys("teh tomor a")
        XCTAssertEqual(words(.written), ["the", "tomorrow"])
        XCTAssertEqual(words(.typed), [])

        // The pick takes the place of the word just finished.
        leaveWordsAsTyped()
        start(typing: "teh ")
        let strip = try await strip()
        XCTAssertEqual(strip.first?.text, "the")
        try handler.handle(XCTUnwrap(strip.first))
        typeOnKeys("a")
        XCTAssertEqual(proxy.fullDocument, "the a")
        XCTAssertEqual(words(.written), ["the"])
        XCTAssertEqual(words(.typed), [])
    }

    func testWritten_aSwipeUnlessItIsTakenBack() {
        let readings = ["xiulan", "xylan"].map { RustEngineBridge.TouchReading(word: $0, probability: 0.5) }
        handler.writeSwipedWords(readings)
        tap(.space)
        XCTAssertEqual(words(.written), ["xiulan"])

        start(typing: "")
        handler.writeSwipedWords(readings)
        tap(.backspace)
        XCTAssertEqual(proxy.fullDocument, "")
        typeOnKeys("a")
        XCTAssertEqual(finished.count, 0)

        start(typing: "")
        handler.writeSwipedWords(readings)
        handler.pickEnglishSwipeAlternative("xylan")
        tap(.space)
        XCTAssertEqual(words(.written), ["xylan"])
    }

    // MARK: - Where nothing is learned

    /// The other thumb goes on with the swipe (`SwipeTouches`): its first word was never meant.
    func testWritten_aSwipeUnlessALongerWordTakesItsPlace() {
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "no", probability: 1)])
        handler.writeSwipedWords([RustEngineBridge.TouchReading(word: "now", probability: 1)], over: "no")
        XCTAssertEqual(proxy.fullDocument, "now ")
        tap(.space)
        XCTAssertEqual(words(.written), ["now"])
    }

    func testNothing_inAFieldWithoutAutocorrectionOrInCapitalsThroughout() {
        leaveWordsAsTyped()
        let field = TraitsProxy()
        controller.state.controllerContext.textInputProxy = field
        func words(typedWith correction: UITextAutocorrectionType, _ capitals: UITextAutocapitalizationType) -> [String] {
            field.reset()
            handler.clearSpaceMarks()
            finished = []
            field.autocorrectionType = correction
            field.autocapitalizationType = capitals
            typeOnKeys("xiulan a")
            XCTAssertEqual(field.fullDocument, "xiulan a")
            return self.words(.typed)
        }
        XCTAssertEqual(words(typedWith: .default, .sentences), ["xiulan"])
        XCTAssertEqual(words(typedWith: .no, .sentences), [])
        XCTAssertEqual(words(typedWith: .yes, .allCharacters), [])

        field.autocapitalizationType = .sentences
        for (correction, used) in [(UITextAutocorrectionType.no, []), (.yes, ["xiulan"])] {
            field.autocorrectionType = correction
            finished = []
            handler.writeSwipedWords([.init(word: "xiulan", probability: 1)])
            tap(.space)
            XCTAssertEqual(self.words(.written), used)
        }
    }

    /// Many a field for a name or a password to sign in with leaves auto-correction on.
    func testNothing_ofWhatOneSignsInWith() {
        leaveWordsAsTyped()
        let field = TraitsProxy()
        controller.state.controllerContext.textInputProxy = field
        for (contentType, isSecure, learned) in [
            (UITextContentType.username, false, []),
            (.newPassword, false, []),
            (nil, true, []),
            (nil, false, ["xiulan"]),
        ] as [(UITextContentType?, Bool, [String])] {
            field.reset()
            handler.clearSpaceMarks()
            finished = []
            field.textContentType = contentType
            field.isSecureTextEntry = isSecure
            typeOnKeys("xiulan a")
            XCTAssertEqual(words(.typed), learned, "\(contentType?.rawValue ?? "-") \(isSecure)")
        }
    }

    // MARK: - What is said of a word

    /// A capital at the start of a sentence is the keyboard's; where the field wants one for every word, all are.
    func testCapital_isGivenAtTheStartOfASentence() {
        leaveWordsAsTyped()
        typeOnKeys("Xiulan saw Xiulan. Xiulan left\n")
        typeOnKeys("Xiulan a")
        let names = finished.filter { $0.word.text == "Xiulan" }
        XCTAssertEqual(names.map(\.isCapitalGiven), [true, false, true, true])

        let field = TraitsProxy()
        field.autocapitalizationType = .words
        controller.state.controllerContext.textInputProxy = field
        handler.clearSpaceMarks()
        typeOnKeys("saw Xiulan a")
        XCTAssertEqual(finished.last?.word.text, "Xiulan")
        XCTAssertEqual(finished.last?.isCapitalGiven, true)
    }

    /// A word of the user's contacts and replacements is known, and so is a shortcut.
    func testKnown_toTheUsersLexicon() {
        leaveWordsAsTyped()
        service.setUserLexicon(.init(entries: [.init(userInput: "omw", documentText: "On my way, Wozkal!")]))
        typeOnKeys("omw wozkal xiulan a")
        XCTAssertEqual(words(.typed), ["omw", "wozkal", "xiulan"])
        XCTAssertEqual(finished.map(\.knownAs), ["omw", "Wozkal", nil])
    }
}

/// A field that says how it wants to be typed into.
private final class TraitsProxy: StatefulTextDocumentProxy {
    @objc var autocorrectionType = UITextAutocorrectionType.default
    @objc var autocapitalizationType = UITextAutocapitalizationType.sentences
    @objc var textContentType: UITextContentType!
    @objc var isSecureTextEntry = false
}

/// A field that says what of its text is selected.
private final class SelectingProxy: StatefulTextDocumentProxy {
    private var selection: String?

    override var selectedText: String? {
        get { selection }
        set { selection = newValue }
    }

    func moveCaret(back count: Int) {
        for _ in 0 ..< count {
            adjustTextPosition(byCharacterOffset: -1)
        }
    }
}
