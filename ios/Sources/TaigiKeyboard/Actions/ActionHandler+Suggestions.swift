// ActionHandler extension: suggestion selection (Continuous and NextWord prediction taps, auto space).

import Foundation
import KeyboardKit

extension ActionHandler {
    // MARK: - Suggestion Selection

    func handleSuggestionSelection(_ suggestion: AutocompleteSuggestion) {
        // Continuous candidate (R5): the engine resolves what the pick writes
        // from the candidate's own scripts under the live settings, counts the
        // pick, and answers the auto-space verdict — so Continuous commits match
        // macOS / Windows / Linux / Android by construction. The pick is read
        // off the suggestion's metadata, never its view-rewritten `text`.
        if suggestion.additionalInfo["isContinuous"] == "true" {
            // Strict-required metadata (Item 4 fork F2=A): missing → drop the
            // tap. Committing the cell text without it would lose
            // `consumedBytes` and corrupt `Phase::Continuous { raw }` alignment.
            guard let pick = Self.continuousPick(for: suggestion) else {
                logger.debug(
                    "[SELECT] continuous metadata decode failed; dropping tap. "
                        + "additionalInfo=\(suggestion.additionalInfo.description)",
                )
                return
            }
            let outcome = commitContinuousPick(pick)
            if pick.script == .english, case .finalized(_, _, _, appendsTrailingSpace: false, _) = outcome {
                writeOwnSpaceBehindEnglishWord()
            }
            return
        }

        // Every composing-time candidate is a Continuous one (above), so what
        // remains is a NextWord prediction tap or a plain insert.
        guard suggestion.additionalInfo["isNextWord"] == "true" else {
            hostText.insert(suggestion.text)
            return
        }

        // A NextWord prediction tap (D1): the engine resolves what it writes
        // from the prediction's own scripts under the live settings and counts
        // the pick — the strip / overlay may have rewritten `text` (the swap,
        // the TPS rendering), so the pick is read off the metadata.
        let pick = Self.predictionPick(for: suggestion)
        let proxy = controllerContext.textDocumentProxy
        let preBefore = proxy.documentContextBeforeInput ?? ""
        let preAfter = proxy.documentContextAfterInput
        let caretMatches = wasEngineSpaceArmedAtEventStart
            && !hostText.hasActiveMarkedRegion
            && hostText.matchesArmedCaretAnchor()
        let hostCursor = hostText.cursorContext(caretMatchesArm: caretMatches)
        guard let commit = composingManager.commitPrediction(pick, hostCursor: hostCursor) else {
            logger.debug(
                "[SELECT] prediction ignored by the engine; dropping tap. "
                    + "additionalInfo=\(suggestion.additionalInfo.description)",
            )
            return
        }
        if commit.swallowsPrecedingAutoSpace {
            hostText.deleteBackward()
        }
        let written = (commit.prependsLeadingSpace ? " " : "")
            + commit.text
            + (commit.appendsTrailingSpace ? " " : "")
        hostText.insert(written)
        logger.debug("[SELECT] prediction script=\(pick.script) textToCommit='\(written)'")
        let baseBefore = commit.swallowsPrecedingAutoSpace ? String(preBefore.dropLast()) : preBefore
        applyEngineArm(
            commit.nextArm,
            fromMarkedCommit: false,
            preBefore: baseBefore,
            written: written,
            after: preAfter,
        )

        // NextWord learns the reading as sent, so it gets the canonical TL,
        // never the rendered `roman` (POJ in POJ mode; a POJ → TL fold would
        // misread TL `eng` / `ek`).
        nextWordController.process(text: pick.canonicalText, roman: pick.canonicalTl)
    }

    /// Commits a Continuous candidate and returns what the engine made of it. Auto-space only on the
    /// FINAL commit, as the engine judged what the pick wrote (romanization, no trailing `-`, §23); a
    /// nail keeps composing and a stale / rejected pick wrote nothing.
    @discardableResult
    private func commitContinuousPick(
        _ pick: RustEngineBridge.ContinuousPick,
    ) -> RustEngineBridge.ContinuousCommitOutcome {
        let hostCursor = hostText.cursorContext(caretMatchesArm: compositionCaretMatchesArm)
        let outcome = composingManager.commitContinuous(pick, hostCursor: hostCursor)
        if case let .finalized(_, _, _, appendsTrailingSpace, nextArm) = outcome {
            requestSwallowPrecedingSpaceIfNeeded(for: outcome)
            if appendsTrailingSpace {
                hostText.insert(" ")
            }
            applyEngineArm(nextArm, fromMarkedCommit: true)
        }
        return outcome
    }

