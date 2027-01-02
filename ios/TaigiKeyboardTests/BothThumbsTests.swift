import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// One word of both thumbs on a keyboard in two halves, from the touches to the text, with what the engine makes of
/// them. `SwipeTouchesTests` has the decisions one by one.
@MainActor
final class BothThumbsTests: KeyTouchTestCase {
    private var restoreSplitKeyboard: () -> Void = {}

    override func setUp() async throws {
        try await super.setUp()
        let isSplitKeyboardShown = SharedSettings.shared.isSplitKeyboardShown
        restoreSplitKeyboard = { SharedSettings.shared.isSplitKeyboardShown = isSplitKeyboardShown }
        SharedSettings.shared.isSplitKeyboardShown = true
        surface.keys = DrawnSwipe.halves
        hasTurns = true
    }

    override func tearDown() async throws {
        restoreSplitKeyboard()
        try await super.tearDown()
    }

    // MARK: - Thumbs

    /// From when on the main thread was busy with something else, and hears in one turn of all that happens.
    private enum Late {
        case never
        case fromTheFirstLift
        case fromTheStart
    }

    /// Draws `word` as `ThumbedWord` has it. The thumbs stay where they are at the end where `lifts` is false.
    private func swipe(_ word: String, order: Order = .touchFirst, late: Late = .never, lifts: Bool = true) {
        let steps = ThumbedWord(word, place: place(of:isRight:)).steps
        let start = time
        var thumbs: [Bool: (finger: Finger, start: CGPoint)] = [:]
        for step in steps where step.event != .up || lifts {
            time = start + step.time
            if late == .fromTheStart || late == .fromTheFirstLift && step.event == .up {
                hasTurns = false
                proxy.mergesTurn = true
            }
            switch step.event {
            case .down:
                thumbs[step.isRight] = (down(at: step.point, on: .character(String(step.key)), order: order), step.point)
            case .move:
                move(thumbs[step.isRight]!.finger, to: step.point, at: time)
            case .up:
                let (finger, start) = thumbs[step.isRight]!
                lift(finger, from: step.key, isNear: step.point == start, order: order)
            }
        }
        if late != .never {
            proxy.endTurn()
            hasTurns = true
        }
    }

    private func lift(_ finger: Finger, from key: Character, isNear: Bool, order: Order) {
        finger.time = time
        if order == .touchFirst {
            recognizer.touchesEnded([finger], with: UIEvent())
        }
        if isNear {
            handler.handle(.release, on: .character(String(key)))
        }
        handler.handle(.end, on: .character(String(key)))
        if order == .keyFirst {
            recognizer.touchesEnded([finger], with: UIEvent())
        }
        endTurn()
    }

    /// The thumbs tap the letters of `text` in turns, so fast that each comes down before the other has lifted, and slide
    /// onto the next key as they do. Two letters of one half are tapped one after the other.
    private func typeFast(_ text: String, order: Order) {
        var last: (finger: Finger, key: Character, half: KeyboardHalves.Half)?
        let halves = KeyboardHalves(of: surface.keys, bend: surface.bend)!
        func lift() {
            guard let (finger, key, _) = last else { return }
            time += 0.015
            move(finger, to: CGPoint(x: finger.point.x + 45, y: finger.point.y - 4), at: time)
            time += 0.005
            finger.time = time
            up(finger, from: key)
            last = nil
        }
        for letter in text {
            let half: KeyboardHalves.Half = halves.has(String(letter), on: .left) ? .left : .right
            if last?.half == half {
                lift()
            }
            time += 0.05
            let point = place(of: letter, isRight: half == .right)
            let finger = down(at: point, on: .character(String(letter)), order: order)
            lift()
            last = (finger, letter, half)
        }
        lift()
    }

    /// The middle of the key of `letter`, of one on both halves that of the right one or the left one.
    private func place(of letter: Character, isRight: Bool) -> CGPoint {
        guard let bend = surface.bend else {
            return DrawnSwipe.center(of: letter, on: isRight ? surface.keys.reversed() : surface.keys)
        }
        let places = bend.rows.joined().filter { $0.id == String(letter) }.map(\.center)
        return (isRight ? places.last : places.first)!
    }

    private func bendIntoTheFan() {
        SharedSettings.shared.isSplitKeyboardShown = false
        handler.hasTwinKeys = true
        surface.keys = DrawnSwipe.qwerty
        surface.bend = DrawnSwipe.fan
    }

