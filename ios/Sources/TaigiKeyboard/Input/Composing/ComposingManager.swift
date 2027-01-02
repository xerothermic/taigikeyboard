// iOS composing manager — thin wrapper between the Rust composing engine and KeyboardKit / SwiftUI.
// Engine state (phase / rawInput) lives in Rust; this only mirrors it and dispatches effects.

import Foundation
import Observation

/// Minimal write-only view of the composing-context state that the keyboard
/// extension needs updated when composing starts/stops. KeyboardKit's
/// `KeyboardContext` conforms via `KeyboardContext+Composing` so this
/// wrapper stays Foundation-only.
protocol ComposingContextSink: AnyObject {
    var isComposingText: Bool { get set }
}

/// iOS platform wrapper around the Rust shared-core composing engine
/// (`engine/composing` crate, accessed through
/// `RustEngineBridge.composing*` methods).
///
/// Engine state (phase + raw input) lives inside
/// the Rust singleton `EngineHandle`; this wrapper:
/// - mirrors the latest response into Observation-tracked properties for SwiftUI,
/// - dispatches the bridge-emitted `Effect[]` through `ComposingDelegate`
///   in proto-list order,
/// - notifies the `ComposingContextSink` once state is settled.
///
/// Lifecycle: `currentGeneration` ticks once per real input-context
/// change (per plan §4.2 + Codex P1.4). The bridge passes it on every call;
/// the engine compares against last-seen and silently drops state on
/// mismatch.
@Observable
public class ComposingManager: ComposingStateProvider, ContinuousCandidateFetcher {
    // MARK: - Observable Mirror

    public private(set) var isComposing: Bool = false
    public private(set) var composingText: String = ""
    public private(set) var rawInput: String = ""

    // MARK: - Lifecycle Generation

    /// Bumped by `KeyboardViewController` lifecycle hooks (commit 11) when
    /// a real input-context change is detected. Engine-side generation
    /// mismatch then drops state silently before applying the next request.
    @ObservationIgnored
    private(set) var currentGeneration: UInt64 = 1

    /// `true` while the platform is dispatching effects from a self-driven
    /// commit. Suppresses redundant generation bumps from `textWillChange`
    /// firing on candidate taps / self-commits. Platform suppression flag —
    /// not view state — so excluded from the observation graph.
    @ObservationIgnored
    public internal(set) var selfCommitInProgress: Bool = false

