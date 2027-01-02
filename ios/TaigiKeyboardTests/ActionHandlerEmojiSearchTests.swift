import CoreGraphics
import KeyboardKit
@testable import TaigiKeyboard
import XCTest

/// The keys while an emoji is searched for, gesture by gesture: they write into the search, and neither the document
/// nor a composition under way changes before an emoji is picked (`ActionHandler+EmojiSearch`).
@MainActor
final class ActionHandlerEmojiSearchTests: KeyGestureTestCase {
    private static let dog = FoundEmoji(emoji: "🐶", skinTones: [])
    private static let hand = FoundEmoji(emoji: "👋", skinTones: ["👋🏻", "👋🏽"])

    private var search: EmojiSearch {
        handler.emojiSearch
    }

    private var context: KeyboardContext {
        controller.state.keyboardContext
    }

    private var composition: String {
        handler.composingManager.rawInput
    }

    override func setUp() async throws {
        try await super.setUp()
        // `dog` has two emoji, and anything else has none. The answers come at once.
        handler.emojiSearch = EmojiSearch { query, then in
            then(query == "dog" ? [Self.dog, FoundEmoji(emoji: "🐕", skinTones: [])] : [])
            return DispatchWorkItem {}
        }
        context.keyboardType = .emojis
    }

    override func tearDown() async throws {
        context.settings.isAutocapitalizationEnabled = false
        context.keyboardType = .alphabetic
        try await super.tearDown()
    }

    // MARK: - What is found

    private func find(_ query: String, in mode: InputMode) -> [String] {
        SharedSettings.shared.inputMode = mode
        var found: [FoundEmoji]?
        let answer = expectation(description: query)
        _ = EmojiFinder.find(query) {
            found = $0
            answer.fulfill()
        }
        wait(for: [answer], timeout: 10)
        return (found ?? []).map(\.emoji)
    }

    /// By the whole way of a search: the lexicon, the words of the emoji, and their order. Return writes the first one.
    func testFirstEmoji_isWhatAnEverydayWordMeans() {
        for (mode, words) in [
            (InputMode.english, [
                "heart": "❤️", "car": "🚗", "cake": "🎂", "moon": "🌙", "hi": "👋", "thank you": "🙏", "i'm sorry": "🙇",
                "I love you": "❤️", "happy new year": "🎉", "uk": "🇬🇧", "us": "🇺🇸", "usa": "🇺🇸", "korea": "🇰🇷", "jp": "🇯🇵",
                "pizza": "🍕", "earthquake": "🫨", "broken heart": "💔", "cars": "🚗",
            ]),
            (.tl, [
                "tshia": "🚗", "sin-nî": "🎉", "sin-ni": "🎉", "kuè-nî": "🎉", "to-siā": "🙏", "tsia̍h-pn̄g": "🍚",
                "hân-kok": "🇰🇷", "gue̍h-niû": "🌙", "niau": "🐱", "hong-thai": "🌀", "bí-kok": "🇺🇸", "car": "🚗",
            ]),
            (.poj, ["chhia": "🚗", "to-siā": "🙏", "goe̍h-niû": "🌙", "chia̍h-pn̄g": "🍚"]),
        ] {
            for (word, emoji) in words {
                XCTAssertEqual(find(word, in: mode).first, emoji, "\(word), \(mode)")
            }
        }
    }

    /// iTaigi, which has 韓國, is off by default.
    func testWords_areFoundInADictionaryThatIsSwitchedOff() {
        let settings = SharedSettings.shared
        let before = (settings.isITaigiDictEnabled, settings.isTaiHuaDictEnabled, settings.isTaiwanJapanDictEnabled)
        defer {
            (settings.isITaigiDictEnabled, settings.isTaiHuaDictEnabled, settings.isTaiwanJapanDictEnabled) = before
        }
        (settings.isITaigiDictEnabled, settings.isTaiHuaDictEnabled, settings.isTaiwanJapanDictEnabled) = (false, false, false)
        XCTAssertEqual(find("hân-kok", in: .tl).first, "🇰🇷")
    }

    /// A thief is no police officer, and 支那 no name for a country.
    func testWords_insultNobody() {
        XCTAssertFalse(find("tsha̍t", in: .tl).contains("👮"))
        XCTAssertFalse(find("tsi-ná", in: .tl).contains("🇨🇳"))
    }

    // MARK: - Writing