    /// Where the text or the line ends, a tapped English word takes the keyboard's own space, written whatever
    /// Auto-Space says, as in the English input mode (`insertEnglishPick`): an attaching mark takes its place
    /// and a Space press takes it up.
    private func writeOwnSpaceBehindEnglishWord() {
        guard let charAfter = hostText.heldCommitCursorContext()?.charAfter,
              charAfter.first.map(\.isNewline) ?? true
        else { return }
        hostText.insert(" ")
        composingManager.recordExternalCommit(" ")
        englishAutoSpaceArmed = true
        hostText.armCaretAnchorOnEndEvent()
    }

    // MARK: - Space Picks First Candidate

    /// The first candidate of the composition as it stands, as a tap on its cell would pick it; nil
    /// while Space Picks First Candidate is off, in a field for an address, or when there is none. An
    /// English word among Taigi (§70) is what was typed, as Space would leave it, and needs no such setting.
    /// It is none where a field takes no correction (`paul.smith` to sign in with is no `Paul.smith`), and none
    /// behind other letters: those go on with a word (`check` and `ed`), and with what Backspace left of an
    /// English one they are nothing but its end.
    /// Asked of the engine: the strip shows the candidates of a key a moment after it, and Space may be faster.
    private func firstCandidatePick() -> RustEngineBridge.ContinuousPick? {
        guard settings.isSpacePickEnabled || settings.isEnglishAmongTaigi,
              composingManager.isComposing, !keyboardContext.isAddressField,
              composingManager.front != .restOfLastWord
        else { return nil }
        let candidates = composingManager.fetchContinuousCandidates().prefix(1)
        let pick = TaigiAutocompleteService.buildContinuousSuggestions(from: Array(candidates))
            .first
            .flatMap(Self.continuousPick(for:))
        guard pick?.script == .english else { return settings.isSpacePickEnabled ? pick : nil }
        return isAutocorrectionAllowed && composingManager.front == .nothing ? pick : nil
    }

    /// Space while composing writes the first candidate, and the next words follow in the strip, as
    /// after a tap on it. Behind romanization goes the space that was pressed; Hanji stands without
    /// one. A candidate that covers only part of the letters leaves the rest composing, for the next
    /// Space. False when nothing was picked: the letters are then committed as typed.
    func commitFirstCandidateWithSpace() -> Bool {
        guard let pick = firstCandidatePick() else { return false }
        switch commitContinuousPick(pick) {
        case .ignored:
            return false
        case .nailed:
            return true
        case let .finalized(_, _, _, appendsTrailingSpace, _) where pick.script == .english:
            if appendsTrailingSpace {
                // The space is the one that was pressed, as behind a word typed without a pick: no Hanji that
                // follows takes it up.
                disarmAutoSpace()
                notePlainSpace()
            } else {
                writeSpaceBehindCommit()
            }
            return true
        case let .finalized(earnsAutoSpace, _, _, appendsTrailingSpace, _):
            if appendsTrailingSpace {
                // The keyboard's own space, which a mark may still take the place of; it is also the
                // one this press asked for.
                notePlainSpace()
            } else if earnsAutoSpace {
                writeSpaceBehindCommit()
            }
            return true
        }
    }

    /// `text`, entered while composing, writes the first candidate in front of itself: what Space picks
    /// for a word, a mark picks at the end of a sentence. One step of the engine and one host write, as
    /// on the desktops, where a mark confirms the highlighted candidate (§23). False when nothing was
    /// written: nothing is picked (`firstCandidatePick`), no candidate takes in all the letters, or they may
    /// be part of an address, before `@` or in the field of a web search. A mark ends the composition, so
    /// letters that a candidate leaves over could not be looked at again, as after a Space: `hello,` would be
    /// half a word of Hanji.
    func commitFirstCandidate(before text: String) -> Bool {
        guard !isPartOfAddress(text), let pick = firstCandidatePick(),
              Int(pick.consumedBytes) >= (pick.pendingRaw ?? composingManager.rawInput).utf8.count
        else {
            return false
        }
        let hostCursor = hostText.cursorContext(caretMatchesArm: compositionCaretMatchesArm)
        let outcome = composingManager.commitContinuous(pick, thenInsert: text, hostCursor: hostCursor)
        guard case let .finalized(_, _, _, _, nextArm) = outcome else { return false }
        requestSwallowPrecedingSpaceIfNeeded(for: outcome)
        applyEngineArm(nextArm, fromMarkedCommit: true)
        return true
    }

