@testable import TaigiKeyboard
import XCTest

/// What the two thumbs do on a keyboard in two halves, finger by finger and key by key, on a clock the test moves.
/// What the engine makes of it is made up here (`BothThumbsTests` asks it).
final class SwipeTouchesTests: XCTestCase {
    /// A finger of its own for as long as the test runs.
    private final class Finger {}

    private let (left, right, third) = (Finger(), Finger(), Finger())
    private var touches = SwipeTouches()
    private var time: TimeInterval = 100
    private var keys = DrawnSwipe.halves
    /// Where a word would begin now.
    private var place = SwipeTouches.Place(letterCase: .lowercased, takenBack: [])

    /// `finger` comes down on `key`, of a letter on both halves on that of the finger.
    private func down(_ finger: Finger, on key: String) {
        touches.land(
            ObjectIdentifier(finger),
            on: SwipePath.Key(letter: key, frame: CGRect(origin: .zero, size: DrawnSwipe.keySize)),
            width: DrawnSwipe.keySize.width,
            at: point(of: key, for: finger),
            time: time,
            path: SwipePath(keys: keys),
            halves: keys == DrawnSwipe.qwerty ? nil : KeyboardHalves(of: keys, bend: nil),
        )
    }

    private func point(of key: String, for finger: Finger) -> CGPoint {
        let drawn = keys.filter { $0.letter == key }
        guard let frame = (finger === left ? drawn.first : drawn.last)?.frame else { return CGPoint(x: 5, y: -20) }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// `finger` goes over the keys of `letters`, a tenth of a second to each. Returns whether it is swiping by then.
    @discardableResult
    private func draw(_ finger: Finger, over letters: String) -> Bool {
        for letter in letters {
            time += 0.1
            let isSwipeNow = touches.move(
                ObjectIdentifier(finger),
                to: point(of: String(letter), for: finger),
                time: time,
                isCalloutOpen: false,
            )
            if isSwipeNow {
                // As `ActionHandler.beginSwipeTyping`, once the taps KeyboardKit said nothing of are typed.
                touches.forgetUntypedTaps(but: [])
            }
        }
        return touches.touch(of: ObjectIdentifier(finger))?.isSwipe == true
    }

    private func up(_ fingers: Finger...) {
        touches.lift(fingers.map { (finger: ObjectIdentifier($0), time: time) })
    }

    private func type(_ letter: String) -> SwipeTouches.Typing {
        touches.type(letter, at: time, place: place)
    }

    /// The characters of the touches that go together now.
    private var characters: String {
        touches.touches.map(\.character).joined()
    }

    private func word(_ words: String..., of count: Int) -> RustEngineBridge.SwipedWord {
        RustEngineBridge.SwipedWord(
            touches: count,
            readings: words.map { RustEngineBridge.TouchReading(word: $0, probability: 1 / Double(words.count)) },
        )
    }

    /// What is written for `words`, until one is not over yet.
    private func take(_ words: RustEngineBridge.SwipedWord...) -> [SwipeTouches.Writing] {
        var written: [SwipeTouches.Writing] = []
        for (index, word) in words.enumerated() {
            guard let writing = touches.take(word, isFirst: index == 0, at: place) else { break }
            written.append(writing)
        }
        return written
    }

    private func writing(_ word: RustEngineBridge.SwipedWord, over isReplacing: Bool) -> SwipeTouches.Writing {
        .word(word.readings, replacesStanding: isReplacing, at: place)
    }

    // MARK: - Which touches go together

    func testOtherThumb_whileTheFirstSwipes_goesOnWithTheWord() {
        down(left, on: "s")
        XCTAssertTrue(draw(left, over: "et"))
        XCTAssertFalse(touches.mayBeOneWord, "one thumb")
        down(right, on: "o")
        XCTAssertEqual(characters, "so")
        XCTAssertTrue(touches.isDrawing)
        XCTAssertFalse(touches.mayBeOneWord, "the other one rests on its key so far")
        XCTAssertTrue(draw(right, over: "mi"))
        XCTAssertTrue(touches.mayBeOneWord)
    }

    func testOtherThumb_justAfterTheFirst_goesOnWithTheWord() {
        for (pause, goesOn) in [(0.0, true), (0.25, true), (0.26, false)] {
            touches.forget()
            time = 200
            down(left, on: "s")
            draw(left, over: "et")
            up(left)
            time += pause
            down(right, on: "o")
            touches.settle()
            XCTAssertEqual(characters, goesOn ? "so" : "o", "\(pause)")
        }
    }

    /// Each begins a word of its own.
    func testFingerThatGoesOnWithNothing() {
        let cases: [(name: String, land: () -> Void)] = [
            ("the same half", { [unowned self] in down(third, on: "a") }),
            ("a digit", { [unowned self] in down(right, on: "0") }),
            ("the first has gone over to the other half", { [unowned self] in
                draw(left, over: "yu")
                down(right, on: "o")
            }),
            ("other keys", { [unowned self] in
                keys = DrawnSwipe.keys(["qwertyuiop", "asdfghjkl"])
                down(right, on: "o")
            }),
        ]
        for (name, land) in cases {
            touches.forget()
            keys = DrawnSwipe.halves
            time += 1
            down(left, on: "s")
            draw(left, over: "et")
            land()
            XCTAssertFalse(touches.isDrawing, name)
            XCTAssertEqual(touches.ending, .touches, name)
            XCTAssertEqual(characters, "s", "\(name): its key is not known yet")
            touches.settle()
            XCTAssertEqual(touches.touches.count, 1, name)
            XCTAssertNotEqual(characters, "s", name)
        }
    }

    /// A finger that waits for the callout of its key writes no word.
    func testFingerThatHoldsItsKey_isJoinedByNone() {
        down(left, on: "s")
        time += 0.5
        down(right, on: "o")
        XCTAssertFalse(touches.hasWordToWrite, "its key has its letter still")
        touches.settle()
        XCTAssertEqual(characters, "o")
    }

    func testFingerOnADigit_isJoinedByNone() {
        down(left, on: "1")
        down(right, on: "o")
        touches.settle()
        XCTAssertEqual(characters, "o")
    }

    /// It draws its word all over the keyboard. What the other one has done meanwhile is no part of it.
    func testFingerThatGoesOverToTheOtherHalf_writesNoWordWithTheOther() {
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        up(right)
        XCTAssertEqual(type("o"), .withTheSwipe)
        XCTAssertTrue(touches.mayBeOneWord)
        draw(left, over: "yu")
        XCTAssertFalse(touches.mayBeOneWord)
    }

    /// The engine takes no more.
    func testEightTouches_areTheMost() {
        for index in 0 ..< 9 {
            let finger = index.isMultiple(of: 2) ? left : right
            down(finger, on: index.isMultiple(of: 2) ? "a" : "l")
            time += 0.05
            up(finger)
            touches.settle()
            XCTAssertEqual(touches.touches.count, index < 8 ? index + 1 : 1)
        }
    }

    /// Two thumbs take turns there.
    func testKeyboardInOnePiece_hasOneTouchAtATime() {
        keys = DrawnSwipe.qwerty
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        XCTAssertEqual(touches.ending, .path(touches.touches[0].path))
        touches.settle()
        XCTAssertEqual(characters, "o")
        XCTAssertNil(touches.touch(of: ObjectIdentifier(left)), "the older one is heard of no more")
        draw(right, over: "i")
        up(right)
        XCTAssertEqual(touches.ending, .path(touches.touches[0].path))
        XCTAssertEqual(type("o"), .byItself)
    }

    func testFingerOffTheLetters_endsTheWord() {
        down(left, on: "s")
        draw(left, over: "et")
        touches.leave(at: time)
        XCTAssertEqual(touches.ending, .touches)
        XCTAssertFalse(draw(left, over: "d"), "what the finger still does is no part of it")
        touches.settle()
        XCTAssertEqual(touches.touches, [])
    }

    /// Whether KeyboardKit reports the key before or after the recogniser the finger.
    func testKeyPressedForTheWord_isKnownInEitherOrder() {
        down(left, on: "s")
        XCTAssertFalse(touches.isPressedForTheWord("o", at: time), "no swipe is under way")
        draw(left, over: "et")
        XCTAssertTrue(touches.isPressedForTheWord("o", at: time))
        XCTAssertTrue(touches.isPressedForTheWord("g", at: time), "the one on the right half")
        XCTAssertFalse(touches.isPressedForTheWord("a", at: time), "only on the half of the finger that swipes")
        down(right, on: "o")
        XCTAssertTrue(touches.isPressedForTheWord("o", at: time))
        XCTAssertFalse(touches.isPressedForTheWord("i", at: time), "both halves have their finger")
    }

    /// A swipe is written in the turn of the main thread after the one in which its finger lifts. However late that
    /// turn is, a key that it brings as well may be pressed for the word.
    func testKeyPressedBeforeTheSwipeIsWritten_goesOnWithIt() {
        down(left, on: "s")
        draw(left, over: "et")
        up(left)
        XCTAssertTrue(touches.isPressedForTheWord("o", at: time + 2))
        down(right, on: "o")
        XCTAssertFalse(touches.isOvertaken)
        XCTAssertEqual(type("o"), .withTheSwipe)
        XCTAssertEqual(take(word("set", of: 1), word(of: 1)), [writing(word("set", of: 1), over: false), .letters(["o"])])
        XCTAssertFalse(touches.isPressedForTheWord("i", at: time), "all is written")
    }

    /// The first finger to swipe may be the one whose key typed a letter: with that it is not written yet.
    func testKeyPressedForASwipeThatItsLetterStandsFor_goesOnWithIt() {
        down(left, on: "s")
        down(right, on: "o")
        XCTAssertEqual(type("s"), .byItself)
        draw(left, over: "et")
        up(right)
        XCTAssertEqual(type("o"), .withTheSwipe)
    }

    func testFingerThatEndsTheWord_hasItsSayAfterIt() {
        down(left, on: "s")
        draw(left, over: "et")
        down(third, on: "l")
        XCTAssertFalse(touches.isOvertaken, "the other thumb")
        down(right, on: "k")
        XCTAssertTrue(touches.isOvertaken, "one more on its half")
        XCTAssertFalse(touches.isPressedForTheWord("k", at: time))
        touches.settle()
        XCTAssertFalse(touches.isOvertaken)
        XCTAssertEqual(characters, "k")
    }

    // MARK: - Taps and swipes

    /// In fast typing a finger slides, and nobody swipes that soon after a letter.
    func testSlideRightAfterALetter_isNoSwipe() {
        for keyboard in [DrawnSwipe.halves, DrawnSwipe.qwerty] {
            keys = keyboard
            touches.forget()
            time += 1
            down(right, on: "h")
            up(right)
            down(left, on: "s")
            XCTAssertFalse(draw(left, over: "d"), "the tap before it")
            touches.forget()
            time += 1
            down(left, on: "s")
            XCTAssertTrue(draw(left, over: "d"), "long after it")
        }
        keys = DrawnSwipe.halves
        touches.forget()
        time += 1
        down(left, on: "s")
        down(right, on: "h")
        XCTAssertFalse(draw(left, over: "d"), "its own letter, which its key types for the other finger")
    }

    /// A swipe so short is a hurried tap. Its key is not released, so its letter is written here, and only once.
    func testBrushedKey_isATapThatNoKeyTypes() {
        down(left, on: "s")
        time += 0.05
        XCTAssertTrue(touches.move(ObjectIdentifier(left), to: point(of: "d", for: left), time: time, isCalloutOpen: false))
        up(left)
        XCTAssertFalse(touches.awaits("s"))
        XCTAssertEqual(touches.lettersTakenFromKeys, [])
        XCTAssertEqual(take(word("sd", of: 1)), [.letters(["s"])])
    }

    // MARK: - What the keys type

    func testTaps_typeTheirLetters() {
        for (finger, key) in [(left, "a"), (right, "l"), (left, "s"), (right, "o")] {
            down(finger, on: key)
            time += 0.08
            up(finger)
            XCTAssertEqual(type(key), .byItself)
        }
        XCTAssertEqual(touches.standingText(endOf: "say also"), "also")
        XCTAssertEqual(touches.standingText(endOf: "Also"), "Also")
        XCTAssertNil(touches.standingText(endOf: "say also,"))
    }

    /// The lift is told first by the recogniser or by KeyboardKit.
    func testTapDuringASwipe_isReadWithIt() {
        for isLiftFirst in [true, false] {
            touches.forget()
            down(left, on: "a")
            draw(left, over: "t")
            down(right, on: "h")
            if isLiftFirst {
                up(right)
            }
            XCTAssertEqual(type("h"), .withTheSwipe)
            if !isLiftFirst {
                up(right)
            }
            XCTAssertEqual(touches.lettersTakenFromKeys, [])
            XCTAssertFalse(touches.hasWordToWrite, "the swipe before it is not over")
            XCTAssertTrue(touches.mayBeOneWord)
            up(left)
            XCTAssertEqual(touches.ending, .touches)
        }
    }

    /// Both lift in one event, and KeyboardKit has not had its say.
    func testTapThatLiftsWithTheSwipe_isTakenFromItsKey() {
        down(left, on: "a")
        draw(left, over: "t")
        down(right, on: "h")
        up(left, right)
        XCTAssertEqual(touches.lettersTakenFromKeys, ["h"])
        XCTAssertTrue(touches.mayBeOneWord)
    }

    /// The word of the swipe does not wait for the finger that rests.
    func testFingerThatRests_isWaitedForByNone() {
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        up(left)
        XCTAssertEqual(touches.ending, .touches)
        XCTAssertEqual(touches.toRead.map(\.character), ["s"])
        XCTAssertEqual(take(word("set", of: 1)), [writing(word("set", of: 1), over: false)])
        time += 0.1
        up(right)
        XCTAssertEqual(type("o"), .afterTheWord)
        XCTAssertTrue(touches.mayBeOneWord)
    }

    func testTapAfterAWord_isReadWithItWhenItMayBelongToIt() {
        let cases: [(name: String, key: String, held: TimeInterval, typing: SwipeTouches.Typing)] = [
            ("the other half", "o", 0.1, .afterTheWord),
            ("the other half, held for the callout", "o", 0.5, .byItself),
            ("the same half", "d", 0.1, .byItself),
        ]
        for (name, key, held, typing) in cases {
            touches.forget()
            time += 1
            down(left, on: "s")
            draw(left, over: "et")
            up(left)
            _ = take(word("set", of: 1))
            time += 0.1
            let finger = key == "o" ? right : left
            down(finger, on: key)
            time += held
            up(finger)
            XCTAssertEqual(type(key), typing, name)
            XCTAssertEqual(characters, typing == .byItself ? key : "so", name)
        }
    }

    /// The other thumb is quick to follow, and the key of the first one types its letter for it. Once that finger goes on
    /// to other letters, it is a swipe like any other.
    func testLetterTypedBeforeItsFingerSwiped_isTakenBack() {
        down(left, on: "s")
        time += 0.03
        down(right, on: "o")
        XCTAssertEqual(type("s"), .byItself)
        XCTAssertTrue(draw(left, over: "et"))
        XCTAssertEqual(touches.takeBackLetters(of: ObjectIdentifier(left)), ["s"])
        XCTAssertEqual(touches.standingText(endOf: "say "), "")
        XCTAssertEqual(touches.takeBackLetters(of: ObjectIdentifier(left)), [])
    }

    /// The finger may have lifted by the time its letter can be taken back.
    func testLetterTypedBeforeItsFingerSwiped_isTakenBackOnceItIsOver() {
        down(left, on: "s")
        down(right, on: "o")
        XCTAssertEqual(type("s"), .byItself)
        draw(left, over: "et")
        up(left)
        XCTAssertEqual(touches.takeBackLetters(of: ObjectIdentifier(right)), [], "not that of a tap")
        XCTAssertEqual(touches.takeBackLetters(of: ObjectIdentifier(left)), ["s"])
        XCTAssertTrue(touches.hasWordToWrite)
    }

    /// So is what was typed after it: the letters go back in their order.
    func testLetterTypedAfterAFingerThatThenSwipes_isTakenBackToo() {
        down(left, on: "h")
        XCTAssertEqual(type("h"), .byItself)
        up(left)
        down(left, on: "s")
        time += 0.03
        down(right, on: "o")
        XCTAssertEqual(type("s"), .byItself)
        up(right)
        XCTAssertEqual(type("o"), .byItself)
        draw(left, over: "et")
        XCTAssertEqual(touches.takeBackLetters(of: ObjectIdentifier(left)), ["s", "o"])
        XCTAssertEqual(touches.standingText(endOf: "h"), "h")
        up(left)
        XCTAssertEqual(touches.toRead.map(\.character), ["h", "s", "o"])
    }

    /// Its press came in the same event as the move that made it a swipe.
    func testStartKeyOfASwipe_typesNothing() {
        down(left, on: "s")
        draw(left, over: "et")
        XCTAssertEqual(type("s"), .withTheSwipe)
        XCTAssertEqual(type("s"), .byItself, "another one")
    }

    /// KeyboardKit types nothing for a finger that slid off its key, and no later word waits for it.
    func testTapThatSlidOff_isForgotten() {
        down(left, on: "s")
        up(left)
        down(right, on: "o")
        up(right)
        XCTAssertEqual(type("o"), .byItself)
        XCTAssertEqual(touches.standingText(endOf: "o"), "o")

        down(left, on: "d")
        up(left)
        down(right, on: "h")
        draw(right, over: "in")
        up(right)
        XCTAssertEqual(touches.toRead.map(\.character), ["o", "h"])
    }

    // MARK: - What is written

    func testWordOfAllTouches_takesThePlaceOfWhatStands() {
        place = SwipeTouches.Place(letterCase: .uppercased, takenBack: ["hot"])
        down(right, on: "h")
        up(right)
        XCTAssertEqual(type("h"), .byItself)
        let first = place
        // Shift is spent, and nothing has just been taken back any more.
        place = SwipeTouches.Place(letterCase: .lowercased, takenBack: [])
        down(left, on: "a")
        time += 0.4
        draw(left, over: "t")
        up(left)
        XCTAssertEqual(touches.place, first)
        let hat = word("hat", "gat", of: 2)
        XCTAssertEqual(take(hat), [.word(hat.readings, replacesStanding: true, at: first)])
        XCTAssertEqual(touches.standingText(endOf: "Hat"), "Hat")
        XCTAssertFalse(touches.hasWordToWrite)
    }

    /// Shift was pressed for the word that stands, and this one begins behind it.
    func testPlaceOfTheNextWord_isNotThatOfTheOneBefore() {
        place = SwipeTouches.Place(letterCase: .uppercased, takenBack: ["set"])
        down(left, on: "s")
        draw(left, over: "et")
        up(left)
        _ = take(word("set", of: 1))
        time += 0.1
        down(left, on: "s")
        draw(left, over: "ed")
        XCTAssertEqual(touches.toRead.count, 2)
        XCTAssertNil(touches.place)
    }

    /// Whether the finger that moves rests says when the strip is read anew.
    func testNewestPath_isThatOfTheThumbThatMovedLast() {
        down(left, on: "s")
        draw(left, over: "e")
        down(right, on: "o")
        draw(right, over: "i")
        XCTAssertEqual(touches.newestPath, touches.touches[1].path)
        draw(left, over: "r")
        XCTAssertEqual(touches.newestPath, touches.touches[0].path)
    }

    /// A thumb that rests where the strip was read last means what the strip says, unless the other one has done something
    /// since.
    func testQuestionsAboutBothThumbs_areAlikeWhileNoFingerComes() throws {
        func thumbs() throws -> RustEngineBridge.SwipeQuestion.Thumbs {
            try XCTUnwrap(RustEngineBridge.SwipeQuestion.Thumbs(touches, standingText: ""))
        }
        down(left, on: "w")
        draw(left, over: "er")
        down(right, on: "o")
        draw(right, over: "k")
        let asked = try thumbs()
        draw(right, over: "k")
        XCTAssertNotEqual(try thumbs(), asked)
        XCTAssertTrue(try thumbs().isAlike(asked))
        up(left)
        XCTAssertTrue(try thumbs().isAlike(asked), "it had drawn all of its stroke")
        down(left, on: "s")
        up(left)
        XCTAssertEqual(characters, "wos")
        XCTAssertFalse(try thumbs().isAlike(asked))
    }

    /// The one that lifted first has its word now, the other one goes on.
    func testWordThatIsOver_isWrittenWhileTheOtherThumbDraws() {
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        draw(right, over: "n")
        up(left)
        XCTAssertTrue(touches.hasWordToWrite)
        XCTAssertEqual(take(word("set", of: 1), word("on", of: 1)), [writing(word("set", of: 1), over: false)])
        XCTAssertFalse(touches.hasWordToWrite)
        draw(right, over: "i")
        up(right)
        XCTAssertEqual(
            take(word("set", of: 1), word("oni", of: 1)),
            [.nothing, writing(word("oni", of: 1), over: false)],
        )
        XCTAssertEqual(touches.standingText(endOf: "set oni"), "oni")
    }

    /// Both draw one word, as far as can be seen: nothing is written before the other one has lifted too.
    func testWordThatIsNotOver_waitsForTheOtherThumb() {
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        draw(right, over: "m")
        up(left)
        XCTAssertEqual(take(word("some", of: 2)), [])
        XCTAssertTrue(touches.hasWordToWrite)
        up(right)
        XCTAssertEqual(take(word("some", of: 2)), [writing(word("some", of: 2), over: false)])
    }

    func testLettersThatAreNoPartOfTheWord_areTypedAsTheyAre() {
        down(left, on: "s")
        draw(left, over: "et")
        up(left)
        _ = take(word("set", of: 1))
        down(right, on: "o")
        up(right)
        XCTAssertEqual(type("o"), .afterTheWord)
        XCTAssertEqual(take(word("set", of: 1), word(of: 1)), [.nothing, .letters(["o"])])
        XCTAssertEqual(touches.standingText(endOf: "set o"), "o")
    }

    /// In fast typing a tap slides to the next key. The engine reads all of it next to a swipe, and by itself it is the
    /// letter it came down on.
    func testSlideOfATap_isItsLetter() {
        down(left, on: "s")
        time += 0.02
        down(right, on: "h")
        XCTAssertFalse(draw(right, over: "j"))
        XCTAssertTrue(draw(left, over: "et"))
        up(right)
        XCTAssertEqual(type("h"), .withTheSwipe)
        up(left)
        XCTAssertEqual(touches.toRead.map(\.isDrawn), [true, true])
        XCTAssertEqual(
            take(word("set", of: 1), word("hj", of: 1)),
            [writing(word("set", of: 1), over: false), .letters(["h"])],
        )
    }

    func testSwipeThatMeansNothing_leavesTheTapsTheirLetters() {
        down(left, on: "s")
        draw(left, over: "et")
        down(right, on: "o")
        up(right)
        XCTAssertEqual(type("o"), .withTheSwipe)
        up(left)
        XCTAssertEqual(take(word(of: 2)), [.letters(["o"])])
        XCTAssertEqual(touches.touches, [])
    }

    /// A finger still down on a key that its word has used: a slide on its way up writes no word of its own.
    func testFingerOfAWrittenWord_isHeardOfNoMore() {
        down(right, on: "h")
        time += 0.02
        down(left, on: "a")
        XCTAssertEqual(type("h"), .byItself)
        time += 0.4
        draw(left, over: "t")
        up(left)
        XCTAssertEqual(take(word("hat", of: 2)), [writing(word("hat", of: 2), over: true)])
        XCTAssertFalse(draw(right, over: "jkl"))
        XCTAssertFalse(touches.isDrawing)
    }

    /// A thumb that crosses the gap draws the whole word, as with one thumb alone.
    func testFingerThatCrosses_isReadByItself() {
        down(left, on: "h")
        draw(left, over: "el")
        XCTAssertFalse(touches.mayBeOneWord)
        up(left)
        XCTAssertEqual(touches.ending, .touches)
        XCTAssertEqual(touches.over.count, 1)
        _ = take(word("hello", of: 1))
        down(right, on: "o")
        touches.settle()
        XCTAssertEqual(characters, "o", "and nobody goes on with it")
    }

    func testBrushedKey_isItsLetter() {
        down(left, on: "s")
        time += 0.03
        _ = touches.move(
            ObjectIdentifier(left),
            to: point(of: "d", for: left),
            time: time,
            isCalloutOpen: false,
        )
        XCTAssertTrue(touches.isDrawing)
        time += 0.02
        up(left)
        XCTAssertEqual(touches.ending, .touches)
        XCTAssertEqual(touches.over.map(\.isSwipe), [false])
        XCTAssertEqual(take(word(of: 1)), [.letters(["s"])])
    }
}
