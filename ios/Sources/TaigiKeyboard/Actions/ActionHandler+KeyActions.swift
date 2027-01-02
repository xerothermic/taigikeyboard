// ActionHandler extension: per-key action handlers (character, space, backspace, return).
// Each handler returns true if handled (skips KeyboardKit default).

import Foundation
import KeyboardKit
import UIKit

extension ActionHandler {
    // MARK: - Character Input

    /// Returns true if handled (skip KeyboardKit default)
    ///
    /// `picksFirstCandidate`: whether a mark may write the first candidate in front of itself
    /// (`commitFirstCandidate(before:)`).
    func handleCharacterInput(_ char: String, picksFirstCandidate: Bool = true) -> Bool {
        let currentCase = keyboardContext.keyboardCase
        let autoCap = keyboardContext.settings.isAutocapitalizationEnabled

        logger.debug("[AUTOCAP][INPUT] char='\(char)' keyboardCase=\(String(describing: currentCase)) autoCap=\(autoCap)")

        guard !char.isEmpty else {
            return false
        }

        // The ↻ key of a TPS custom layout types nothing: while composing it turns the glyph before
        // the caret into the next of its key's ring (engine `TpsCycle`); idle it does nothing, and the
        // next-word row stays.
        if char == CustomLayout.cycleKey, settings.inputMode == .tps {
            if composingManager.isComposing, let layout = settings.activeCustomLayout {
                composingManager.tpsCycle(layout.cycleRings)
            }
            return true
        }

        // Unified case transformation. Adapter: KK's Keyboard.KeyboardCase →
        // RustEngineBridge.CaseTransformLetterCase. `autoCap` is read for
        // logging only — `transformInputCase` ignores it, as the legacy
        // `CaseTransformer.transformForInput` did.
        let processedChar = RustEngineBridge.transformInputCase(
            char,
            letterCase: currentCase.asLetterCase,
            isNasalMarkerUppercaseEnabled: settings.isNasalMarkerUppercaseEnabled,
        )

        // TPS keys go to the engine one key per op (`TpsKey`): it applies the
        // TPS auto-correct against the composition itself.
        let isTPS = settings.inputMode == .tps

        logger.debug("[AUTOCAP][INPUT] processedChar='\(processedChar)'")

        // English mode: insert directly, skip composing; punctuation still swaps
        // with an auto space a suggestion pick wrote (`hello ` + `,` → `hello, `). A mark
        // ends the word as a space does.
        if settings.inputMode == .english {
            takeBackEnglishLetter(before: processedChar)
            forgetEnglishWord(continuedBy: processedChar)
            substituteEnglishWord(before: processedChar)
            typedTouches.typing(processedChar) {
                insertNonComposingCharacter(processedChar)
            }
            spendSingleShift()
            return true
        }

        // Taigi mode (POJ/TL/TPS) composing logic

        // Standalone digit: route through non-composing insertion so Han-Lo
        // look-behind can prepend a leading space after Hanji (`我` + `1` → `我 1`).
        // Digits only enter composing as tone markers appended to existing romanization.
        if !composingManager.isComposing, processedChar.first?.isNumber == true {
            if nextWordController.isShowing {
                nextWordController.clearDisplay()
            }
            insertNonComposingCharacter(processedChar)
            return true
        }

        // Composing characters (letters, TPS symbols, hyphen, ˙) → enter composing
        if isComposingCharacter(processedChar) {
            if composingManager.isComposing {
                if isTPS {
                    composingManager.tpsKey(processedChar)
                } else if processedChar == "-" {
                    composingManager.appendHyphen()
                } else {
                    appendLetter(processedChar)
                }
            } else {
                // Not composing: clear any NextWord suggestions before entering composing
                if nextWordController.isShowing {
                    nextWordController.clearDisplay()
                }
                if isTPS {
                    composingManager.tpsKey(processedChar)
                } else {
                    typedTouches.typing(processedChar) {
                        composingManager.startComposing(with: processedChar)
                    }
                }
            }
        } else if composingManager.isComposing, processedChar.first?.isNumber == true {
            // Digit while composing → tone marker
            if isTPS {
                composingManager.tpsKey(processedChar)
            } else {
                composingManager.appendCharacter(processedChar)
            }
        } else if Self.apostrophes.contains(processedChar), isApostropheOfEnglishWord {
            composingManager.append(apostrophe: processedChar)
        } else {
            // Non-composing char (punctuation, symbols, etc.) → commit then output (D14).
            // With Space Picks First Candidate on, the commit is the first candidate's.
            let wasWrittenWithCandidate = picksFirstCandidate && commitFirstCandidate(before: processedChar)
            let wasComposing = composingManager.isComposing
            if wasComposing, picksFirstCandidate {
                takeUpLeadingSpelling(before: processedChar)
            }
            if wasComposing {
                commitCompositionWithLeadingHyphenSwallow()
                applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: true)
            }
            // Model B §10.3: the engine commit (commitComposition→CommitRaw)
            // already applies the terminal next-word handshake (records the
            // association). Punctuation SUPPRESSES the next-word *display*
            // (converges with Space; resolves the iOS/Android Model-B
            // divergence). Unconditional on this path — mirrors Android's
            // unconditional `clearCandidates()` on the punctuation path so a
            // stale strip is also cleared when NextWord was showing and we
            // were NOT composing (Codex pre-impl P1). clearDisplay() bumps the
            // NextWord generation so the in-flight prediction query is dropped
            // stale; it is a cheap no-op when nothing is showing.
            nextWordController.clearDisplay()
            if wasComposing {
                hostText.insert(processedChar)
                composingManager.recordExternalCommit(processedChar)
                didUpdateEngineAutoSpaceInEvent = true
            } else if !wasWrittenWithCandidate {
                insertNonComposingCharacter(processedChar)
            }
            // Text going into the document without passing through a
            // composition is still context: a full stop typed here is what
            // ends the sentence the next-word learning would otherwise carry
            // across (§40; mirrors desktop-core `note_character_typed_outside_composition`).
            if NextWordController.isContextCharacterOutsideComposition(processedChar) {
                nextWordController.noteCharacterTypedOutsideComposition(processedChar)
            }
            return true
        }