    func testOpen_bringsTheLettersUp_andLeavesTheTextAlone() {
        proxy.insertText("台語")
        context.keyboardCase = .uppercased
        handler.openEmojiSearch()
        XCTAssertTrue(search.isOpen)
        XCTAssertEqual(context.keyboardType, .alphabetic)
        XCTAssertEqual(context.keyboardCase, .lowercased, "the beginning of a query is not that of a sentence")
        XCTAssertEqual(proxy.fullDocument, "台語")
    }

    func testKeys_writeIntoTheSearch_inEveryInputMode() {
        for mode in InputMode.allCases {
            SharedSettings.shared.inputMode = mode
            proxy.reset()
            proxy.insertText("a")
            handler.openEmojiSearch()
            let letters = mode == .tps ? ["ㄍ", "ㄠ", "ˋ"] : ["k", "a", "u"]
            letters.forEach { tap(.character($0)) }
            tap(.space)
            tap(.character("2"))
            tap(.character("，"))
            tap(.backspace)
            XCTAssertEqual(search.query, letters.joined() + " 2", "\(mode)")
            XCTAssertEqual(proxy.fullDocument, "a", "\(mode)")
            XCTAssertFalse(handler.composingManager.isComposing, "\(mode)")
            handler.leaveEmojiSearch()
        }
    }