    /// What is in the document, or in the composition.
    private var text: String {
        SharedSettings.shared.inputMode == .english ? proxy.fullDocument : handler.composingManager.rawInput
    }

    private func startTaigi(_ inputMode: InputMode = .tl) {
        handler.composingManager.bumpGeneration()
        proxy.reset()
        SharedSettings.shared.inputMode = inputMode
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: inputMode)))
        // The keyboard hears of new settings in a later turn.
        settle()
    }

    // MARK: - One word

    func testBothThumbs_writeOneWord() {
        for order in Order.allCases {
            for (drawn, word) in [
                ("sOMetHINg", "something"), ("wOrK", "work"), ("PeOPLe", "people"), ("tHINK", "think"),
                ("aNd", "and"), ("wItH", "with"), ("frOM", "from"), ("Hat", "hat"), ("tHe", "the"),
                ("fOr", "for"), ("Her", "her"), ("KeeP", "keep"), ("gOOd", "good"), ("wILL", "will"),
            ] {
                startEnglish()
                time += 1
                swipe(drawn, order: order)
                settle()
                XCTAssertEqual(text, "\(word) ", "\(order)")
            }
        }
    }

    func testBothThumbs_onTheFan_writeOneWord() {
        bendIntoTheFan()
        for order in Order.allCases {
            for (drawn, word) in [
                ("sOMetHINg", "something"), ("wOrK", "work"), ("frOM", "from"), ("Hat", "hat"), ("gIve", "give"),
            ] {
                startEnglish()
                time += 1
                swipe(drawn, order: order)
                settle()
                XCTAssertEqual(text, "\(word) ", "\(order)")
            }
        }
    }

    func testBothThumbs_writeOneWordInTaigi() {
        for (inputMode, drawn, word) in [
            (InputMode.tl, "taI", "tai"), (.tl, "gUa", "gua"), (.tl, "LaNg", "lang"), (.tl, "IaU", "iau"), (.poj, "gOa", "goa"),
        ] {
            startTaigi(inputMode)
            time += 1
            swipe(drawn)
            settle()
            XCTAssertEqual(text, word)
            time += 1
            swipe(drawn)
            settle()
            XCTAssertEqual(text, "\(word) \(word)", "the next word is its own")
        }
    }

    func testWordsInARow_areKeptApart() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            for word in ["tHe", "wOrK", "wItH", "PeOPLe"] {
                swipe(word, order: order)
                time += 0.3
            }
            settle()
            XCTAssertEqual(text, "the work with people ", "\(order)")
        }
    }

    /// The word of the first thumb stands from its lift on, and gives way.
    func testOtherThumbJustAfterTheFirst_goesOnWithItsWord() {
        for order in Order.allCases {
            startEnglish(with: "He is ")
            let first = down(on: "f", order: order)
            draw(first, over: "fr")
            time += 0.05
            upFarAway(first, from: .character("f"))
            let wordOfOne = text
            XCTAssertTrue(wordOfOne.hasPrefix("He is f"), wordOfOne)
            XCTAssertTrue(wordOfOne.hasSuffix(" "), wordOfOne)
            time += 0.1
            swipe("OM", order: order)
            settle()
            XCTAssertEqual(text, "He is from ", "\(order)")
        }
    }

    /// What the turn has written of the word already gives way to it in the next one.
    func testMainThreadThatIsLate_writesOneWord() {
        for order in Order.allCases {
            for late in [Late.fromTheFirstLift, .fromTheStart] {
                for (drawn, word) in [
                    ("wOrK", "work"), ("sOMetHINg", "something"), ("PeOPLe", "people"), ("wHat", "what"), ("sHe", "she"),
                    ("Hat", "hat"), ("frOM", "from"), ("NOw", "now"), ("HOMe", "home"), ("wILL", "will"),
                ] {
                    startEnglish(with: "my ")
                    time += 1
                    swipe(drawn, order: order, late: late)
                    settle()
                    XCTAssertEqual(text, "my \(word) ", "\(order) \(late)")
                }
                for (drawn, word) in [("KaM", "kam"), ("IaU", "iau"), ("gUa", "gua")] {
                    startTaigi()
                    time += 1
                    swipe(drawn, order: order, late: late)
                    settle()
                    XCTAssertEqual(text, word, "\(order) \(late)")
                }
            }
        }
    }

    /// A host may get what one turn deletes ahead of what it inserts: a letter of this turn cannot give way in it.
    func testLetterOfThisTurn_standsForNoWordInIt() {
        for order in Order.allCases {
            startEnglish(with: "my ")
            time += 1
            let tapped = down(on: "h", order: order)
            time += 0.05
            up(tapped, from: "h")
            let drawn = down(on: "a", order: order)
            draw(drawn, over: "at")
            XCTAssertEqual(handler.standingTextOfOneWord?.text, "h")
            handler.noteWrittenInThisTurn()
            XCTAssertNil(handler.standingTextOfOneWord)
            settle()
            XCTAssertEqual(handler.standingTextOfOneWord?.text, "h")
            upFarAway(drawn, from: .character("a"))
            settle()
            XCTAssertEqual(text, "my hat ")
        }
    }

    /// Later it begins the next word, as on any keyboard.
    func testOtherThumbLongAfterTheFirst_beginsAWord() {
        swipe("after")
        time += 0.3
        swipe("HIM")
        settle()
        XCTAssertEqual(text, "after him ")
    }

    /// Soon after as well, where the two make no word.
    func testTwoWordsOfOneThumbEach_areWrittenAsSuch() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            swipe("after", order: order)
            time += 0.1
            swipe("HIM", order: order)
            settle()
            XCTAssertEqual(text, "after him ", "\(order)")
        }
    }

    /// The second thumb comes down before the first one has lifted: each word is there when its own thumb lifts.
    func testTwoWordsThatOverlap_areEachWrittenAtTheirLift() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "a", order: order)
            draw(first, over: "after")
            let second = down(on: "h", order: order)
            move(second, to: center(of: "h"), at: time + 0.03)
            first.time = time
            upFarAway(first, from: .character("a"))
            XCTAssertEqual(text, "after ", "\(order)")
            draw(second, over: "him")
            upFarAway(second, from: .character("h"))
            settle()
            XCTAssertEqual(text, "after him ", "\(order)")
        }
    }

    /// Nor does the first word wait where the turn that brings its lift has the other thumb begin.
    func testSecondWordBegunInTheTurnOfTheFirstLift_letsTheFirstOneBeWritten() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "a", order: order)
            draw(first, over: "after")
            time += 0.05
            hasTurns = false
            upFarAway(first, from: .character("a"))
            time += 0.05
            let second = down(on: "h", order: order)
            draw(second, over: "hi")
            hasTurns = true
            endTurn()
            XCTAssertEqual(text, "after ", "\(order)")
            move(second, to: center(of: "m"), at: time + 0.15)
            second.time = time
            upFarAway(second, from: .character("h"))
            settle()
            XCTAssertEqual(text, "after him ", "\(order)")
        }
    }

    /// Two more fingers come down before KeyboardKit reports the key of either, and the first of them ends the swipe.
    func testTwoFingersAtOnceDuringASwipe_letItsWordBeWritten() {
        for isSameTurn in [false, true] {
            startEnglish()
            time += 1
            let first = down(on: "a")
            draw(first, over: "after")
            hasTurns = !isSameTurn
            _ = down(at: center(of: "s"), on: nil)
            _ = down(at: center(of: "l"), on: nil)
            hasTurns = true
            settle()
            XCTAssertEqual(text, "after ", "\(isSameTurn)")
            swipes.forgetTouch()
        }
    }

    func testOneThumbAcrossTheGap_writesTheWholeWord() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let finger = down(on: "h", order: order)
            draw(finger, over: "hello")
            XCTAssertEqual(text, "")
            upFarAway(finger, from: .character("h"))
            XCTAssertEqual(text, "hello ", "\(order)")
            // The other one begins the next word at once.
            time += 0.05
            swipe("after", order: order)
            settle()
            XCTAssertEqual(text, "hello after ", "\(order)")
        }
    }

    /// Shift counts for the word and not for what it is made of.
    func testCapital_isTheWordsOwn() {
        tap(.shift(.lowercased))
        swipe("Hat")
        settle()
        XCTAssertEqual(text, "Hat ")
        XCTAssertEqual(controller.state.keyboardContext.keyboardCase, .lowercased)
        tap(.shift(.lowercased))
        swipe("frOM")
        settle()
        XCTAssertEqual(text, "Hat From ")
    }

    // MARK: - Taps and the other thumb

    /// Its letter is there at once, as of any tap, and goes into the word of both.
    func testTapBeforeTheSwipe_isPartOfTheWord() {
        for order in Order.allCases {
            startEnglish(with: "my ")
            time += 1
            let first = down(on: "h", order: order)
            time += 0.08
            first.time = time
            up(first, from: "h")
            XCTAssertEqual(text, "my h", "\(order)")
            time += 0.03
            swipe("at", order: order)
            settle()
            XCTAssertEqual(text, "my hat ", "\(order)")
        }
    }

    /// Nothing is written before the swipe is over.
    func testTapDuringTheSwipe_isPartOfTheWord() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "w", order: order)
            move(first, to: center(of: "e"), at: time + 0.15)
            swipe("I", order: order)
            XCTAssertEqual(text, "", "\(order)")
            time += 0.05
            move(first, to: center(of: "t"), at: time + 0.15)
            swipe("H", order: order)
            XCTAssertEqual(text, "", "\(order)")
            first.time = time
            upFarAway(first, from: .character("w"))
            settle()
            XCTAssertEqual(text, "with ", "\(order)")
        }
    }

    /// A finger taps its key however it moves about there.
    func testTapWithAMoveBeforeTheSwipe_isPartOfTheWord() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "h", order: order)
            move(first, to: CGPoint(x: first.point.x - 20, y: first.point.y), at: time + 0.08)
            up(first, from: "h")
            XCTAssertEqual(text, "h", "\(order)")
            time += 0.2
            swipe("at", order: order)
            settle()
            XCTAssertEqual(text, "hat ", "\(order)")
        }
    }

    /// What stands gives way to the word of both, so that one comes after the word before it.
    func testWordBefore_isNotTheOneThatGivesWay() throws {
        startEnglish(with: "my ")
        time += 1
        let first = down(on: "h")
        time += 0.08
        first.time = time
        up(first, from: "h")
        time += 0.03
        let second = down(on: "a")
        draw(second, over: "at")
        let question = try handler.swipeQuestion(about: XCTUnwrap(handler.swipeTouches.newestPath))
        XCTAssertEqual(question.previousWord, "my")
        XCTAssertEqual(question.thumbs?.standingText, "h")
        XCTAssertEqual(question.thumbs?.touches.count, 2)
    }

    /// The letters in front of it were typed long before. What stands is the end of a longer word then, and the swipe is
    /// read by itself.
    func testTapInsideAWord_staysWithTheLettersBeforeIt() {
        for (inputMode, typed, tap, swiped, all) in [
            (InputMode.english, "w", Character("h"), "at", "wh at "), (.tl, "k", "u", "at", "ku at"),
        ] {
            if inputMode == .english {
                startEnglish(with: typed)
            } else {
                startTaigi()
                self.tap(.character(typed))
            }
            time += 1
            let finger = down(on: tap)
            time += 0.08
            finger.time = time
            up(finger, from: tap)
            XCTAssertEqual(text, typed + String(tap))
            time += 0.03
            swipe(swiped)
            settle()
            XCTAssertEqual(text, all)
        }
    }

    /// KeyboardKit may report the lift of a tap when the word with its letter is written.
    func testKeyReleasedAfterTheWord_typesItsLetterNoMore() {
        time += 1
        let first = down(on: "w")
        move(first, to: center(of: "e"), at: time + 0.15)
        swipe("I")
        time += 0.05
        move(first, to: center(of: "t"), at: time + 0.15)
        let second = down(on: "h")
        time += 0.06
        (first.time, second.time) = (time, time)
        recognizer.touchesEnded([first, second], with: UIEvent())
        endTurn()
        XCTAssertEqual(text, "with ")
        lift(.character("h"))
        handler.handle(.end, on: .character("w"))
        settle()
        XCTAssertEqual(text, "with ")
    }

    /// The other thumb is there before the first one has moved, whose key types its letter then. No swipe types the key
    /// it starts on.
    func testLetterTypedBeforeItsFingerSwiped_isTakenBack() {
        for (inputMode, keys, word) in [
            (InputMode.english, (first: "wer", second: "ok"), "work "), (.tl, (first: "gfda", second: "u"), "gua"),
        ] {
            for order in Order.allCases {
                if inputMode == .english {
                    startEnglish(with: "my ")
                } else {
                    startTaigi()
                }
                let before = text
                time += 1
                let first = down(on: keys.first.first!, order: order)
                time += 0.04
                let second = down(on: keys.second.first!, order: order)
                XCTAssertEqual(text, before + keys.first.prefix(1), "\(order)")
                time += 0.1
                for letter in keys.first.dropFirst() {
                    move(first, to: center(of: letter), at: time + 0.1)
                }
                XCTAssertEqual(text, before, "\(order)")
                for letter in keys.second.dropFirst() {
                    move(second, to: center(of: letter), at: time + 0.15)
                }
                second.time = time
                up(second, from: keys.second.first!)
                first.time = time
                upFarAway(first, from: .character(String(keys.first.prefix(1))))
                settle()
                XCTAssertEqual(text, before + word, "\(order)")
            }
        }
    }

    /// The swipe is that of the first finger then. The key under the other one still has its letter to type.
    func testKeyThatRestsWhileTheFirstFingerSwipes_typesItsLetterAtItsLift() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "w", order: order)
            time += 0.04
            let second = down(on: "o", order: order)
            first.time = time
            draw(first, over: "was")
            upFarAway(first, from: .character("w"))
            settle()
            XCTAssertEqual(text, "was ", "\(order)")
            time += 0.1
            second.time = time
            up(second, from: "o")
            settle()
            XCTAssertEqual(text, "was o", "\(order)")
        }
    }

    /// The keys show again what the word begins with, though the host may still report the letter that went.
    func testLetterTakenBack_bringsTheCapitalsBack() {
        let context = controller.state.keyboardContext
        context.settings.isAutocapitalizationEnabled = true
        for reported in [nil, "W"] {
            startEnglish()
            context.keyboardCase = .uppercased
            time += 1
            let first = down(on: "w")
            time += 0.04
            _ = down(on: "o")
            XCTAssertEqual(text, "W")
            XCTAssertEqual(context.keyboardCase, .lowercased)
            proxy.lateContextBeforeInput = reported
            move(first, to: center(of: "e"), at: time + 0.2)
            XCTAssertEqual(text, "")
            XCTAssertEqual(context.keyboardCase, .uppercased, "\(reported ?? "in time")")
            proxy.lateContextBeforeInput = nil
            swipes.forgetTouch()
        }
    }

    /// The first finger moves in the very event that brings the other one: a host that gets the calls of one turn merged
    /// would have a delete take what stood there before.
    func testLetterTypedInTheTurnItsFingerSwiped_isTakenBackInTheNext() {
        for order in Order.allCases {
            startEnglish(with: "my ")
            time += 1
            let first = down(on: "w", order: order)
            time += 0.1
            proxy.mergesTurn = true
            hasTurns = false
            let second = down(on: "o", order: order)
            move(first, to: center(of: "e"), at: time)
            move(first, to: center(of: "r"), at: time)
            proxy.endTurn()
            hasTurns = true
            settle()
            XCTAssertEqual(text, "my ", "\(order)")
            move(second, to: center(of: "k"), at: time + 0.15)
            second.time = time
            upFarAway(second, from: .character("o"))
            first.time = time
            upFarAway(first, from: .character("w"))
            settle()
            XCTAssertEqual(text, "my work ", "\(order)")
        }
    }

    func testFastTyping_isLetterByLetter() {
        let letters = "thequickbrownfoxjumpsoverthelazydog"
        for isFan in [false, true] {
            if isFan {
                bendIntoTheFan()
            }
            for inputMode in [InputMode.english, .tl] {
                for order in Order.allCases {
                    if inputMode == .english {
                        startEnglish()
                    } else {
                        startTaigi()
                    }
                    time += 1
                    typeFast(letters, order: order)
                    settle()
                    let typed = text.replacingOccurrences(of: " ", with: "")
                    XCTAssertEqual(typed, letters, "\(inputMode) \(order), fan: \(isFan)")
                    XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
                }
            }
        }
    }

    /// A letter tapped right behind a word that it makes no other one of.
    func testTapBehindAWord_isTypedAsItIs() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            swipe("after", order: order)
            time += 0.1
            swipe("J", order: order)
            settle()
            XCTAssertEqual(text, "after j", "\(order)")
        }
    }

    // MARK: - Other keys

    /// Whatever else the other thumb presses ends the swipe as on any keyboard.
    func testOtherKeyDuringTheSwipe_comesBehindItsWord() {
        for (key, after) in [(KeyboardAction.space, "after "), (.character(","), "after, ")] {
            for order in Order.allCases {
                startEnglish()
                time += 1
                let first = down(on: "a", order: order)
                draw(first, over: "after")
                let second = down(at: CGPoint(x: 250, y: 190), on: key, order: order)
                XCTAssertEqual(text, "after ", "\(key) \(order)")
                time += 0.05
                second.time = time
                up(second, from: key)
                upFarAway(first, from: .character("a"))
                settle()
                XCTAssertEqual(text, after, "\(key) \(order)")
            }
        }
    }

    func testSpaceAfterTheWord_takesUpItsOwn() {
        swipe("wOrK")
        time += 0.02
        tap(.space)
        settle()
        XCTAssertEqual(text, "work ")
        swipe("tHe")
        settle()
        XCTAssertEqual(text, "work the ")
    }

    func testBackspaceAfterTheWord_takesAllOfItBack() {
        for inputMode in [InputMode.english, .tl] {
            for drawn in ["frOM", "Hat", "sOMetHINg", "taI", "gUa"] {
                if inputMode == .english {
                    startEnglish(with: "He is ")
                } else {
                    startTaigi(); type("kin-")
                }
                let before = text
                time += 1
                swipe(drawn)
                settle()
                XCTAssertNotEqual(text, before, drawn)
                time += 0.2
                tap(.backspace)
                XCTAssertEqual(text, before, "\(inputMode) \(drawn)")
            }
        }
    }

    /// The space that the first thumb's word wrote in front of itself goes with the longer one.
    func testBackspaceAfterAWordThatGaveWay_takesAllOfItBack() {
        for (inputMode, before, drawn, rest, word) in [
            (InputMode.english, "He is", "fr", "OM", "He is from "), (.tl, "gua", "se", "H", "gua seh"),
        ] {
            if inputMode == .english {
                startEnglish(with: before)
            } else {
                startTaigi(); type(before)
            }
            time += 1
            let first = down(on: drawn.first!)
            draw(first, over: drawn)
            upFarAway(first, from: .character(String(drawn.first!)))
            XCTAssertTrue(text.hasPrefix(before + " "), text)
            time += 0.1
            swipe(rest)
            settle()
            XCTAssertEqual(text, word)
            time += 0.2
            tap(.backspace)
            XCTAssertEqual(text, before)
        }
    }

    /// Who draws it again means another one.
    func testWordTakenBack_isNotWrittenAgain() {
        swipe("sON")
        XCTAssertEqual(text, "soon ")
        time += 0.2
        tap(.backspace)
        swipe("sON")
        settle()
        XCTAssertEqual(text, "son ")
    }

    func testBackspaceWhileBothDraw_writesNothingAndDeletesNothing() {
        for order in Order.allCases {
            startEnglish(with: "say ")
            time += 1
            let first = down(on: "w", order: order)
            draw(first, over: "we")
            let second = down(on: "o", order: order)
            draw(second, over: "ok")
            let third = down(at: CGPoint(x: 380, y: 200), on: .backspace, order: order)
            up(third, from: .backspace)
            upFarAway(first, from: .character("w"))
            upFarAway(second, from: .character("o"))
            settle()
            XCTAssertEqual(text, "say ", "\(order)")
            XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
            time += 1
            swipe("wOrK", order: order)
            XCTAssertEqual(text, "say work ", "\(order)")
        }
    }

    /// The letter under the thumb that rests is part of the word of the swipe, and goes with it.
    func testBackspaceWhileOneDrawsAndTheOtherRests_writesNothing() {
        for order in Order.allCases {
            startEnglish(with: "say ")
            time += 1
            let first = down(on: "w", order: order)
            draw(first, over: "we")
            let second = down(on: "o", order: order)
            let third = down(at: CGPoint(x: 380, y: 200), on: .backspace, order: order)
            XCTAssertEqual(text, "say ", "\(order)")
            up(third, from: .backspace)
            up(second, from: "o")
            upFarAway(first, from: .character("w"))
            settle()
            XCTAssertEqual(text, "say ", "\(order)")
        }
    }

    func testFingersTakenByTheSystem_writeNothing() {
        let first = down(on: "w")
        draw(first, over: "we")
        let second = down(on: "o")
        draw(second, over: "ok")
        recognizer.touchesCancelled([first, second], with: UIEvent())
        settle()
        XCTAssertEqual(text, "")
        XCTAssertFalse(TaigiCallouts.isSwipeTypingActive)
    }

    // MARK: - The strip and the trails

    func testStrip_hasTheWordOfBothWhileTheyDraw() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            swipe("wOrK", order: order, lifts: false)
            time += 0.2
            wait { handler.swipeReader.preview.cells.first == "work" }
            XCTAssertEqual(text, "")
            swipes.forgetTouch()
            XCTAssertEqual(handler.swipeReader.preview.cells, [])
        }
    }

    /// Nobody tells of a finger that does not move, but it is down all the same. What the strip says while it rests is what
    /// is written when it lifts.
    func testStripAndWord_haveTheLetterTappedWhileTheOtherThumbRests() {
        for order in Order.allCases {
            startEnglish()
            time += 1
            let first = down(on: "w", order: order)
            move(first, to: center(of: "e"), at: time + 0.15)
            swipe("I", order: order)
            time += 0.05
            move(first, to: center(of: "t"), at: time + 0.15)
            time += 0.2
            swipe("H", order: order)
            time += 0.2
            wait { handler.swipeReader.preview.cells.first == "with" }
            first.time = time
            upFarAway(first, from: .character("w"))
            settle()
            XCTAssertEqual(text, "with ", "\(order)")
        }
    }

    /// It shows the word as it will be written: with the capital of the letter that stands.
    func testStrip_hasTheCapitalOfTheLetterBeforeTheSwipe() {
        tap(.shift(.lowercased))
        time += 1
        let first = down(on: "h")
        time += 0.08
        first.time = time
        up(first, from: "h")
        XCTAssertEqual(text, "H")
        time += 0.03
        swipe("at", lifts: false)
        time += 0.2
        wait { handler.swipeReader.preview.cells.first == "Hat" }
    }

    /// Shift counts for the first of two words.
    func testStrip_hasTheSecondWordInSmallLetters() {
        tap(.shift(.lowercased))
        time += 1
        let first = down(on: "a")
        draw(first, over: "after")
        let second = down(on: "h")
        draw(second, over: "him")
        time += 0.2
        wait { handler.swipeReader.preview.cells.first == "him" }
        XCTAssertEqual(text, "")
    }

    /// The one that lifted has its word, and the strip that of the other one, which need not move for it. Both are read
    /// together, or each by itself once the first one has gone over to the other half.
    func testStrip_hasTheWordOfTheThumbThatStillDraws() {
        for (ownHalf, otherHalf, stays) in [("after", "", "him"), ("at", "om", "in")] {
            startEnglish()
            time += 1
            let first = down(on: "a")
            draw(first, over: ownHalf)
            let second = down(on: stays.first!)
            draw(second, over: stays)
            first.time = time
            draw(first, over: ownHalf.suffix(1) + otherHalf)
            upFarAway(first, from: .character("a"))
            XCTAssertEqual(text, ownHalf + otherHalf + " ")
            time += 0.2
            // Longer than the words of a swipe that is over stay there.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            XCTAssertEqual(handler.swipeReader.preview.cells.first, stays)
            swipes.forgetTouch()
        }
    }

    func testAlternatives_areThoseOfTheWordOfBoth() {
        swipe("wOrK")
        settle()
        XCTAssertEqual(handler.swipeAlternatives.current?.word, "work")
        XCTAssertFalse(handler.swipeAlternatives.current?.alternatives.isEmpty ?? true)
    }

    func testEachThumb_hasItsTrail() {
        func trails() -> [SwipeTypingTrailView] {
            window.subviews.compactMap { $0 as? SwipeTypingTrailView }
        }
        let first = down(on: "w")
        draw(first, over: "we")
        XCTAssertEqual(trails().count, 1)
        let second = down(on: "o")
        draw(second, over: "ok")
        XCTAssertEqual(trails().filter { $0.alpha > 0 }.count, 2)
        first.time = time
        upFarAway(first, from: .character("w"))
        XCTAssertEqual(trails().filter { $0.alpha > 0 }.count, 1, "that of the thumb that still draws")
        swipes.forgetTouch()
        XCTAssertEqual(trails().filter { $0.alpha > 0 }.count, 0)
        swipes.uninstall()
        XCTAssertEqual(trails().count, 0)
    }
}