    /// Whether the mark `text` may stand within an address and not behind a word.
    private func isPartOfAddress(_ text: String) -> Bool {
        text == "@" || keyboardContext.textInputType == .webSearch
    }

    /// Space Picks First Candidate off: Space, or the mark `text`, writes the letters, and with Auto-Correction
    /// (Taigi) as they were most likely meant. Return leaves them as they are.
    func takeUpLeadingSpelling(before text: String) {
        guard !settings.isSpacePickEnabled, text == " " || !isPartOfAddress(text) else { return }
        composingManager.takeUpLeadingSpelling()
    }

    // MARK: - English Words in Taigi

    /// A word begins right behind the one being composed: swiped, or by a letter typed behind a swiped one.
    /// `add` puts it there. Taigi words may wait together, and the candidates take them one by one; an English
    /// one is no part of that. So it is picked before another word follows it, and before an English one Space's
    /// pick is made of what waits. The composition goes on with the words picked in front of it: to write them
    /// and begin another one is no single host write (`HostTextWriter`).
    ///
    /// Typed letters that go on waiting are by then what they were most likely meant to be: behind a swiped word
    /// their touches are not read any more (§71).
    ///
    /// Returns the letters still waiting in front of the new word.
    @discardableResult
    func beginWord(isEnglish: Bool, _ add: () -> Void) -> String {
        composingManager.takeUpLeadingSpelling()
        while settings.isEnglishAmongTaigi, !SwipedTail.separator(behind: composingManager.rawInput).isEmpty,
              let pick = firstCandidatePick(), pick.pendingRaw == nil, isEnglish || pick.script == .english
        {
            if pick.consumedBytes >= composingManager.rawInput.utf8.count {
                // With nothing behind it the pick would end the composition.
                add()
                commitContinuousPick(pick)
                return ""
            }
            guard commitContinuousPick(pick) == .nailed else { break }
        }
        let front = composingManager.rawInput
        add()
        return front
    }

    static let apostrophes = ["'", "’"]
    /// Single letters with which `i'm`, `o'clock` and `c'mon` begin. They are not among the candidates (§70).
    private static let lettersBeforeApostrophe = ["i", "o", "c"]

    /// Whether an apostrophe typed now goes on with an English word being composed (`it's`) and does not end a
    /// Taigi one: the letters, or a word they begin (`isn't`), are among the candidates.
    var isApostropheOfEnglishWord: Bool {
        guard settings.isEnglishAmongTaigi, composingManager.isComposing else { return false }
        let letters = composingManager.rawInput.lowercased()
        return Self.lettersBeforeApostrophe.contains(letters) || composingManager.fetchContinuousCandidates().contains { candidate in
            let word = candidate.roman.lowercased()
            return candidate.cellScript == .english && (word == letters || word.hasPrefix(letters + "'"))
        }
    }

    /// Whether a word goes on behind `action`: in English behind any apostrophe.
    func isApostropheInsideAWord(_ action: KeyboardAction) -> Bool {
        guard case let .character(character) = action, Self.apostrophes.contains(character) else { return false }
        return settings.inputMode == .english || isApostropheOfEnglishWord
    }