    /// The key that changes the tone of a composition in Bopomofo has nothing to change in a query.
    func testToneCycleKey_writesNothing() {
        SharedSettings.shared.inputMode = .tps
        handler.openEmojiSearch()
        tap(.character(CustomLayout.cycleKey))
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testCalloutPick_goesIntoTheSearch() {
        SharedSettings.shared.keyboardLayoutType = .qwerty
        handler.openEmojiSearch()
        press(.character("a"))
        longPress(.character("a"))
        lift(.character("a"), picking: .character("á"))
        XCTAssertEqual(search.query, "á")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testSwipe_goesIntoTheSearch_andTheTextHasNoSayInIt() {
        proxy.insertText("hot ")
        for mode in [InputMode.english, .tl] {
            SharedSettings.shared.inputMode = mode
            handler.openEmojiSearch()
            let question = handler.swipeQuestion(about: DrawnSwipe.path("dog"))
            XCTAssertEqual(question.previousWord, "")
            XCTAssertEqual(question.composition, "")
            swipe("red", "ted")
            swipe("heart")
            XCTAssertEqual(search.query, "red heart")
            tap(.backspace)
            XCTAssertEqual(search.query, "red")
            XCTAssertEqual(proxy.fullDocument, "hot ")
            XCTAssertNil(handler.swipeAlternatives.current)
            handler.leaveEmojiSearch()
        }
    }

    /// A finger that slides from Shift or 123 types where it lifts.
    func testSlide_goesIntoTheSearch() {
        handler.openEmojiSearch()
        for (start, target) in [(KeyboardAction.shift(.lowercased), "D"), (.keyboardType(.numeric), "1")] {
            let key = KeyMap.Key(action: start, shape: KeyShape(CGRect(x: 0, y: 0, width: 40, height: 50)))
            let targets = KeyMap(keys: [
                KeyMap.Key(action: .character(target), shape: KeyShape(CGRect(x: 200, y: 0, width: 40, height: 50))),
            ])
            press(start)
            handler.followKeySlide(from: key, to: CGPoint(x: 220, y: 25), on: targets, isLifted: true)
            lift(start)
            handler.lastFingerLeft(isCancelled: false)
            XCTAssertEqual(context.keyboardCase, .lowercased)
            XCTAssertEqual(context.keyboardType, .alphabetic)
        }
        XCTAssertEqual(search.query, "d1")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    // MARK: - Shift

    func testShift_makesNoCapitalsInTheQuery_andIsSpentAsAlways() {
        handler.openEmojiSearch()
        tap(.shift(.lowercased))
        XCTAssertEqual(context.keyboardCase, .uppercased)
        tap(.character("D"))
        XCTAssertEqual(context.keyboardCase, .lowercased)
        tap(.character("o"))
        XCTAssertEqual(search.query, "do")
    }

    func testCapsLockOfTheSearch_endsWithIt() {
        handler.openEmojiSearch()
        tap(.shift(.lowercased))
        tap(.shift(.uppercased))
        XCTAssertEqual(context.keyboardCase, .capsLocked)
        handler.leaveEmojiSearch()
        XCTAssertEqual(context.keyboardCase, .lowercased)
    }

    /// The caret is where a sentence begins, which the letters of the query do not.
    func testSentenceBeforeTheCaret_makesNoCapitals() {
        context.settings.isAutocapitalizationEnabled = true
        startEnglish(with: "Hello. ")
        handler.syncEnglishKeyboardCase()
        XCTAssertEqual(context.keyboardCase, .uppercased, "the text asks for one")
        handler.openEmojiSearch()
        for key in ["d", "o"] {
            tap(.character(key))
            handler.syncEnglishKeyboardCase()
            XCTAssertEqual(context.keyboardCase, .lowercased)
        }
        handler.leaveEmojiSearch()
        handler.syncEnglishKeyboardCase()
        XCTAssertEqual(context.keyboardCase, .uppercased)
    }

    // MARK: - Backspace and Space

    func testHeldBackspace_emptiesTheQuery_andNothingElse() {
        proxy.insertText("one two")
        handler.openEmojiSearch()
        type("red heart")
        press(.backspace)
        XCTAssertEqual(search.query, "red hear")
        hold(.backspace, since: time, until: time + 1)
        XCTAssertEqual(search.query, "red", "five repeats")
        hold(.backspace, since: time - 1, until: time + 4)
        lift(.backspace)
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(proxy.fullDocument, "one two")
    }

    func testBackspaceSlide_takesWordsOfTheQuery_andBringsThemBack() {
        proxy.insertText("one two")
        handler.openEmojiSearch()
        type("big red heart")
        press(.backspace)
        drag(.backspace, left: 60)
        XCTAssertEqual(search.query, "big ")
        drag(.backspace, left: 0)
        XCTAssertEqual(search.query, "big red heart")
        drag(.backspace, left: 40)
        lift(.backspace)
        XCTAssertEqual(search.query, "big red ")
        XCTAssertEqual(proxy.fullDocument, "one two")
    }

    /// A held space bar moves the caret of the document, which has no part in the search.
    func testLongPressOnSpace_movesNoCaret() {
        proxy.insertText("one two")
        handler.openEmojiSearch()
        press(.space)
        longPress(.space)
        XCTAssertFalse(context.isSpacebarDragGestureActive)
        drag(.space, left: 50)
        lift(.space)
        XCTAssertEqual(search.query, " ")
        XCTAssertEqual(proxy.documentContextBeforeInput, "one two")
    }

    // MARK: - Picking

    func testReturn_writesTheBestEmoji_andKeepsTheSearchOpen() {
        handler.openEmojiSearch()
        tap(.primary(.return))
        type("do")
        tap(.primary(.return))
        XCTAssertEqual(proxy.fullDocument, "", "nothing is found yet")
        type("g")
        tap(.primary(.return))
        tap(.primary(.return))
        XCTAssertEqual(proxy.fullDocument, "🐶🐶")
        XCTAssertEqual(search.query, "dog")
        XCTAssertTrue(search.isOpen)
    }

    /// The emoji that is found goes in like one of the emoji keyboard: in one turn with the composition before it.
    func testPick_commitsTheCompositionUnderWay_asTheEmojiKeyboardDoes() {
        var documents: [String] = []
        for isSearching in [false, true] {
            proxy.reset()
            context.keyboardType = .alphabetic
            type("tai5")
            XCTAssertEqual(composition, "tai5")
            let text = proxy.fullDocument
            context.keyboardType = .emojis
            if isSearching {
                handler.openEmojiSearch()
                type("dog")
                XCTAssertEqual(proxy.fullDocument, text)
                XCTAssertEqual(composition, "tai5")
            }
            proxy.mergesTurn = true
            if isSearching {
                handler.writeFoundEmoji("🐶", of: Self.dog)
            } else {
                controller.emojiDidSelect("🐶")
            }
            proxy.endTurn()
            XCTAssertFalse(handler.composingManager.isComposing)
            documents.append(proxy.fullDocument)
        }
        XCTAssertEqual(documents, ["tâi🐶", "tâi🐶"])
    }

    func testPick_ofASkinTone_isNotedForTheRecentOnes() {
        var recent: [String] = []
        handler.noteRecentEmoji = { emoji, found in
            XCTAssertEqual(found, Self.hand)
            recent.append(emoji)
        }
        handler.openEmojiSearch()
        search.showSkinTones(of: Self.hand)
        handler.writeFoundEmoji("👋🏽", of: Self.hand)
        XCTAssertEqual(recent, ["👋🏽"])
        XCTAssertEqual(proxy.fullDocument, "👋🏽")
        XCTAssertNil(search.toned)
        XCTAssertTrue(search.isOpen)
    }

    // MARK: - Ending

    func testCross_goesBackToTheEmojiKeyboard_withTheCompositionStillUnderWay() {
        context.keyboardType = .alphabetic
        type("tai")
        context.keyboardType = .emojis
        handler.openEmojiSearch()
        type("dog")
        handler.leaveEmojiSearch()
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(context.keyboardType, .emojis)
        XCTAssertEqual(composition, "tai")

        context.keyboardType = .alphabetic
        tap(.character("5"))
        XCTAssertEqual(composition, "tai5", "the keys write into the text again")
        XCTAssertEqual(proxy.fullDocument, "tâi")
    }

    func testCross_goesBackFromTheSkinTonesFirst() {
        handler.openEmojiSearch()
        type("dog")
        search.showSkinTones(of: Self.hand)
        handler.leaveEmojiSearch()
        XCTAssertNil(search.toned)
        XCTAssertTrue(search.isOpen)
        XCTAssertEqual(search.query, "dog")
        XCTAssertEqual(context.keyboardType, .alphabetic)
        handler.leaveEmojiSearch()
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(context.keyboardType, .emojis)
    }

    func testEmojiKey_endsTheSearch() {
        handler.openEmojiSearch()
        type("dog")
        tap(.keyboardType(.emojis))
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(context.keyboardType, .emojis)
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testOtherPageKeys_keepTheSearchOpen_andAMarkComesBackToTheLetters() {
        handler.openEmojiSearch()
        tap(.keyboardType(.numeric))
        XCTAssertEqual(context.keyboardType, .numeric)
        tap(.character("1"))
        XCTAssertEqual(context.keyboardType, .numeric)
        tap(.space)
        handler.lastFingerLeft(isCancelled: false)
        XCTAssertEqual(context.keyboardType, .alphabetic)
        XCTAssertEqual(search.query, "1 ")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testKeyboardGoesAway_endsTheSearch() {
        handler.openEmojiSearch()
        type("dog")
        controller.cleanupInputState()
        XCTAssertFalse(search.isOpen)
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// One finger taps the cross while another is still on a letter or the space bar: what was begun in the search must
    /// not reach the text.
    func testKeysHeldAtTheEnd_writeNothing() {
        proxy.insertText("one two")
        handler.openEmojiSearch()
        press(.character("d"))
        handler.leaveEmojiSearch()
        lift(.character("d"))
        XCTAssertEqual(proxy.fullDocument, "one two")
        XCTAssertFalse(handler.composingManager.isComposing)

        handler.openEmojiSearch()
        press(.space)
        handler.beginSpaceFlick()
        lift(.space)
        handler.leaveEmojiSearch()
        handler.endSpaceFlick(isFlick: false)
        XCTAssertEqual(proxy.fullDocument, "one two", "the space that waited for the flick")
    }

    /// Nor may a Backspace that was pressed for the query go on with the text.
    func testBackspaceHeldAtTheEnd_deletesNothing() {
        proxy.insertText("one two")
        handler.openEmojiSearch()
        type("dog")
        press(.backspace)
        handler.leaveEmojiSearch()
        hold(.backspace, since: time, until: time + 3)
        drag(.backspace, left: 80)
        lift(.backspace)
        XCTAssertEqual(proxy.fullDocument, "one two")
    }

    func testSwipeUnderWayAtTheEnd_writesNothing() {
        handler.openEmojiSearch()
        var writes: [Bool] = []
        press(.character("d"))
        handler.beginSwipeTyping { [unowned self] isWritten in
            writes.append(isWritten)
            handler.endSwipeTyping(.abandoned)
        }
        handler.leaveEmojiSearch()
        lift(.character("d"))
        XCTAssertEqual(writes, [false])
        XCTAssertEqual(proxy.fullDocument, "")
    }

    /// The first of the two keys that shape the keyboard together waits for what comes of the other one.
    func testPostponedKeyAtTheEnd_writesNothing() {
        handler.shapingPair.keys = [.character("d"), .character("j")]
        handler.openEmojiSearch()
        press(.character("d"))
        press(.character("j"))
        handler.leaveEmojiSearch()
        lift(.character("d"))
        lift(.character("j"))
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    /// A finger has slid from 123 to a mark, which it types where it lifts.
    func testSlideUnderWayAtTheEnd_writesNothing() throws {
        let page = KeyMap.Key(action: .keyboardType(.numeric), shape: KeyShape(CGRect(x: 0, y: 0, width: 40, height: 50)))
        let marks = KeyMap(keys: [
            KeyMap.Key(action: .character("?"), shape: KeyShape(CGRect(x: 200, y: 0, width: 40, height: 50))),
        ])
        handler.openEmojiSearch()
        press(page.action)
        handler.followKeySlide(from: page, to: CGPoint(x: 220, y: 25), on: marks, isLifted: false)
        XCTAssertEqual(try XCTUnwrap(handler.keySlide).target?.action, .character("?"))
        handler.leaveEmojiSearch()
        handler.followKeySlide(from: page, to: CGPoint(x: 220, y: 25), on: marks, isLifted: true)
        lift(page.action)
        XCTAssertEqual(proxy.fullDocument, "")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    func testCalloutOpenAtTheEnd_closes() {
        SharedSettings.shared.keyboardLayoutType = .qwerty
        handler.openEmojiSearch()
        press(.character("a"))
        longPress(.character("a"))
        XCTAssertFalse(controller.state.calloutContext.secondaryActions.isEmpty)
        handler.leaveEmojiSearch()
        XCTAssertTrue(controller.state.calloutContext.secondaryActions.isEmpty)
        lift(.character("a"))
        XCTAssertEqual(proxy.fullDocument, "")
    }

    // MARK: - Other input modes

    /// Another input mode would drop the composition, so it is committed first, as everywhere.
    func testInputModeKeys_commitTheComposition_andKeepTheSearchOpen() async throws {
        context.keyboardType = .alphabetic
        type("tai5")
        context.keyboardType = .emojis
        handler.openEmojiSearch()
        tap(.goodTaigiEnglish)
        XCTAssertEqual(SharedSettings.shared.inputMode, .english)
        XCTAssertEqual(proxy.fullDocument, "tâi")
        XCTAssertFalse(handler.composingManager.isComposing)
        tap(.goodTaigi)
        XCTAssertEqual(SharedSettings.shared.inputMode, .tl)
        // The page turns a moment later.
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(context.keyboardType, .alphabetic)
        type("dog")
        XCTAssertEqual(search.query, "dog")
        XCTAssertEqual(proxy.fullDocument, "tâi")
    }

    func testSpaceFlick_commitsTheComposition() {
        context.keyboardType = .alphabetic
        type("tai5")
        handler.openEmojiSearch()
        handler.commitCompositionForSpaceFlick()
        XCTAssertEqual(proxy.fullDocument, "tâi")
        XCTAssertFalse(handler.composingManager.isComposing)
    }

    // MARK: - Everything at once

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Thousands of gestures in any order, among them such as no finger makes, and what else may call the handler.
    /// Only a pick may write, and here nothing is found.
    func testGesturesInAnyOrder_neverReachTheText() {
        handler.emojiSearch = EmojiSearch { _, then in
            then([])
            return DispatchWorkItem {}
        }
        let letters = ["a", "k", "t", "o͘", "ⁿ", "ㄍ", "ˋ", "2", "-", "，", ".", "“", CustomLayout.cycleKey]
        let keys: [KeyboardAction] = letters.map { .character($0) } + [
            .space, .backspace, .primary(.return), .primary(.search), .shift(.lowercased), .shift(.uppercased),
            .capsLock, .keyboardType(.numeric), .keyboardType(.symbolic), .keyboardType(.alphabetic),
            .custom(named: "translate"), .characterMargin("a"), .none,
        ]
        for (mode, seed) in zip(InputMode.allCases, 1...) {
            var random = SeededGenerator(state: UInt64(seed))
            SharedSettings.shared.inputMode = mode
            SharedSettings.shared.isSpacePickEnabled = true
            context.settings.isAutocapitalizationEnabled = true
            handler.composingManager.bumpGeneration()
            proxy.reset()
            context.keyboardType = .alphabetic
            proxy.insertText("one two. ")
            if mode != .english {
                type(mode == .tps ? "ㄉㄞ" : "tai")
            }
            let (text, composition) = (proxy.fullDocument, composition)
            XCTAssertEqual(composition.isEmpty, mode == .english)
            handler.openEmojiSearch()
            for step in 1 ... 3000 {
                let key = keys.randomElement(using: &random)!
                time += .random(in: 0 ... 0.4, using: &random)
                switch Int.random(in: 0 ..< 16, using: &random) {
                case 0 ..< 4: press(key)
                case 4 ..< 7: lift(key)
                case 7 ..< 9: tap(key)
                case 9: longPress(key)
                case 10: handler.handle(.repeatPress, on: key)
                case 11: drag(key, left: .random(in: -20 ... 120, using: &random))
                case 12: swipe("tai", "dog")
                case 13: handler.handle(AutocompleteSuggestion(text: "台"))
                case 14: controller.emojiKeyboardShouldDeleteBackward()
                default: handler.handle(key)
                }
                guard proxy.fullDocument == text, self.composition == composition else {
                    XCTFail("\(mode): gesture \(step), \(key), wrote “\(proxy.fullDocument)” “\(self.composition)”")
                    return
                }
            }
            XCTAssertTrue(search.isOpen)
            XCTAssertGreaterThan(search.query.count, 0, "\(mode): the keys do write")

            handler.leaveEmojiSearch()
            XCTAssertEqual(proxy.fullDocument, text)
        }
    }

    /// Up to three fingers play on the keys of one search after another, which ends at any moment. None of them may write
    /// into the text, before or after.
    func testFingersInAnyOrder_neverReachTheText_howeverTheSearchEnds() {
        let keys: [KeyboardAction] = "dogheart".map { .character(String($0)) } + [
            .space, .backspace, .shift(.lowercased), .keyboardType(.numeric), .keyboardType(.alphabetic),
        ]
        for (mode, seed) in zip(InputMode.allCases, 11...) {
            var random = SeededGenerator(state: UInt64(seed))
            SharedSettings.shared.inputMode = mode
            handler.composingManager.bumpGeneration()
            proxy.reset()
            proxy.insertText("one two")
            context.keyboardType = .emojis
            var fingers: [(key: KeyboardAction, since: TimeInterval)] = []
            var ends = 0
            for step in 1 ... 4000 {
                time += .random(in: 0 ... 0.3, using: &random)
                let finger = fingers.indices.randomElement(using: &random)
                switch Int.random(in: 0 ..< 12, using: &random) {
                case _ where !search.isOpen && finger == nil:
                    handler.openEmojiSearch()
                case 0 ..< 5:
                    let free = keys.filter { key in !fingers.contains { $0.key == key } }
                    guard search.isOpen, fingers.count < 3, let key = free.randomElement(using: &random) else { continue }
                    press(key)
                    fingers.append((key, time))
                case 5 ..< 8:
                    guard let finger else { continue }
                    lift(fingers.remove(at: finger).key)
                    if fingers.isEmpty {
                        handler.lastFingerLeft(isCancelled: false)
                    }
                case 8:
                    guard let finger, time - fingers[finger].since > 0.5 else { continue }
                    handler.handle(.longPress, on: fingers[finger].key)
                case 9:
                    guard let finger, time - fingers[finger].since > 0.6 else { continue }
                    handler.handle(.repeatPress, on: fingers[finger].key)
                case 10:
                    guard let finger else { continue }
                    drag(fingers[finger].key, left: .random(in: -10 ... 100, using: &random))
                default:
                    guard search.isOpen, Int.random(in: 0 ..< 8, using: &random) == 0 else { continue }
                    ends += 1
                    switch ends % 3 {
                    case 0: handler.leaveEmojiSearch()
                    case 1: handler.closeEmojiSearch()
                    default: tap(.keyboardType(.emojis))
                    }
                }
                guard proxy.fullDocument == "one two", composition.isEmpty else {
                    XCTFail("\(mode): step \(step) of \(ends) searches wrote “\(proxy.fullDocument)”")
                    return
                }
            }
            XCTAssertGreaterThan(ends, 20)
            handler.closeEmojiSearch()
            handler.lastFingerLeft(isCancelled: true)
        }
    }

    private func swipe(_ words: String...) {
        handler.writeSwipedWords(words.map { RustEngineBridge.TouchReading(word: $0, probability: 0.5) })
    }
}
