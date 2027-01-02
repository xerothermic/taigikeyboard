import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// One word of both thumbs on a keyboard in two halves, from the touches to the text, with what the engine makes of
/// them. `SwipeTouchesTests` has the decisions one by one.
@MainActor
final class BothThumbsTests: KeyTouchTestCase {
    private var restoreSettings: () -> Void = {}

    override func setUp() async throws {
        try await super.setUp()
        let settings = SharedSettings.shared
        let isSplitKeyboardShown = settings.isSplitKeyboardShown
        let isEnglishInTaigiEnabled = settings.isEnglishInTaigiEnabled
        let isHanjiFirst = settings.storedIsHanjiFirst
        let isSpacePickEnabled = settings.isSpacePickEnabled
        restoreSettings = {
            settings.isSplitKeyboardShown = isSplitKeyboardShown
            settings.isEnglishInTaigiEnabled = isEnglishInTaigiEnabled
            settings.storedIsHanjiFirst = isHanjiFirst
            settings.isSpacePickEnabled = isSpacePickEnabled
        }
        settings.isSplitKeyboardShown = true
        surface.keys = DrawnSwipe.halves
        hasTurns = true
    }

    override func tearDown() async throws {
        restoreSettings()
        try await super.tearDown()
    }

    // MARK: - Thumbs

    /// From when on the main thread was busy with something else, and hears in one turn of all that happens.
    private enum Late {
        case never
        case fromTheFirstLift
        case fromTheStart
    }