    /// The space of a Space press that committed the word before it. It joins the held commit, so the
    /// host gets one write (`HostTextWriter`, #352), and is the first half of a double space, as after
    /// a word typed without composing.
    // CROSS-PLATFORM INVARIANT — mirrors Android TextInputKeyHandler.handleSpace.
    func writeSpaceBehindCommit() {
        hostText.insert(" ")
        composingManager.recordExternalCommit(" ")
        applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: true)
        notePlainSpace()
    }

    // MARK: - Suggestion Helpers

    /// The engine request for a Continuous candidate tap, read off the
    /// suggestion's metadata alone (`TaigiAutocompleteService.continuousSidechannels`)
    /// — the view may have rewritten `text` (`CandidateCellHelper.suggestionToHandle`:
    /// the swap, the TPS rendering). `nil` when a strict key is missing.
    static func continuousPick(for suggestion: AutocompleteSuggestion) -> RustEngineBridge.ContinuousPick? {
        let info = suggestion.additionalInfo
        guard let canonicalText = info["displayText"],
              let roman = info["roman"],
              let consumedBytes = info["consumedBytes"].flatMap(UInt32.init),
              let syllableCount = info["syllableCount"].flatMap(UInt32.init)
        else {
            return nil
        }
        return RustEngineBridge.ContinuousPick(
            script: commitScript(for: suggestion),
            roman: roman,
            canonicalText: canonicalText,
            // Absent only when the pick carries no reading (TPS-OOV) → "" → the
            // engine uses the raw committed slice for NextWord.
            associationTl: info["canonicalTl"] ?? "",
            hanji: info["hanji"],
            consumedBytes: consumedBytes,
            syllableCount: syllableCount,
            pendingRaw: info["pendingRaw"],
        )
    }

    /// Which script a Continuous tap commits: a §42 split cell the one its
    /// marker names, an English word itself, every other cell what the output
    /// settings lead with. A
    /// defective marker is declined by `CandidateCellScript.marker`, so the
    /// cell commits the lead, as the render guard shows it.
    // CROSS-PLATFORM INVARIANT — mirrors android CandidateClickHandler.kt `commitScript`.
    static func commitScript(for suggestion: AutocompleteSuggestion) -> Taigi_Engine_CommitScript {
        switch CandidateCellScript.marker(for: suggestion) {
        case CandidateCellScript.hanji: .hanji
        case CandidateCellScript.roman: .roman
        case CandidateCellScript.english: .english
        default: .lead
        }
    }

    /// The engine request for a NextWord prediction tap, read off the
    /// suggestion's metadata (`ActionHandler.predictionIdentity`) — never its
    /// view-rewritten `text` / `subtitle`. A §42 split cell commits the script
    /// its marker names (`commitScript(for:)`); a split cell whose own script
    /// is missing commits the lead, as a Continuous pick does.
    static func predictionPick(for suggestion: AutocompleteSuggestion) -> RustEngineBridge.PredictionPick {
        let info = suggestion.additionalInfo
        return RustEngineBridge.PredictionPick(
            script: commitScript(for: suggestion),
            roman: info["roman"] ?? "",
            hanji: info["hanzi"] ?? "",
            canonicalTl: info["canonicalTl"] ?? "",
            canonicalText: info["displayText"] ?? "",
        )
    }

    /// Whether a candidate or prediction commit may take the engine's earned
    /// space: Auto-Space is on, or Annotate in Brackets is (EFFECTIVE, so never
    /// under Romanization Only) — bracket units are always spaced apart, as one
    /// composition already spaces them (`INVARIANT_BRACKETS_SPACE_CANDIDATE_COMMITS`,
    /// roadmap D2). Also gates the swap of that space. Not for the Return
    /// commit (`handleReturnAction`), which is not a bracket unit, nor for an
    /// English pick, which is spaced as English is (`EnglishWordEdit.replacement`).
    // CROSS-PLATFORM INVARIANT — mirrors android/.../candidates/CandidateClickHandler.kt
    // `spacesCandidateCommits`. Drift causes silent divergence (one platform gluing
    // bracket units).
    static func spacesCandidateCommits(
        isAutoSpaceEnabled: Bool,
        isOutputBothScripts: Bool,
    ) -> Bool {
        isAutoSpaceEnabled || isOutputBothScripts
    }

    /// `spacesCandidateCommits` over the live settings.
    var isCandidateSpacingOn: Bool {
        Self.spacesCandidateCommits(
            isAutoSpaceEnabled: settings.isAutoSpaceEnabled,
            isOutputBothScripts: settings.isOutputBothScripts,
        )
    }

    /// True when `charAfter` is horizontal whitespace (including `\u{00A0}` NBSP
    /// and `\u{3000}` ideographic space), attaching punctuation or a closing mark
    /// (D10 best-effort 1-char look-ahead). Mirrors `engine/composing/src/auto_space.rs::char_after_suppresses_trailing`
    /// for mobile English mode (D13).
    // CROSS-PLATFORM INVARIANT — mirrors android/.../composing/HostCursorProbe.kt charAfterSuppressesTrailingSpace.
    static func charAfterSuppressesTrailingSpace(_ charAfter: String) -> Bool {
        guard let first = charAfter.unicodeScalars.first else { return false }
        let isLineBreak = first == "\n" || first == "\r"
            || first == "\u{000B}" || first == "\u{000C}"
            || first == "\u{0085}" || first == "\u{2028}" || first == "\u{2029}"
        if first.properties.isWhitespace, !isLineBreak {
            return true
        }
        return ["〉", "》", "’", "”", "\""].contains(charAfter) || RustEngineBridge.isAttachingPunctuation(charAfter)
    }
}