    /// The clock candidates are ranked by, in milliseconds since 1970; tests set their own.
    @ObservationIgnored
    var currentTimeMs: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }

    /// When the letters being composed last changed, on that clock. Their candidates are those of that
    /// moment, however late they are asked for: the word before them counts for ten seconds only
    /// (`behavioral-invariants.md` §56), and what Space picks after a pause must be the first one on screen.
    @ObservationIgnored
    private var lastEditMs: Int64 = 0

    /// The words swiped into `rawInput` as the swipes left them, in order: each one's text begins the next
    /// one's. Kept while `rawInput` begins with it, so a Backspace that takes back what came after a swiped
    /// word leaves that word as it was.
    @ObservationIgnored
    private var swipedTails: [SwipedTail] = []

    /// The swiped word `rawInput` ends in, nil when something else came last.
    private var swipedTail: SwipedTail? {
        swipedTails.last.flatMap { $0.rawInput == rawInput ? $0 : nil }
    }

    /// The English word that came first among the candidates of `rawInput`, empty when a Taigi one did; nil
    /// until they have been fetched.
    @ObservationIgnored
    private var leadingEnglishWord: String?

    /// What else the letters of `rawInput` were listed as, by their touches or the swipe that wrote them: a pick
    /// of such a row puts that in the place of `rawInput` (`isCurrent`).
    @ObservationIgnored
    private var listedRawInputs: Set<String> = []

    // MARK: - Collaborators

    @ObservationIgnored
    private weak var contextSink: ComposingContextSink?

    @ObservationIgnored
    weak var delegate: (any ComposingDelegate)?

    /// The next-word envelope (`NextWordController.requestContext`) sent with
    /// every request that can commit, nail or reset, so the engine applies the
    /// composition's next-word handshake in the same call and answers
    /// `.nextWordDecided`. Unset (a preview keyboard, a test), the engine drops
    /// the handshake and nothing is learned.
    @ObservationIgnored
    var nextWordContext: (() -> Taigi_Engine_NextWordContext)?

    private let settingsProvider: EngineSettingsProvider
    /// What tells what the letters being composed were meant to write, besides the letters. Nil in a preview
    /// keyboard and a test without it.
    private let pendingLetters: PendingLetters?
    private let logger = DebugLogger(category: "ComposingManager")

    // MARK: - Init

    init(
        settingsProvider: EngineSettingsProvider = SharedSettings.shared,
        pendingLetters: PendingLetters? = nil,
    ) {
        self.settingsProvider = settingsProvider
        self.pendingLetters = pendingLetters
    }

    /// `pendingLetters` while the letters are read by more than themselves.
    private var lettersRead: PendingLetters? {
        let settings = settingsProvider.current
        return settings.isEnglishAmongTaigi || settings.isTaigiCorrected ? pendingLetters : nil
    }

    /// What the letters being composed go on with in the document; nothing while none of them may be English.
    var front: PendingLetters.Front {
        lettersRead?.front ?? .nothing
    }

    func setContextSink(_ sink: ComposingContextSink) {
        contextSink = sink
    }

    /// Called by `KeyboardViewController` lifecycle hooks (per plan §4.2)
    /// when a NEW input context is detected. Subsequent bridge calls carry
    /// the bumped generation; engine drops stale state silently. The mirror
    /// goes at once, so the next key does not act on a composition the engine
    /// will have dropped by then.
    // CROSS-PLATFORM INVARIANT — mirrors Android `ComposingManager.bumpGeneration`.
    public func bumpGeneration() {
        currentGeneration &+= 1
        apply(.noop)
    }

    // MARK: - Composing Operations

    public func startComposing(with text: String) {
        logger.debug("[COMPOSE] fn=startComposing text='\(text)'")
        let settings = settingsProvider.current
        apply(RustEngineBridge.composingStart(
            text,
            settings: settings,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        ))
    }

    /// Adds a typed `char`. Right behind a swiped word a letter begins a word of its own, as a swiped one
    /// does, while a tone or the nasal mark still belongs to the word (`SwipedTail`).
    public func appendCharacter(_ char: String) {
        logger.debug("[COMPOSE] fn=appendCharacter char='\(char)'")
        guard let swipedTail else {
            append(char)
            return
        }
        if let marked = swipedTail.adding(char) {
            append(char, leaving: marked)
        } else {
            append(SwipedTail.separator(behind: rawInput) + char)
        }
    }

    /// Whether `char`, typed now, begins a word of its own behind a swiped one (`appendCharacter`).
    func beginsWord(_ char: String) -> Bool {
        swipedTail.map { $0.adding(char) == nil } ?? false
    }

    /// Goes on with the word being composed, also with a swiped one: `it` and `'s` are one word.
    func append(apostrophe: String) {
        append(apostrophe)
    }

    /// Adds the likeliest of `readings`, all that a swipe may mean, as a word of its own, or begins a
    /// composition with it. The candidates hold the words of the others too for as long as the swiped one
    /// ends the text (`fetchContinuousCandidates`).
    func appendSwipedWord(_ readings: [RustEngineBridge.TouchReading]) {
        logger.debug("[COMPOSE] fn=appendSwipedWord readings=\(readings.count)")
        let separator = SwipedTail.separator(behind: rawInput)
        guard let word = readings.first?.word, let tail = SwipedTail(readings, behind: rawInput + separator) else { return }
        append(separator + word, leaving: tail)
    }

    /// Writes a swiped word in place of `text`, the end of the pending text, which the same swipe wrote before it was
    /// over, or keys that went with it (`SwipeTouches`). What is in front of it stays. `readings` as above.
    func replaceEnd(_ text: String, withSwipedWord readings: [RustEngineBridge.TouchReading]) {
        logger.debug("[COMPOSE] fn=replaceEnd len=\(text.count) readings=\(readings.count)")
        let textBefore = String(rawInput.dropLast(text.count))
        guard let tail = SwipedTail(readings, behind: textBefore) else { return }
        replacePending(
            with: tail.rawInput,
            swipedTails: swipedTails.filter { textBefore.hasPrefix($0.rawInput) } + [tail],
        )
    }

    /// Takes `text`, the end of the pending text, out of it with the space in front of it. Not for all of the text:
    /// that would end the composition.
    func dropEnd(_ text: String) {
        logger.debug("[COMPOSE] fn=dropEnd len=\(text.count)")
        var textBefore = rawInput.dropLast(text.count)
        if textBefore.last == " " {
            textBefore.removeLast()
        }
        replacePending(with: String(textBefore))
    }

    private func replacePending(with text: String, swipedTails: [SwipedTail]? = nil) {
        apply(
            RustEngineBridge.composingReplacePending(
                with: text,
                settings: settingsProvider.current,
                generation: currentGeneration,
                nextWordContext: nextWordContext?(),
            ),
            swipedTails: swipedTails,
        )
    }

    /// `tail`: the swiped word `text` leaves the composition with, if it does.
    private func append(_ text: String, leaving tail: SwipedTail? = nil) {
        apply(
            RustEngineBridge.composingAppend(
                text,
                settings: settingsProvider.current,
                generation: currentGeneration,
                nextWordContext: nextWordContext?(),
            ),
            swipedTails: tail.map { swipedTails + [$0] },
        )
    }

    // The hyphen is the POJ / TL syllable separator.
    public func appendHyphen() {
        logger.debug("[COMPOSE] fn=appendHyphen")
        let settings = settingsProvider.current
        apply(RustEngineBridge.composingAppendHyphen(
            settings: settings,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        ))
    }

    /// One TPS key, idle or composing: the engine applies the TPS auto-correct
    /// and inserts it. Returns false when the engine refused the key — a Space
    /// the syllable-separator rule turns down — so the caller handles it itself.
    @discardableResult
    public func tpsKey(_ key: String) -> Bool {
        logger.debug("[COMPOSE] fn=tpsKey key='\(key)'")
        let transition = RustEngineBridge.composingTpsKey(
            key,
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        )
        apply(transition)
        return !transition.effects.isEmpty
    }

    /// The ↻ key while composing: the engine turns the glyph before the caret into the next member
    /// of its ring, as typed (`TpsCycle`); a glyph in no ring changes nothing.
    public func tpsCycle(_ rings: [[String]]) {
        logger.debug("[COMPOSE] fn=tpsCycle rings=\(rings.count)")
        apply(RustEngineBridge.composingTpsCycle(
            rings,
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        ))
    }

    // MARK: - v3.5.8 Phase 7B — Continuous-input adapters

    /// Synchronous span-local candidate query. Read-only; engine returns the
    /// current `Phase::Continuous { raw }` candidate set in score-desc order.
    /// Returns `[]` when not in Continuous phase, when no syllable inventory
    /// is installed, or when the FST returns no hits — the caller cannot
    /// distinguish these cases (Codex Risk 4: graceful degrade is OK because
    /// the lexicon path then handles the same input via its own search).
    ///
    /// One fetch: the engine reads the user's own data itself — the counts,
    /// the custom dictionary (unless the setting turns it off) and the learned
    /// phrases — and ranks in the same call
    /// (`docs/architecture/user-data-engine-roadmap.md` P7b). `nowMs` is the
    /// clock its recency ranking reads, here the time of the last edit, so that
    /// every fetch for the same letters lists the same (`lastEditMs`).
    /// CROSS-PLATFORM INVARIANT — mirrors desktop-core
    /// `ComposingManager::fetch_candidates`.
    ///
    /// While the text ends in a swiped word, the words of its other readings are
    /// listed along (`behavioral-invariants.md` §68), while the letters may be an
    /// English word, that too (§70), and where their keys were hit beside the ones
    /// meant, what was meant (§71).
    ///
    /// Bridge-failure handling distinguishes "engine returned Idle" (legit
    /// reset — a `bumpGeneration` the engine saw first; apply the Idle
    /// transition, return `[]`) from "FFI roundtrip failed" (engine state
    /// unchanged — apply nothing, return `[]`): applying the synthesized
    /// `.noop` would clobber the mirror with false Idle state. Codex PR #265
    /// r3216857164.
    public func fetchContinuousCandidates() -> [RustEngineBridge.ContinuousCandidate] {
        let settings = settingsProvider.current
        let fetched = RustEngineBridge.composingFetchAtPos(
            settings: settings,
            generation: currentGeneration,
            nowMs: lastEditMs,
            alternativeRaws: swipedTail?.otherRawInputs ?? [],
            pendingWord: lettersRead?.pendingWord(rawInput, swiped: swipedTail?.readings ?? []),
            // §34/S22 — invert of the Show Typed Text First setting.
            literalRomanCandidateDisabled: !settings.isLiteralRomanCandidateEnabled,
        )
        if fetched.isBridgeFailure {
            return []
        }
        apply(fetched.transition)
        let candidates = fetched.candidates ?? []
        listedRawInputs.formUnion(candidates.compactMap(\.pendingRaw))
        leadingEnglishWord = candidates.first.flatMap { $0.cellScript == .english ? $0.roman : nil } ?? ""
        return candidates
    }

    /// TL / POJ: the English word that one swiped now comes right after, empty when there is none: that of the
    /// letters being composed where it comes first, for it is picked before another word goes behind it
    /// (`ActionHandler.beginWord`), or the one in the document. One picked already the engine knows itself.
    /// `standingText`: the end of the letters, of which the swipe makes one word; it comes before that then.
    func englishWordBeforeSwipe(over standingText: String) -> String {
        guard settingsProvider.current.isEnglishAmongTaigi, let pendingLetters else { return "" }
        guard isComposing else { return pendingLetters.wordBeforeCaret }
        guard standingText.isEmpty else { return rawInput == standingText ? pendingLetters.wordBefore : "" }
        if leadingEnglishWord == nil {
            _ = fetchContinuousCandidates()
        }
        return leadingEnglishWord ?? ""
    }

    /// Typed letters whose keys were likely hit beside the ones meant give way to what was meant: to the letters
    /// that the first candidate reads (§71). For where no candidate is picked, yet what was typed is left behind.
    func takeUpLeadingSpelling() {
        guard settingsProvider.current.isTaigiCorrected, isComposing, swipedTail == nil,
              let spelling = fetchContinuousCandidates().first?.pendingRaw
        else { return }
        logger.debug("[COMPOSE] fn=takeUpLeadingSpelling len=\(spelling.count)")
        replacePending(with: spelling)
    }

    /// Commit one Continuous candidate. The pick MUST come verbatim from a
    /// `ContinuousCandidate` returned by an immediately preceding
    /// `fetchContinuousCandidates()` call — the engine collapses to noop on
    /// UTF-8/syllable boundary violations, so caller-side validation is
    /// unnecessary.
    ///
    /// The engine resolves the document text, counts the pick (R5), and
    /// answers what the pick did — the outcome callers gate the auto space on.
    /// Model B mid-commit (nail) emits `[UpdatePreedit(whole composition),
    /// RefreshCandidates]` and stays
    /// Continuous; final-commit (`consumedBytes >= pending.utf8.count`)
    /// emits `[CommitTextReplacingPreedit(whole composition),
    /// ClearCandidates, ResetCandidateContext, NextWordDecided]`
    /// and exits Continuous; a stale generation or a rejected pick emits
    /// nothing and answers `.ignored`, as does a pick of another reading of a
    /// swiped word that no longer ends the text (`isCurrent`).
    public func commitContinuous(
        _ pick: RustEngineBridge.ContinuousPick,
        hostCursor: RustEngineBridge.HostCursorContext? = nil,
    ) -> RustEngineBridge.ContinuousCommitOutcome {
        logger.debug(
            "[COMPOSE] fn=commitContinuous script=\(pick.script) "
                + "canonicalLen=\(pick.canonicalText.count) "
                + "consumedBytes=\(pick.consumedBytes) syllCount=\(pick.syllableCount)",
        )
        guard isCurrent(pick) else { return .ignored }
        var pick = pick
        if pick.pendingRaw == nil, settingsProvider.current.inputMode != .tps,
           rawInput.utf8.dropFirst(Int(pick.consumedBytes)).first == UInt8(ascii: " ")
        {
            // A cell drawn before the next word was written ends with its letters: the space behind them goes
            // along, as with one drawn now (§67).
            pick.consumedBytes += 1
        }
        // What a pick at the front leaves composing may still end in the swiped word.
        let front = String(decoding: (pick.pendingRaw ?? rawInput).utf8.prefix(Int(pick.consumedBytes)), as: UTF8.self)
        let tailsLeft = swipedTails.compactMap { $0.removing(front: front) }
        let result = RustEngineBridge.composingCommitContinuous(
            pick,
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
            hostCursor: hostCursor,
        )
        let prepends: Bool = if case let .finalized(_, _, prependsLeadingSpace, _, _) = result.outcome {
            prependsLeadingSpace
        } else {
            false
        }
        applyAsSelfCommit(
            result.transition,
            prependsLeadingSpace: prepends,
            swipedTails: tailsLeft,
            englishWord: pick.script == .english ? pick.roman : nil,
        )
        if result.outcome == .nailed {
            pendingLetters?.wordPicked()
        }
        return result.outcome
    }

    /// Whether `pick` still reads the text. The pick of another reading of a swiped word, or of another spelling
    /// of typed letters, puts that in the text's place (`ContinuousPick.pendingRaw`), which is too late once the
    /// text has changed.
    private func isCurrent(_ pick: RustEngineBridge.ContinuousPick) -> Bool {
        guard let pendingRaw = pick.pendingRaw else { return true }
        return listedRawInputs.contains(pendingRaw) || swipedTail?.otherRawInputs.contains(pendingRaw) == true
    }

    /// Commits the Continuous candidate `pick` with `text` right behind it, as one document write
    /// (`RustEngineBridge.composingConfirmThenInsert`): a mark typed while composing that writes the
    /// first candidate in front of itself. The composition is over unless the answer is `.ignored`.
    func commitContinuous(
        _ pick: RustEngineBridge.ContinuousPick,
        thenInsert text: String,
        hostCursor: RustEngineBridge.HostCursorContext? = nil,
    ) -> RustEngineBridge.ContinuousCommitOutcome {
        logger.debug("[COMPOSE] fn=commitContinuousThenInsert script=\(pick.script) len=\(text.count)")
        guard isCurrent(pick) else { return .ignored }
        let result = RustEngineBridge.composingConfirmThenInsert(
            pick,
            text: text,
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
            hostCursor: hostCursor,
        )
        let prepends: Bool = if case let .finalized(_, _, prependsLeadingSpace, _, _) = result.outcome {
            prependsLeadingSpace
        } else {
            false
        }
        applyAsSelfCommit(result.transition, prependsLeadingSpace: prepends)
        return result.outcome
    }

    /// Resolve one NextWord prediction tap (D1): the engine answers what the
    /// tap writes into the document and counts the usage itself; the
    /// composition is left as it is. `nil` → write nothing.
    public func commitPrediction(
        _ pick: RustEngineBridge.PredictionPick,
        hostCursor: RustEngineBridge.HostCursorContext? = nil,
    ) -> RustEngineBridge.PredictionCommit? {
        logger.debug("[COMPOSE] fn=commitPrediction script=\(pick.script) romanLen=\(pick.roman.count)")
        return RustEngineBridge.composingCommitPrediction(
            pick,
            settings: settingsProvider.current,
            generation: currentGeneration,
            hostCursor: hostCursor,
        )
    }

    func resolveIdleKey(
        text: String,
        isBareSpace: Bool,
        isExternalText: Bool,
        hostCursor: RustEngineBridge.HostCursorContext?,
    ) -> RustEngineBridge.IdleAutoSpaceResolution {
        RustEngineBridge.composingResolveIdleKey(
            text: text,
            isBareSpace: isBareSpace,
            isExternalText: isExternalText,
            settings: settingsProvider.current,
            generation: currentGeneration,
            hostCursor: hostCursor,
        )
    }

    func disarmAutoSpace() {
        RustEngineBridge.composingDisarmAutoSpace(generation: currentGeneration)
    }

    func recordExternalCommit(_ text: String) {
        RustEngineBridge.composingRecordExternalCommit(
            text,
            settings: settingsProvider.current,
            generation: currentGeneration,
        )
    }

    /// Steps the caret inside `rawInput`; false when it could not move. What is typed where it goes is
    /// typed into the text and no more behind a swiped word.
    @discardableResult
    func moveCaret(_ direction: Taigi_Engine_CaretDirection) -> Bool {
        guard isComposing else { return false }
        swipedTails = []
        let transition = RustEngineBridge.composingMoveCaret(
            direction,
            settings: settingsProvider.current,
            generation: currentGeneration,
        )
        apply(transition)
        return !transition.effects.isEmpty
    }

    /// Runs `edit` with the caret right before `suffix`, the end of `rawInput`,
    /// then puts the caret back at the end. A step is one scalar of `rawInput`.
    func editBeforeSuffix(_ suffix: String, _ edit: () -> Void) {
        moveCaret(.end)
        for _ in suffix.unicodeScalars {
            moveCaret(.left)
        }
        edit()
        moveCaret(.end)
    }

    /// Takes the last character back, and with the first letter of a word the space the keyboard wrote in front
    /// of it (`SwipedTail`). Under TPS the space is a key of its own, the mark of a tone.
    public func deleteBackward() {
        logger.debug("[COMPOSE] fn=deleteBackward")
        deleteCharacterBackward()
        if rawInput.last == " ", settingsProvider.current.inputMode != .tps {
            deleteCharacterBackward()
        }
    }

    private func deleteCharacterBackward() {
        apply(RustEngineBridge.composingDeleteBackward(
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        ))
    }

    /// Returns what the commit did (`.finalized` carries the engine's
    /// auto-space verdict for the Return key).
    @discardableResult
    public func commitComposition(
        hostCursor: RustEngineBridge.HostCursorContext? = nil,
    ) -> RustEngineBridge.ContinuousCommitOutcome {
        logger.debug("[COMPOSE] fn=commitComposition")
        // Model B (§10.3 + v3.5.8 Phase 9 Finding 2): finalize the WHOLE
        // current composition. Route through `CommitRaw` — under Continuous
        // the engine commits `Σ nailed.display_text + derived(pending)` (the
        // whole composition) and applies its terminal next-word handshake; it builds the
        // string from engine state, so there is no prefix duplication.
        // Idle → `CommitRaw` is a no-op.
        let result = RustEngineBridge.composingCommitRaw(
            settings: settingsProvider.current,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
            hostCursor: hostCursor,
        )
        let prepends: Bool = if case let .finalized(_, _, prependsLeadingSpace, _, _) = result.outcome {
            prependsLeadingSpace
        } else {
            false
        }
        applyAsSelfCommit(result.transition, prependsLeadingSpace: prepends)
        return result.outcome
    }

    @discardableResult
    public func commitPreeditThenInsertExternal(
        _ text: String,
        hostCursor: RustEngineBridge.HostCursorContext? = nil,
    ) -> RustEngineBridge.ContinuousCommitOutcome {
        logger.debug("[COMPOSE] fn=commitPreeditThenInsertExternal len=\(text.count)")
        let settings = settingsProvider.current
        let result = RustEngineBridge.composingCommitPreeditThenInsertExternal(
            text,
            settings: settings,
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
            hostCursor: hostCursor,
        )
        let prepends: Bool = if case let .finalized(_, _, prependsLeadingSpace, _, _) = result.outcome {
            prependsLeadingSpace
        } else {
            false
        }
        applyAsSelfCommit(result.transition, prependsLeadingSpace: prepends)
        return result.outcome
    }

    // Clears the composition without committing it.
    public func reset() {
        logger.debug("[COMPOSE] fn=reset")
        applyAsSelfCommit(RustEngineBridge.composingReset(
            generation: currentGeneration,
            nextWordContext: nextWordContext?(),
        ))
    }

    // MARK: - Apply Transition (three-phase, see boundary doc §2.4)

    // `apply` as one of the IME's own writes (`performAsSelfCommit`).
    private func applyAsSelfCommit(
        _ transition: RustEngineBridge.ComposingTransition,
        prependsLeadingSpace: Bool = false,
        swipedTails: [SwipedTail]? = nil,
        englishWord: String? = nil,
    ) {
        performAsSelfCommit {
            apply(
                transition,
                prependsLeadingSpace: prependsLeadingSpace,
                swipedTails: swipedTails,
                englishWord: englishWord,
            )
        }
    }

    /// Runs `body` with `selfCommitInProgress` set, which keeps the IME's own
    /// document writes from reading as a field switch — including a commit
    /// the platform writes after the engine call returned (iOS
    /// `HostTextWriter.endEvent`).
    func performAsSelfCommit(_ body: () -> Void) {
        selfCommitInProgress = true
        defer { selfCommitInProgress = false }
        body()
    }

    /// `tails`: the swiped words the text may end in from now on, nil where they are those it held before.
    /// `englishWord`: the one that a commit ends in, if it does.
    private func apply(
        _ transition: RustEngineBridge.ComposingTransition,
        prependsLeadingSpace: Bool = false,
        swipedTails tails: [SwipedTail]? = nil,
        englishWord: String? = nil,
    ) {
        // Phase 1 — mutate observable mirror (guarded-inequality writes keep
        // idle→idle silent and avoid redundant SwiftUI invalidation).
        if isComposing != transition.isComposing {
            isComposing = transition.isComposing
            if isComposing {
                lettersRead?.compositionBegins()
            }
        }
        if rawInput != transition.rawInput {
            lettersRead?.lettersChanged(from: rawInput, to: transition.rawInput)
            leadingEnglishWord = nil
            listedRawInputs = []
            rawInput = transition.rawInput
            lastEditMs = currentTimeMs()
            swipedTails = (tails ?? swipedTails).filter { rawInput.hasPrefix($0.rawInput) }
        }
        if !transition.effects.isEmpty || !transition.isComposing, composingText != transition.displayText {
            composingText = transition.displayText
        }

        // Phase 2 — execute platform effects in proto-list order.
        for effect in transition.effects {
            if case let .commitTextReplacingPreedit(text) = effect {
                pendingLetters?.lastWord = englishWord
                delegate?.execute(.commitTextReplacingPreedit(prependsLeadingSpace ? " " + text : text))
            } else {
                delegate?.execute(effect)
            }
        }

        // Phase 3 — notify composing-context sink once state is settled.
        contextSink?.isComposingText = transition.isComposing
    }
}
