// ActionHandler extension: words that both thumbs write on a keyboard in two halves, each the letters of its own half,
// by swipes and taps. Which touches go together, and what is written for them, is for `SwipeTouches` to say.

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    /// The keyboard is in two halves, one for each thumb: the split keyboard, and the fan in two halves.
    var isInHalves: Bool {
        settings.isSplitKeyboardShown || hasTwinKeys
    }

    /// Whether both thumbs may write one word. What goes into the search for an emoji is written by one at a time.
    var readsBothThumbs: Bool {
        isInHalves && !emojiSearch.isOpen
    }

    // MARK: - Keys

    /// Types `key`, whose finger has lifted or was overtaken by the next one, unless its letter is read with a swipe.
    func typeKey(_ key: KeyboardAction) {
        guard let letter = key.swipeLetter else {
            performRelease(of: key)
            return
        }
        if !swipeTouches.awaits(letter), swipeTouches.isNext(letter) {
            endOvertakenSwipe()
        }
        switch swipeTouches.type(letter, at: uptime(), place: placeOfNextWord) {
        case .byItself:
            performRelease(of: key)
            if swipeTouches.standing != nil {
                noteWrittenInThisTurn()
            }
        case .withTheSwipe:
            break
        case .afterTheWord:
            writeTouches()
        }
    }

    /// Whether the finger that presses `key` goes on with the word of a swipe under way, which then goes on too.
    func isPressedForTheWord(_ key: KeyboardAction) -> Bool {
        key.swipeLetter.map { swipeTouches.isPressedForTheWord($0, at: uptime()) } ?? false
    }

    /// Whether `key` may be the one the swipe under way began on. A swipe also begins on a digit above a letter and on a
    /// mark in the place of one.
    func mayBeginOpenSwipe(_ key: KeyboardAction) -> Bool {
        guard case .character = key else { return false }
        return key.swipeLetter.map(swipeTouches.isDrawing(from:)) ?? true
    }

    /// Whether the letter of `key`, which is held, would be read with the swipe under way.
    func isReadWithSwipe(_ key: KeyboardAction) -> Bool {
        key.swipeLetter.map(swipeTouches.awaits) ?? false
    }

    /// The touch of `finger` has become a swipe. If its key had typed its letter by then, for the other thumb was quick
    /// to follow, that letter goes again, as no swipe types the key it starts on. In English the keyboard's own record
    /// says whether it stands at the end: a host may be late to report it.
    func takeBackLetters(of finger: SwipeTouches.Finger) {
        guard !hasWrittenInThisTurn else {
            DispatchQueue.main.async { [weak self] in
                self?.takeBackLetters(of: finger)
            }
            return
        }
        let isInComposition = standingText(of: swipeTouches) != nil
        let letters = swipeTouches.takeBackLetters(of: finger)
        let count = letters.count
        let isStanding = settings.inputMode == .english ? typedTouches.hasTyped(letters.joined()) : isInComposition
        guard isStanding, count > 0 else { return }
        TraceContext.with(TraceId.next()) {
            performInputEvent {
                guard settings.inputMode == .english else {
                    for _ in 0 ..< count {
                        composingManager.deleteBackward()
                    }
                    return
                }
                let textBefore = controllerContext.textDocumentProxy.documentContextBeforeInput ?? ""
                for _ in 0 ..< count {
                    hostText.deleteBackward()
                }
                noteBackspaceEdit(EnglishBackspaceEdit(deleting: count, from: textBefore))
            }
            syncEnglishKeyboardCase()
            // A composition emptied and begun again in one turn would be in the document twice (`HostTextWriter`).
            noteWrittenInThisTurn()
            logger.debug("[SWIPE] took back letters=\(count)")
        }
    }

    // MARK: - Words

    /// What counts for a word that begins now.
    var placeOfNextWord: SwipeTouches.Place {
        SwipeTouches.Place(letterCase: keyboardContext.keyboardCase.asLetterCase, takenBack: takenBackSwipes)
    }

    /// A finger has lifted while the other one is swiping: writes what is over for certain, without the one that is not.
    func writeTouchesBeforeSwipe() {
        if swipeTouches.hasWordToWrite {
            writeTouches()
        }
        // The strip goes on with the one that still draws, which need not move for it.
        swipeTouches.pathUnderWay.map(swipeReader.tapped(nextTo:))
    }

    /// Writes what the touches mean, word by word: all of them, or those that are over before a finger that still draws.
    func writeTouches() {
        var touches = swipeTouches
        for letter in touches.lettersTakenFromKeys {
            heldKeys.waitingKeys.first { $0.swipeLetter == letter }.map { heldKeys.settle($0) }
        }
        let isOver = !touches.isDrawing
        if let path = touches.newestPath, let standingText = standingTextOfOneWord?.text {
            let question = swipeQuestion(about: path)
            let words = isOver ? swipeReader.finish(question) : RustEngineBridge.readWords(question)
            for (index, word) in words.enumerated() {
                guard let writing = touches.take(word, isFirst: index == 0, at: placeOfNextWord) else { break }
                write(writing, over: standingText)
            }
        } else {
            touches.part()
            for (index, touch) in touches.over.enumerated() {
                let readings = touch.isSwipe ? readings(of: touch.path, isOver: isOver) : []
                let word = RustEngineBridge.SwipedWord(touches: 1, readings: readings)
                guard let writing = touches.take(word, isFirst: index == 0, at: placeOfNextWord) else { break }
                write(writing, over: "")
            }
        }
        swipeTouches = touches
    }

    private func readings(of path: SwipePath, isOver: Bool) -> [RustEngineBridge.TouchReading] {
        isOver ? swipeReader.finish(path) : RustEngineBridge.readSwipe(swipeQuestion(about: path))
    }

    private func write(_ writing: SwipeTouches.Writing, over standingText: String) {
        switch writing {
        case .nothing:
            return
        case let .letters(letters):
            letters.forEach { performRelease(of: .character($0)) }
        case let .word(readings, replacesStanding, place):
            writeSwipedWords(readings, at: place, over: replacesStanding ? standingText : "")
        }
        noteWrittenInThisTurn()
    }

    /// What the touches before a swipe have written, the last thing before the caret.
    struct StandingText {
        let text: String
        let textBefore: String
    }

    /// The same when they and the swipe may be one word, which the engine is then asked about. Nil where the swipe is
    /// read by itself: no other thumb has to do with it, or what the touches wrote is not there any more, or is the end
    /// of a longer word.
    var standingTextOfOneWord: StandingText? {
        guard swipeTouches.mayBeOneWord, let standing = standingText(of: swipeTouches) else { return nil }
        guard !standing.text.isEmpty else { return standing }
        let beginsWord = settings.inputMode == .english
            ? !SwipeTypingText.needsLeadingSpace(textBeforeCaret: standing.textBefore)
            : SwipedTail.separator(behind: standing.textBefore).isEmpty
        return beginsWord ? standing : nil
    }

    private func standingText(of touches: SwipeTouches) -> StandingText? {
        let isEnglish = settings.inputMode == .english
        guard !isEnglish || !hasWrittenInThisTurn || touches.standing == nil else { return nil }
        var text = isEnglish
            ? controllerContext.textDocumentProxy.documentContextBeforeInput ?? ""
            : composingManager.rawInput
        // The keyboard's own behind an English word.
        if touches.standing?.word != nil, HostTextWriter.isSpaceOrOwnNbsp(text.last) {
            text.removeLast()
        }
        return touches.standingText(endOf: text).map { standing in
            StandingText(text: standing, textBefore: String(text.dropLast(standing.count)))
        }
    }
}

extension KeyboardAction {
    /// The letter of a key that a swipe can pass through, in lower case.
    var swipeLetter: String? {
        guard case let .character(character) = self else { return nil }
        return SwipeTypingKeys.letter(forCharacter: character)
    }
}