        if Self.consumesSingleShift(processedChar) {
            spendSingleShift()
        }

        return true
    }

    /// A letter typed while composing in romanization: right behind a swiped word it begins one of its own.
    private func appendLetter(_ letter: String) {
        typedTouches.typing(letter) {
            if composingManager.beginsWord(letter) {
                beginWord(isEnglish: false) { composingManager.appendCharacter(letter) }
            } else {
                composingManager.appendCharacter(letter)
            }
        }
    }

    /// True when `text` starts with an ASCII digit (`0`–`9`), excluding
    /// full-width and other Unicode numerals (`５`, `²`, `①`, `٣`).
    // CROSS-PLATFORM INVARIANT — mirrors Android `TextInputKeyHandler.kt` `isAsciiDigit`.
    static func isAsciiDigit(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first else { return false }
        return scalar.value >= 0x30 && scalar.value <= 0x39
    }

    /// What was typed or swiped spends a one-shot Shift. Caps Lock stays, and so does a Shift under a finger.
    func spendSingleShift() {
        if keyboardContext.keyboardCase == .uppercased, !isShiftPressed {
            keyboardContext.keyboardCase = .lowercased
        }
    }

    /// Whether typing `char` spends a one-shot Shift: only a cased letter does.
    /// Tone digits, the hyphen, TPS Bopomofo and TPS tone marks carry no case,
    /// so a Shift stays armed across them for the next letter.
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.kt
    // `consumesSingleShift`. Drift causes silent divergence.
    static func consumesSingleShift(_ char: String) -> Bool {
        guard let first = char.unicodeScalars.first else { return false }
        return first.properties.isUppercase || first.properties.isLowercase
    }

    /// Insert a non-composing character (punctuation / symbol), applying the
    /// auto-space "smart punctuation" swap: when auto-space is active and the
    /// character just before the cursor is the auto-inserted trailing space,
    /// attaching punctuation deletes that space and re-inserts it AFTER the
    /// punctuation (`guá ` + `?` → `guá? `, never `guá ?`). A full-width
    /// attaching mark and a joiner take the space's place instead
    /// (`taigi ` + `，` → `taigi，`; `hōo ` + `·` → `hōo·`).
    // CROSS-PLATFORM INVARIANT — mirrors Android
    // TextInputKeyHandler.commitNonComposingCharacter. Drift causes silent divergence.
    private func insertNonComposingCharacter(_ char: String) {
        if insertPunctuationOverEnglishSpace(char) {
            return
        }
        let proxy = controllerContext.textDocumentProxy
        if settings.inputMode == .english {
            // D13: symmetric Han-Lo look-behind for Latin letters, ASCII digits, or Hanji (`我|` + `h` → `我 h`, `我|` + `1` → `我 1`, `100|` + `箍` → `100 箍`).
            if settings.isAutoSpaceEnabled,
               settings.isHanLoAutoSpaceEnabled,
               char.first?.isLetter == true || Self.isAsciiDigit(char)
            {
                let hostCursor = hostText.cursorContext(caretMatchesArm: false)
                let res = composingManager.resolveIdleKey(
                    text: char,
                    isBareSpace: false,
                    isExternalText: true,
                    hostCursor: hostCursor,
                )
                didUpdateEngineAutoSpaceInEvent = true
                engineBareHanjiArmed = res.nextArm == .autoSpaceArmBareHanji
                if res.action == .idleAutoSpacePrependLeadingSpaceToText {
                    hostText.insert(res.replacementText)
                    return
                }
            }
            hostText.insert(char)
            return
        }

        // A mark typed in the same event as the candidate before it (`insertGridMark`): the
        // candidate is still held, so its auto space is swapped in the held text, not in the host.
        if let hostCursor = hostText.heldCommitCursorContext() {
            if engineSpaceArmed,
               RustEngineBridge.isAttachingPunctuation(char) || RustEngineBridge.isJoinerPunctuation(char)
            {
                let res = composingManager.resolveIdleKey(
                    text: char,
                    isBareSpace: false,
                    isExternalText: false,
                    hostCursor: hostCursor,
                )
                if res.action == .idleAutoSpaceSwapPrecedingSpaceWithText {
                    hostText.replaceHeldTrailingSpace(with: res.replacementText)
                } else {
                    hostText.insert(char)
                }
                applyEngineArm(res.nextArm, fromMarkedCommit: true)
            } else {
                hostText.insert(char)
                composingManager.recordExternalCommit(char)
                applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: true)
            }
            return
        }

        // Attaching punctuation and the khinsiann `·` joiner when the engine has
        // an armed space: delegate to `ResolveIdleKey` (op 47).
        if wasEngineSpaceArmedAtEventStart,
           RustEngineBridge.isAttachingPunctuation(char) || RustEngineBridge.isJoinerPunctuation(char)
        {
            let preBefore = proxy.documentContextBeforeInput ?? ""
            let preAfter = proxy.documentContextAfterInput
            let hostCursor = hostText.cursorContext(caretMatchesArm: hostText.matchesArmedCaretAnchor())
            let res = composingManager.resolveIdleKey(
                text: char,
                isBareSpace: false,
                isExternalText: false,
                hostCursor: hostCursor,
            )
            if res.action == .idleAutoSpaceSwapPrecedingSpaceWithText {
                hostText.deleteBackward()
                hostText.insert(res.replacementText)
                applyEngineArm(
                    res.nextArm,
                    fromMarkedCommit: false,
                    preBefore: String(preBefore.dropLast()),
                    written: res.replacementText,
                    after: preAfter,
                )
                return
            }
            applyEngineArm(res.nextArm, fromMarkedCommit: false)
            hostText.insert(char)
            return
        }

        // Idle non-composing Latin letters, ASCII digits, or Hanji: symmetric Han-Lo look-behind prepend only.
        if settings.isAutoSpaceEnabled,
           settings.isHanLoAutoSpaceEnabled,
           settings.inputMode != .tps,
           char.first?.isLetter == true || Self.isAsciiDigit(char)
        {
            let hostCursor = hostText.cursorContext(caretMatchesArm: false)
            let res = composingManager.resolveIdleKey(
                text: char,
                isBareSpace: false,
                isExternalText: true,
                hostCursor: hostCursor,
            )
            applyEngineArm(res.nextArm, fromMarkedCommit: false)
            if res.action == .idleAutoSpacePrependLeadingSpaceToText {
                hostText.insert(res.replacementText)
                return
            }
            hostText.insert(char)
            return
        }

        hostText.insert(char)
        if wasEngineSpaceArmedAtEventStart || engineBareHanjiArmed {
            composingManager.recordExternalCommit(char)
            applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: false)
        }
    }

    /// Attaching punctuation over the space an English pick wrote after its word, for a key and
    /// for a symbol-panel pick (`insertExternalText`): `have ` + `?` → `have? `, still armed, so
    /// `?!` chains; a full-width mark leaves no space (`have ` + `？` → `have？`). The pick wrote
    /// that space whatever Auto-Space says, so the swap asks no setting either. False, and
    /// nothing written, for any other text, for a space the user typed, and with a selection.
    func insertPunctuationOverEnglishSpace(_ char: String) -> Bool {
        // The arm first: it is down for almost every keystroke, which keeps the engine and the
        // host off the common path.
        guard wasEnglishAutoSpaceArmedAtEventStart, RustEngineBridge.isAttachingPunctuation(char) else { return false }
        let proxy = controllerContext.textDocumentProxy
        guard (proxy.selectedText ?? "").isEmpty,
              hostText.matchesArmedCaretAnchor(),
              HostTextWriter.isSpaceOrOwnNbsp(proxy.documentContextBeforeInput?.last)
        else { return false }
        let docBefore = proxy.documentContextBeforeInput ?? ""
        let docAfter = proxy.documentContextAfterInput
        let charAfter = docAfter?.first.map(String.init) ?? ""
        let isSpaced = RustEngineBridge.isSpacedPunctuation(char)
            && !Self.charAfterSuppressesTrailingSpace(charAfter)
        let written = isSpaced ? char + " " : char
        hostText.deleteBackward()
        hostText.insert(written)
        if isSpaced {
            armEnglishAutoSpace(textBefore: String(docBefore.dropLast()), written: written, textAfter: docAfter)
        } else {
            hostText.clearArmedCaretAnchor()
        }
        return true
    }

    // MARK: - Space

    // Do not add drag detection here — ActionHandler.handle intercepts the spacebar drag gesture first.
    func handleSpaceAction() -> Bool {
        // English mode: write the word the strip highlights, then insert the space directly
        if settings.inputMode == .english {
            substituteEnglishWord(before: " ")
            insertSpaceOrDoubleSpacePeriod(isFullWidthPunctuation: false)
            return true
        }

        // TPS mode: space as tone 1/4 syllable boundary marker (like Microsoft
        // Zhuyin's space for tone 1). The engine takes it while the syllable has
        // no tone mark and does not already end in a space; otherwise it refuses
        // the key and Space commits below.
        if settings.inputMode == .tps, composingManager.isComposing, composingManager.tpsKey(" ") {
            return true
        }

        // Taigi mode (POJ/TL)
        if composingManager.isComposing {
            if commitFirstCandidateWithSpace() {
                return true
            }
            takeUpLeadingSpelling(before: " ")
            // Model B §10.3: the engine commit (commitComposition→CommitRaw)
            // applies the terminal next-word handshake → records the
            // association (the SOLE association source; the old manual
            // `process(triggerPrediction:false)` double-recorded it). Space
            // SUPPRESSES the next-word *display*: clearDisplay() AFTER the
            // commit bumps the NextWord generation so the engine's in-flight
            // prediction query is dropped stale.
            commitCompositionWithLeadingHyphenSwallow()
            writeSpaceBehindCommit()
            nextWordController.clearDisplay()
        } else if let period = insertSpaceOrDoubleSpacePeriod(isFullWidthPunctuation: settings.isFullWidthPunctuation) {
            // The period ends the sentence for next-word learning, as a typed one would (§40).
            nextWordController.noteCharacterTypedOutsideComposition(period)
        }
        return true
    }

    /// Whether an idle Space press should be absorbed by the auto-inserted space
    /// already in front of the caret (`INVARIANT_AUTO_SPACE_SWALLOW_FIRST_IDLE_SPACE`).
    /// Requires the provenance arm + live candidate-spacing switch, a collapsed
    /// caret, and a space immediately before it.
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.kt
    // `shouldSwallowIdleSpace`. Drift causes silent divergence.
    static func shouldSwallowIdleSpace(
        isAutoSpaceSwapArmed: Bool,
        hasSelection: Bool,
        textBeforeCaret: String?,
    ) -> Bool {
        isAutoSpaceSwapArmed && !hasSelection && textBeforeCaret?.last == " "
    }

    /// The spaces a double-space period replaces: every ASCII space the text
    /// before the caret ends in, so the period lands right after the word.
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.doubleSpaceTrailingSpaces.
    static func doubleSpaceTrailingSpaces(in textBeforeCaret: String) -> Int {
        textBeforeCaret.unicodeScalars.reversed().prefix(while: { $0 == " " }).count
    }

    /// The end of the text before the caret the double-space rule reads: every
    /// trailing ASCII space and the Character before them, however many spaces.
    /// A trailing `\u{00A0}` counts as a space only when the prior swallowed
    /// idle Space proved it was our auto-inserted one (`wasOwnNbsp`).
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.doubleSpaceTail (UTF-16 units)
    // over normalizeDoubleSpaceLookbehind.
    static func doubleSpaceTail(of textBeforeCaret: String, wasOwnNbsp: Bool = false) -> String {
        let normalized = (wasOwnNbsp && textBeforeCaret.last == "\u{00A0}")
            ? String(textBeforeCaret.dropLast()) + " "
            : textBeforeCaret
        return String(normalized.suffix(doubleSpaceTrailingSpaces(in: normalized) + 1))
    }

    /// Absorbs the first idle Space when a space the keyboard wrote itself is armed before
    /// a collapsed caret (`shouldSwallowIdleSpace`), marking it with `notePlainSpace()`
    /// so a rapid second Space can still trigger double-space-to-period. Not the Space that
    /// follows a Space which picked the first candidate: that one asked for the space it got
    /// (`commitFirstCandidateWithSpace`), so this is the second press already. Otherwise
    /// writes a space, or — when the previous event was a space press that wrote
    /// or swallowed a space, nothing is selected and the engine's
    /// `doubleSpacePeriod` earns a period — replaces the spaces before the caret
    /// with it, so the period sits on the word: `word ` → `word. `, and the same
    /// however many spaces already stood after the word before the first press
    /// (the auto space after a pick, or spaces typed earlier): `word     ` → `word. `.
    /// Always on, no setting. Returns the period written, or nil for a
    /// plain/swallowed space.
    // CROSS-PLATFORM INVARIANT — mirrors Android
    // TextInputKeyHandler.commitSpaceOrDoubleSpacePeriod. Drift causes silent divergence.
    @discardableResult
    private func insertSpaceOrDoubleSpacePeriod(isFullWidthPunctuation: Bool) -> String? {
        let proxy = controllerContext.textDocumentProxy
        var isOwnNbspBeforeCaret = plainSpaceWasOwnNbspAtEventStart
        if wasEnglishAutoSpaceArmedAtEventStart {
            // The space an English pick wrote is there whatever Auto-Space says, so taking it
            // up asks no setting.
            let hasSelection = !(proxy.selectedText ?? "").isEmpty
            let textBeforeCaret = hasSelection ? nil : proxy.documentContextBeforeInput
            let caretMatchesArm = hostText.matchesArmedCaretAnchor()
            let normalizedBefore: String? = (caretMatchesArm && textBeforeCaret?.last == "\u{00A0}")
                ? textBeforeCaret.map { String($0.dropLast()) + " " }
                : textBeforeCaret
            if caretMatchesArm,
               Self.shouldSwallowIdleSpace(
                   isAutoSpaceSwapArmed: true,
                   hasSelection: hasSelection,
                   textBeforeCaret: normalizedBefore,
               )
            {
                hostText.clearArmedCaretAnchor()
                notePlainSpace(wasOwnNbsp: textBeforeCaret?.last == "\u{00A0}")
                return nil
            }
        } else if settings.inputMode != .english, wasEngineSpaceArmedAtEventStart {
            let caretMatchesArm = hostText.matchesArmedCaretAnchor()
            isOwnNbspBeforeCaret = caretMatchesArm && proxy.documentContextBeforeInput?.last == "\u{00A0}"
            if millisSincePlainSpace == nil {
                let hostCursor = hostText.cursorContext(caretMatchesArm: caretMatchesArm)
                let res = composingManager.resolveIdleKey(
                    text: " ",
                    isBareSpace: true,
                    isExternalText: false,
                    hostCursor: hostCursor,
                )
                applyEngineArm(res.nextArm, fromMarkedCommit: false)
                if res.action == .idleAutoSpaceSwallowPrecedingSpaceOnly {
                    notePlainSpace(wasOwnNbsp: isOwnNbspBeforeCaret)
                    return nil
                }
            }
        }
        let tail = Self.doubleSpaceTail(
            of: proxy.documentContextBeforeInput ?? "",
            wasOwnNbsp: isOwnNbspBeforeCaret,
        )
        // The selection is read last: most second spaces earn no period.
        let replacement: String? = if let millis = millisSincePlainSpace,
                                      let period = RustEngineBridge.doubleSpacePeriod(
                                          textBeforeCaret: tail,
                                          millisSincePlainSpace: millis,
                                          fullWidth: isFullWidthPunctuation,
                                          isEnglish: settings.inputMode == .english,
                                      ),
                                      (proxy.selectedText ?? "").isEmpty
        {
            period
        } else {
            nil
        }
        if engineBareHanjiArmed {
            composingManager.disarmAutoSpace()
            applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: false)
        }
        guard let replacement else {
            hostText.insert(" ")
            notePlainSpace()
            return nil
        }
        for _ in 0 ..< Self.doubleSpaceTrailingSpaces(in: tail) {
            hostText.deleteBackward()
        }
        hostText.insert(replacement)
        return replacement.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Backspace

    /// One delete. `deletesWord`: a step of a Backspace held for long (`BackspaceHold`), which takes
    /// a whole word from the document; a composition loses one character either way.
    func handleBackspaceAction(deletesWord: Bool = false) -> Bool {
        let caseBefore = String(describing: keyboardContext.keyboardCase)
        logger.debug("[AUTOCAP][BACKSPACE] BEFORE delete: \(caseBefore)")

        // Right after a swipe: the whole swiped word goes (English: with the spaces the swipe
        // wrote around it; Taigi: its letters in the pre-edit).
        if takeBackSwipedText() {
            return true
        }

        // English mode: take back the word just written unasked, or delete directly
        if settings.inputMode == .english {
            if !takeBackEnglishSubstitutionByBackspace() {
                deleteInDocument(wholeWord: deletesWord)
            }
            let caseAfter = String(describing: keyboardContext.keyboardCase)
            logger.debug("[AUTOCAP][BACKSPACE] AFTER delete: \(caseAfter)")
            return true
        }

        // Taigi mode
        if composingManager.isComposing {
            composingManager.deleteBackward()
        } else {
            deleteInDocument(wholeWord: deletesWord)
            handleBackspaceForNextWord()
        }

        let caseAfter = String(describing: keyboardContext.keyboardCase)
        logger.debug("[AUTOCAP][BACKSPACE] AFTER delete: \(caseAfter)")
        return true
    }

    /// Deletes the selection, else the character before the caret, or with `wholeWord` the word
    /// there (`BackspaceWord`). A host that reports no text loses one character.
    private func deleteInDocument(wholeWord: Bool) {
        let proxy = controllerContext.textDocumentProxy
        let textBeforeCaret = backspaceHold.textBeforeCaret(reported: proxy.documentContextBeforeInput)
        // A selection is deleted whole and leaves the text before it as it was.
        let hasSelection = !(proxy.selectedText ?? "").isEmpty
        let wordLength = wholeWord && !hasSelection ? BackspaceWord.length(atEndOf: textBeforeCaret ?? "") : 0
        let deleteCount = max(wordLength, 1)
        for _ in 0 ..< deleteCount {
            hostText.deleteBackward()
        }
        guard let textBeforeCaret else { return }
        noteBackspaceEdit(EnglishBackspaceEdit(deleting: hasSelection ? 0 : deleteCount, from: textBeforeCaret))
    }

    /// Re-predict NextWord after backspace based on last remaining character.
    /// Extracts context from text proxy, then delegates to NextWordController.
    func handleBackspaceForNextWord() {
        let reported = controllerContext.textDocumentProxy.documentContextBeforeInput
        let textBeforeCursor = backspaceHold.textBeforeCaret(reported: reported) ?? ""
        let trimmedText = textBeforeCursor.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedText.isEmpty {
            nextWordController.resetAndClearUI()
            return
        }

        // Re-predict based on last remaining character (not a word selection — no association recording)
        nextWordController.rePredictAfterBackspace(lastChar: String(trimmedText.last!))
    }

    // MARK: - Return

    func handleReturnAction() -> Bool {
        // English mode: correct the word, then insert the newline directly
        if settings.inputMode == .english {
            substituteEnglishWord(before: "\n")
            hostText.insert("\n")
            return true
        }

        // Taigi mode
        if composingManager.isComposing {
            // Read before the commit, so a host callback cannot change the field first.
            let isActionField = Self.isActionReturnKey(controllerContext.textDocumentProxy.returnKeyType)

            // Enter commits the composition as rendered, not a converted
            // candidate, so English words pass through without tone
            // conversion (Google Pinyin convention: Enter = raw Latin text,
            // Space = converted text).
            //
            // Model B §10.3: `commitComposition()`→CommitRaw → the engine's
            // Continuous final-commit emits the terminal
            // next-word handshake (trigger on), applied in the same call and run
            // by `nextWordController.applyComposingDecision` → records the association +
            // predicts. Enter KEEPS the engine prediction (nothing clears
            // after; only auto-space inserts a literal). The old manual
            // `process(requireRomanMode:true)` was redundant — in swapped
            // mode it no-op'd (so the engine effect already drove
            // behavior since Phase 9 Item 3), in non-swapped mode it
            // double-recorded the association. Removing it is
            // behavior-preserving and makes the engine effect the SOLE
            // source (§10.3).
            let outcome = commitCompositionWithLeadingHyphenSwallow()

            // The first Return in an action field (Send / Search / Go …) only
            // confirms the composition, with no auto space; the next Return
            // runs the action (CROSS-PLATFORM INVARIANT — mirrors Android
            // TextInputKeyHandler.handleEnter).
            if isActionField {
                if case let .finalized(_, _, _, appendsTrailingSpace, nextArm) = outcome {
                    if appendsTrailingSpace {
                        composingManager.disarmAutoSpace()
                        applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: true)
                    } else {
                        applyEngineArm(nextArm, fromMarkedCommit: true)
                    }
                }
                return true
            }

            // Auto-space follows what the engine judged for this commit
            // (`CommitResolution.appends_trailing_space` / `next_arm`).
            if case let .finalized(_, _, _, appendsTrailingSpace, nextArm) = outcome {
                if appendsTrailingSpace {
                    hostText.insert(" ")
                }
                applyEngineArm(nextArm, fromMarkedCommit: true)
            }
            return true
        } else {
            hostText.insert("\n")
        }
        return true
    }

    /// Whether the host labels Return as an action (Send, Search, Go …) rather
    /// than a newline. A hint only — the host decides what Return does.
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.kt
    // `editorActionForEnter`.
    static func isActionReturnKey(_ returnKeyType: UIReturnKeyType?) -> Bool {
        switch returnKeyType {
        case nil, .default:
            false
        case .go, .google, .join, .next, .route, .search, .send, .yahoo, .done, .emergencyCall, .continue:
            true
        @unknown default:
            false
        }
    }
}