    /// Draws `word` as `ThumbedWord` has it, and calls `note` after every step. The thumbs stay where they are at the end
    /// where `lifts` is false.
    private func swipe(
        _ word: String,
        order: Order = .touchFirst,
        late: Late = .never,
        lifts: Bool = true,
        then note: (_ time: TimeInterval) -> Void = { _ in },
    ) {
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
            note(time)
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

    /// `hasEnglish`: with English Words in Taigi and Space Picks First Candidate on, and Hanji first.
    private func startTaigi(_ inputMode: InputMode = .tl, hasEnglish: Bool = false, isCorrected: Bool = false) {
        handler.composingManager.bumpGeneration()
        proxy.reset()
        SharedSettings.shared.inputMode = inputMode
        SharedSettings.shared.isEnglishInTaigiEnabled = hasEnglish
        SharedSettings.shared.isTaigiAutocorrectEnabled = isCorrected
        SharedSettings.shared.storedIsHanjiFirst = hasEnglish
        SharedSettings.shared.isSpacePickEnabled = hasEnglish
        XCTAssertTrue(TouchReadingData.loadNow(for: SharedSettings.shared))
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

    /// English Words in Taigi: each word is picked before one of the other language follows it.
    func testBothThumbs_writeWordsOfBothLanguages() {
        for late in [Late.never, .fromTheFirstLift, .fromTheStart] {
            startTaigi(hasEnglish: true)
            time += 1
            swipe("sOMetHINg", late: late)
            settle()
            XCTAssertEqual(text, "something")
            XCTAssertEqual(handler.composingManager.fetchContinuousCandidates().first?.cellScript, .english)
            time += 1
            swipe("gUa", late: late)
            settle()
            XCTAssertEqual(text, "gua")
            XCTAssertEqual(proxy.fullDocument, "something gua", "\(late)")
            time += 1
            swipe("wOrK", late: late)
            settle()
            XCTAssertEqual(text, "work")
            XCTAssertEqual(proxy.fullDocument, "something我work", "\(late)")
        }
    }

    /// PhahTaigi's page has marks where QWERTY has `q`, `w`, `z` and `x`: English words are swiped over them all the same.
    func testEnglishWordsAmongTaigi_passOverTheMarksInPlaceOfLetters() {
        SharedSettings.shared.isSplitKeyboardShown = false
        (surface.keys, surface.otherKeys) = DrawnSwipe.phahTaigi
        func swipe(_ word: String) {
            let path = DrawnSwipe.samples(word)
            let key = surface.touchedPlace(at: path[0].point)!.key.letter
            time += 1
            let finger = down(at: path[0].point, on: .character(key))
            let start = time
            path.dropFirst().forEach { move(finger, to: $0.point, at: start + $0.time) }
            upFarAway(finger, from: .character(key))
            settle()
        }
        // `we` goes no farther than to the letter beside the mark.
        for word in ["with", "show", "new", "what", "zero", "next", "quick", "we"] {
            startTaigi(hasEnglish: true)
            swipe(word)
            XCTAssertEqual(text, word)
            swipe("gua")
            XCTAssertEqual(text, "gua")
            XCTAssertEqual(proxy.fullDocument, "\(word) gua")
        }
        startTaigi()
        swipe("with")
        XCTAssertFalse(text.contains("w"), text)
    }

    /// A finger that slips a little on its way up still types the mark it came down on.
    func testMarkInPlaceOfALetter_isTypedByATapThatSlips() {
        SharedSettings.shared.isSplitKeyboardShown = false
        (surface.keys, surface.otherKeys) = DrawnSwipe.phahTaigi
        startTaigi(hasEnglish: true)
        let place = DrawnSwipe.center(of: "w")
        let finger = down(at: place, on: .character("?"))
        let start = time
        for step in 1 ... 5 {
            move(finger, to: CGPoint(x: place.x + 5 * Double(step), y: place.y), at: start + 0.02 * Double(step))
        }
        up(finger, from: .character("?"))
        settle()
        XCTAssertEqual(proxy.fullDocument, "?")
    }

    /// The other thumb may join once the one on the mark swipes: until then that one may mean the mark.
    func testBothThumbs_passOverTheMarksInPlaceOfLetters() {
        let marks = ["q", "w", "z", "x"]
        let halves = DrawnSwipe.halves
        surface.keys = halves.filter { !marks.contains($0.letter) }
        surface.otherKeys = halves.filter { marks.contains($0.letter) }
            .map { SwipePath.Key(letter: "?", frame: $0.frame) }
        startTaigi(hasEnglish: true)
        time += 1
        let (w, t) = (DrawnSwipe.center(of: "w", on: halves), DrawnSwipe.center(of: "t", on: halves))
        let (i, h) = (DrawnSwipe.center(of: "i", on: halves), DrawnSwipe.center(of: "h", on: halves))
        let start = time
        let left = down(at: w, on: .character("?"))
        func draw(_ finger: Finger, from: CGPoint, to: CGPoint, _ share: CGFloat, at time: TimeInterval) {
            let point = CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
            move(finger, to: point, at: time)
        }
        for step in 1 ... 10 {
            draw(left, from: w, to: t, CGFloat(step) / 20, at: start + 0.01 * Double(step))
        }
        let right = down(at: i, on: .character("i"))
        for step in 11 ... 20 {
            draw(left, from: w, to: t, CGFloat(step) / 20, at: start + 0.01 * Double(step))
            draw(right, from: i, to: h, CGFloat(step - 10) / 20, at: start + 0.01 * Double(step))
        }
        upFarAway(left, from: .character("?"))
        for step in 21 ... 30 {
            draw(right, from: i, to: h, CGFloat(step - 10) / 20, at: start + 0.01 * Double(step))
        }
        upFarAway(right, from: .character("i"))
        settle()
        XCTAssertEqual(text, "with")
    }

    /// The first thumb wrote a Taigi word, which waits with the one before it; with the other thumb it is English.
    func testOtherThumb_makesAnEnglishWordOfATaigiOne() {
        for order in Order.allCases {
            startTaigi(hasEnglish: true)
            time += 1
            swipe("gUa", order: order)
            time += 1
            let first = down(on: "s", order: order)
            draw(first, over: "se")
            time += 0.05
            upFarAway(first, from: .character("s"))
            XCTAssertEqual(text, "gua se", "\(order)")
            time += 0.1
            swipe("Nd", order: order)
            settle()
            XCTAssertEqual(text, "send", "\(order)")
            XCTAssertEqual(proxy.fullDocument, "我send", "\(order)")
            tap(.backspace)
            settle()
            XCTAssertEqual(proxy.fullDocument, "我", "\(order)")
        }
    }

    /// What was hit beside the key meant is put right in front of a word of both too, whether that one begins with a
    /// swipe or with a tap, whose letter stands already (Auto-Correction (Taigi), §71).
    func testLettersInFrontOfAWord_areWrittenAsMeant() {
        for (drawn, word) in [("UaN", "uan"), ("tIOH", "tioh")] {
            startTaigi(isCorrected: true)
            time += 1
            for letter in "rai" {
                let center = place(of: letter, isRight: letter == "i")
                // Almost on the line between R and T.
                let finger = down(
                    at: CGPoint(x: center.x + (letter == "r" ? 17.7 : 0), y: center.y),
                    on: .character(String(letter)),
                )
                time += 0.05
                finger.time = time
                up(finger, from: letter)
                time += 0.15
            }
            tap(.character("-"))
            endTurn()
            XCTAssertEqual(text, "rai-")
            time += 0.5
            swipe(drawn)
            settle()
            XCTAssertEqual(text, "tai-" + word)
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

    /// KeyboardKit says nothing of a tap, nor of the swipe that the other thumb begins before the tap is given up on
    /// (`UnheardTaps`).
    func testTapWithoutItsPress_isPartOfTheWord() {
        time += 1
        let tap = down(at: center(of: "h"), on: nil)
        handler.finger(ObjectIdentifier(tap), cameDownOn: .character("h"))
        time += 0.08
        tap.time = time
        up(tap, from: nil)
        handler.fingerLeft(ObjectIdentifier(tap), isCancelled: false)
        time += 0.02
        let swipe = down(at: center(of: "a"), on: nil)
        handler.finger(ObjectIdentifier(swipe), cameDownOn: .character("a"))
        draw(swipe, over: "at")
        up(swipe, from: nil)
        handler.fingerLeft(ObjectIdentifier(swipe), isCancelled: false)
        settle()
        XCTAssertEqual(text, "hat ")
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

    /// The host is 50 ms late to report what the first key has typed when its finger begins to swipe.
    func testLetterTypedInAHostThatIsLate_isTakenBack() {
        for order in Order.allCases {
            for word in ["sHe", "wHat", "gOOd"] {
                startEnglish(with: "my ")
                time += 1
                var reports = [(time: 0.0, text: text)]
                swipe(word, order: order) { time in
                    self.proxy.lateContextBeforeInput = nil
                    if reports.last?.text != self.text {
                        reports.append((self.time, self.text))
                    }
                    self.proxy.lateContextBeforeInput = reports.last { $0.time <= time - 0.05 }?.text
                }
                proxy.lateContextBeforeInput = nil
                settle()
                XCTAssertEqual(text, "my \(word.lowercased()) ", "\(order)")
            }
        }
    }

    /// One turn of a busy main thread has all of a word whose first letter was typed. The composition is emptied for it
    /// and begun again: the document has it once.
    func testLetterTypedInTheTurnOfItsWholeWord_isWrittenOnce() {
        startTaigi()
        time += 1
        hasTurns = false
        proxy.mergesTurn = true
        let first = down(on: "g")
        time += 0.05
        let second = down(on: "u")
        for letter in "fda" {
            move(first, to: center(of: letter), at: time + 0.08)
        }
        second.time = time
        up(second, from: "u")
        time += 0.02
        first.time = time
        upFarAway(first, from: .character("g"))
        // What a turn has left for the next one is done in one.
        for _ in 0 ..< 3 {
            proxy.endTurn()
            proxy.mergesTurn = true
            takeTurn()
        }
        proxy.endTurn()
        XCTAssertEqual(text, "gua")
        XCTAssertEqual(proxy.fullDocument, "gua")
        hasTurns = true
        time += 0.3
        let next = down(on: "k")
        time += 0.05
        next.time = time
        up(next, from: "k")
        settle()
        XCTAssertEqual(proxy.fullDocument, text)
    }

    /// KeyboardKit releases the key of a tap only when the other thumb swipes already.
    func testTapReleasedAfterTheOtherThumbSwiped_isPartOfTheWord() {
        startEnglish(with: "my ")
        time += 1
        let first = down(on: "t")
        time += 0.05
        let second = down(on: "h")
        time += 0.08
        second.time = time
        recognizer.touchesEnded([second], with: UIEvent())
        endTurn()
        move(first, to: center(of: "r"), at: time + 0.008)
        move(first, to: center(of: "e"), at: time + 0.004)
        XCTAssertTrue(handler.swipeTouches.isDrawing)
        lift(.character("h"))
        endTurn()
        time += 0.1
        first.time = time
        upFarAway(first, from: .character("t"))
        settle()
        XCTAssertEqual(text, "my the ")
    }

    /// Nor has it reported the press of that thumb. Whatever it says of the two then, and if it says nothing any more, the
    /// word has the letter of the tap, and the strip has it at once.
    func testTapStillToBeReleasedBeforeASwipeWithoutItsPress_isPartOfTheWord() {
        enum Report {
            case release, press, space
        }
        for reports in [[], [.release], [.press], [.release, .press], [.press, .release], [.release, .press, .space],
                        [.space]] as [[Report]]
        {
            startEnglish(with: "my ")
            time += 1
            let first = down(on: "h")
            time += 0.08
            first.time = time
            recognizer.touchesEnded([first], with: UIEvent())
            endTurn()
            time += 0.03
            let second = down(at: center(of: "a"), on: nil)
            draw(second, over: "at")
            time += 0.2
            wait { handler.swipeReader.preview.cells.first == "hat" }
            for report in reports {
                time += 0.02
                switch report {
                case .release:
                    lift(.character("h"))
                case .press:
                    press(.character("a"))
                case .space:
                    let third = down(at: CGPoint(x: 200, y: 200), on: .space)
                    up(third, from: .space)
                }
                endTurn()
            }
            time += 0.1
            second.time = time
            if reports.contains(.press) {
                upFarAway(second, from: .character("a"))
            } else {
                up(second, from: nil)
            }
            settle()
            XCTAssertEqual(text, "my hat ", "\(reports)")
            if !reports.contains(.release) {
                lift(.character("h"))
                settle()
                XCTAssertEqual(text, "my hat ", "\(reports), released after the word")
            }
        }
    }

    /// KeyboardKit says nothing of the thumb that came second, whose press would have had the key of the first one type its
    /// letter. That one types nothing once its finger swipes too, however late its lift is reported.
    func testKeyOfAWord_typesNothingBehindIt() {
        startEnglish(with: "my ")
        time += 1
        let first = down(on: "t")
        time += 0.1
        let second = down(at: center(of: "i"), on: nil)
        move(second, to: center(of: "m"), at: time + 0.1)
        move(first, to: center(of: "e"), at: time + 0.1)
        time += 0.02
        second.time = time
        up(second, from: nil)
        time += 0.06
        first.time = time
        recognizer.touchesEnded([first], with: UIEvent())
        endTurn()
        XCTAssertEqual(text, "my time ")
        time += 0.1
        let space = down(at: CGPoint(x: 200, y: 200), on: .space)
        handler.handle(.end, on: .character("t"))
        up(space, from: .space)
        settle()
        XCTAssertEqual(text, "my time ")
    }

    /// KeyboardKit says nothing of either thumb, and the first one swipes only when the tap of the other has been given up
    /// on (`UnheardTaps`): both keys have typed their letters by then, in the order they went down.
    func testSwipeBehindTwoUnheardKeys_isPartOfTheWord() {
        startEnglish(with: "my ")
        time += 1
        let first = down(at: center(of: "t"), on: nil)
        handler.finger(ObjectIdentifier(first), cameDownOn: .character("t"))
        time += 0.1
        let tap = down(at: center(of: "h"), on: nil)
        handler.finger(ObjectIdentifier(tap), cameDownOn: .character("h"))
        time += 0.06
        tap.time = time
        up(tap, from: nil)
        handler.fingerLeft(ObjectIdentifier(tap), isCancelled: false)
        time += 0.06
        handler.typeMissedTaps()
        endTurn()
        XCTAssertEqual(text, "my th")
        move(first, to: center(of: "r"), at: time + 0.03)
        move(first, to: center(of: "e"), at: time + 0.03)
        XCTAssertTrue(handler.swipeTouches.isDrawing)
        time += 0.06
        first.time = time
        up(first, from: nil)
        handler.fingerLeft(ObjectIdentifier(first), isCancelled: false)
        settle()
        XCTAssertEqual(text, "my the ")
    }

    /// The press of the finger that swipes is not known: KeyboardKit has not reported it, or the lift of the key's twin
    /// has had it typed. The next key is not taken for it, and types its letter.
    func testLetterOfTheOtherThumb_isNotTakenForTheKeyOfTheSwipe() {
        for order in Order.allCases {
            startEnglish(with: "my ")
            time += 1
            var first = down(at: center(of: "w"), on: nil, order: order)
            move(first, to: center(of: "e"), at: time + 0.1)
            typeTheO(behind: first, to: "t", key: nil, order: order)
            XCTAssertEqual(text, "my we o", "\(order), unheard")

            startEnglish(with: "my ")
            time += 1
            let twin = down(at: place(of: "g", isRight: true), on: .character("g"), order: order)
            time += 0.05
            first = down(on: "g", order: order)
            time += 0.03
            twin.time = time
            up(twin, from: "g")
            move(first, to: center(of: "e"), at: time + 0.12)
            typeTheO(behind: first, to: "t", key: "g", order: order)
            XCTAssertEqual(text, "my g get o", "\(order), twins")
        }
    }

    /// The right thumb comes down on `o` while `finger`, which KeyboardKit has on `key`, draws to `letter` and lifts.
    private func typeTheO(behind finger: Finger, to letter: Character, key: Character?, order: Order) {
        let last = down(on: "o", order: order)
        move(finger, to: center(of: letter), at: time + 0.05)
        time += 0.02
        finger.time = time
        if let key {
            upFarAway(finger, from: .character(String(key)))
        } else {
            up(finger, from: nil)
        }
        time += 0.05
        last.time = time
        up(last, from: "o")
        settle()
    }

    /// The digit above a letter and the mark in the place of one begin a swipe too. KeyboardKit may report them late.
    func testLatePressOfADigitOrMark_isThatOfTheSwipe() {
        (surface.keys, surface.otherKeys) = DrawnSwipe.phahTaigi
        startTaigi(hasEnglish: true)
        time += 1
        let mark = surface.otherKeys.first { $0.letter == "?" }!
        let finger = down(at: CGPoint(x: mark.frame.midX, y: mark.frame.midY), on: nil)
        move(finger, to: center(of: "r"), at: time + 0.1)
        XCTAssertTrue(handler.swipeTouches.isDrawing)
        press(.character("?"))
        endTurn()
        XCTAssertTrue(handler.swipeTouches.isDrawing)
        move(finger, to: center(of: "e"), at: time + 0.1)
        upFarAway(finger, from: .character("?"))
        settle()
        XCTAssertFalse(text.isEmpty)
        XCTAssertFalse(text.contains("?"))
    }

    /// KeyboardKit says nothing of a tap during the swipe, and the thumb is on its next letter when the tap is given up
    /// on (`UnheardTaps`).
    func testUnheardTapDuringTheSwipe_isTypedOnce() {
        startEnglish(with: "my ")
        time += 1
        let first = down(on: "w")
        handler.finger(ObjectIdentifier(first), cameDownOn: .character("w"))
        move(first, to: center(of: "e"), at: time + 0.1)
        let tap = down(at: center(of: "h"), on: nil)
        handler.finger(ObjectIdentifier(tap), cameDownOn: .character("h"))
        move(first, to: center(of: "r"), at: time + 0.05)
        tap.time = time
        up(tap, from: nil)
        handler.fingerLeft(ObjectIdentifier(tap), isCancelled: false)
        time += 0.03
        let next = down(on: "i")
        handler.finger(ObjectIdentifier(next), cameDownOn: .character("i"))
        time += 0.03
        handler.typeMissedTaps()
        endTurn()
        XCTAssertTrue(handler.swipeTouches.isDrawing)
        time += 0.03
        next.time = time
        up(next, from: "i")
        move(first, to: center(of: "t"), at: time + 0.05)
        first.time = time
        upFarAway(first, from: .character("w"))
        settle()
        XCTAssertEqual(text.filter { $0 == "h" }.count, 1, text)
        XCTAssertEqual(text.filter { $0 == "i" }.count, 1, text)
    }

    /// One turn of a busy main thread has the lifts of a word and both thumbs down again, before the first key of these
    /// is reported.
    func testLettersPressedInTheTurnOfTheWordsLifts_areTypedOnce() {
        startEnglish(with: "my ")
        time += 1
        let first = down(on: "w")
        move(first, to: CGPoint(x: center(of: "w").x + 30, y: center(of: "w").y), at: time + 0.06)
        let second = down(on: "o")
        move(first, to: center(of: "r"), at: time + 0.1)
        move(second, to: center(of: "k"), at: time + 0.1)
        hasTurns = false
        proxy.mergesTurn = true
        second.time = time
        upFarAway(second, from: .character("o"))
        time += 0.02
        first.time = time
        upFarAway(first, from: .character("w"))
        time += 0.03
        let fingers = ["a", "n"].map { key in
            time += 0.01
            return (key, down(at: center(of: Character(key)), on: nil))
        }
        for (key, _) in fingers {
            press(.character(key))
        }
        proxy.endTurn()
        hasTurns = true
        endTurn()
        for (key, finger) in fingers {
            time += 0.03
            finger.time = time
            up(finger, from: .character(key))
        }
        settle()
        XCTAssertEqual(text, "my work an")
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

    // MARK: - In the search for an emoji

    /// The text has nothing to do with them there, and each thumb writes words of its own.
    func testThumbsInTheEmojiSearch_writeWordsOfTheirOwn() {
        handler.emojiSearch = EmojiSearch { _, then in
            then([])
            return DispatchWorkItem {}
        }
        startEnglish(with: "see you ")
        controller.state.keyboardContext.keyboardType = .emojis
        handler.openEmojiSearch()
        for order in Order.allCases {
            swipe("after", order: order)
            time += 0.05
            swipe("HIM", order: order)
            settle()
            XCTAssertEqual(handler.emojiSearch.query, "after him", "\(order)")
            for _ in 1 ... 2 {
                tap(.backspace)
            }
            swipe("wOrK", order: order)
            settle()
            XCTAssertEqual(text, "see you ", "\(order)")
            handler.leaveEmojiSearch()
            handler.openEmojiSearch()
            XCTAssertEqual(handler.emojiSearch.query, "", "\(order)")
        }
        handler.leaveEmojiSearch()
        controller.state.keyboardContext.keyboardType = .alphabetic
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
