import Foundation
import KeyboardKit
import UIKit

/// TaigiKeyboard action handler — dispatches keyboard gestures to per-action handlers.
///
/// **Action flow** (gesture → output):
/// 1. `handle(_:on:)` — KeyboardKit entry point: a key acts on its release, or when another key goes
///    down first (`HeldKeys`); Backspace on touch-down, on repeats and on a slide (`handleBackspace`)
/// 2. `handleTaigiSpecificAction` — dispatches by action type
/// 3. Per-action handlers (in extension files):
///    - `handleCharacterInput` → composing / direct output  (KeyActions)
///    - `handleSpaceAction` → commit composing / insert space  (KeyActions)
///    - `handleReturnAction` → commit raw or selected candidate  (KeyActions)
///    - `handleBackspaceAction` → delete / re-predict NextWord  (KeyActions)
///    - `handleSuggestionSelection` → commit + frequency + NextWord  (Suggestions)
/// 4. `nextWordController` — a composing commit's decision (`applyComposingDecision`, learned in the engine call);
///    a prediction tap or a character typed outside a composition (`process`)  (NextWordController)
public class ActionHandler: StandardKeyboardActionHandler {
    // MARK: - Properties

    let logger = DebugLogger(category: "ActionHandler")

    let settings = SharedSettings.shared
    public private(set) lazy var composingManager: ComposingManager = .init(pendingLetters: PendingLetters(
        typedTouches: typedTouches,
        textBeforeCaret: { [weak self] in self?.hostText.textBeforeCaret ?? "" },
        isEnglishCorrected: { [weak self] in
            guard let self else { return false }
            return settings.isEnglishAutocorrectEnabled && isAutocorrectionAllowed
        },
        isTaigiCorrected: { [weak self] in
            guard let self else { return false }
            return settings.isTaigiCorrected && isAutocorrectionAllowed
        },
    ))
    let nextWordController = NextWordController()

    /// The keyboard's own writes to the host document (issue #352).
    lazy var hostText = HostTextWriter(
        proxy: { [unowned self] in
            controllerContext.textDocumentProxy
        },
        performAsSelfCommit: { [unowned self] body in
            composingManager.performAsSelfCommit(body)
        },
        typedTouches: typedTouches,
    )

    /// English, and letters being composed in Taigi: where the fingers came down for the letters written last.
    let typedTouches = TypedTouches()

    /// Tracks engine `idle_arm` space state (`RomanSpace` / `BracketSpace`)
    /// so idle keys only call `ResolveIdleKey` when armed (roadmap D9).
    var engineSpaceArmed = false

    /// Tracks engine `idle_arm == BareHanji` for `defer` disarming.
    var engineBareHanjiArmed = false

    /// Tracks an auto-space written by an English-mode suggestion pick or
    /// punctuation swap (D13); `engine/composing` has no `RecordExternalCommit`
    /// arming `RomanSpace`.
    var englishAutoSpaceArmed = false

    /// True when any idle auto-space or bare-Hanji provenance arm is live.
    var hasAnyAutoSpaceArm: Bool {
        engineSpaceArmed || engineBareHanjiArmed || englishAutoSpaceArmed
    }

    /// Whether the active composition inherited an armed auto-space whose
    /// caret anchor matched the host document when composing began.
    var compositionCaretMatchesArm = false

    /// Event-start snapshots consumed in `performInputEvent`.
    var wasEngineSpaceArmedAtEventStart = false
    var wasEnglishAutoSpaceArmedAtEventStart = false
    var didUpdateEngineAutoSpaceInEvent = false

    /// Uptime of the space the previous event's space press wrote, or nil. Not
    /// set by a space the keyboard adds itself (after a pick), which is no
    /// press: the first press after one writes nothing and is noted all the
    /// same (`shouldSwallowIdleSpace`), and a double space replaces it together
    /// with its own first space (`insertSpaceOrDoubleSpacePeriod`). Event-scoped
    /// like the arm: any other key or candidate tap in between clears it, so
    /// `Space → Backspace → Space` never reads as a double space.
    private var plainSpaceUptime: TimeInterval?
    private var plainSpaceUptimeAtEventStart: TimeInterval?
    private var plainSpaceWasOwnNbsp = false
    private(set) var plainSpaceWasOwnNbspAtEventStart = false

    /// Space-bar flick: KeyboardKit still tracks a flick as a press of the space bar, so the
    /// release it sends is held back while the touch may be a flick (`SpaceFlickController`).
    private var spaceFlickGate = SpaceFlickReleaseGate()

    /// The set of keys on screen: under a finger that stays where it is, another one has other keys.
    struct KeyPage: Equatable {
        let type: Keyboard.KeyboardType
        let inputMode: InputMode
        /// `,` and `，` are one key, which 文/A turns.
        let isFullWidth: Bool
    }

    /// The keys under a finger, which type in the order they went down.
    var heldKeys = HeldKeys<KeyboardAction, KeyPage>() {
        didSet { TaigiCallouts.typedHeldKeys = heldKeys.typedKeys }
    }

    /// The two keys that shape the keyboard when they are held together (ergonomic layouts).
    var shapingPair = ShapingPair()

    /// The finger on Shift or on a page key, which may slide on to another key (`ActionHandler+KeySlide`).
    var keySlide: KeySlide? {
        didSet {
            if keySlide?.target != oldValue?.target {
                showSlideTarget?(keySlide?.target)
            }
        }
    }

    /// Has the key that the finger has slid to look pressed, and no other one any more.
    var showSlideTarget: ((KeyMap.Key?) -> Void)?

    /// The page that the keyboard goes back to by itself: at once with the key that the letters come back with, else as
    /// soon as no finger is on the keyboard.
    var pageReturn = PageReturn()
    /// The key that typed on its press and took the marks away with that, until another one goes down.
    private var keyTypedOnPress: KeyboardAction?

    /// The page draws some of its keys twice, like the split keyboard: the fan of the ergonomic layouts does.
    var hasTwinKeys = false

    /// The key that opened a long-press callout last: a callout that is open is its own.
    private var lastCalloutKey: KeyboardAction?

    /// The cell of that callout which is picked; 0 is the first one, above the key.
    private var calloutCell = 0

    /// The key whose callout the lift under way picked from, until the lift's `.end` says which key it was of.
    private var pickedKey: KeyboardAction?

    /// The Backspace key while a finger holds it (`ActionHandler+Backspace`).
    var backspaceHold = BackspaceHold()

    /// The finger on Backspace left without a lift that KeyboardKit reported. KeyboardKit may have the key pressed
    /// still (`GestureButton`), and then sends the next touch on it without its touch-down.
    var isBackspaceTouchDownMissing = false

    /// When the last finger left the keyboard, and whether the system took it away; nil while one may be on it
    /// (`TouchPresenceRecognizer`).
    private var untouched: (since: TimeInterval, isCancelled: Bool)?

    /// How long after the last finger left KeyboardKit may still report its lift, in seconds.
    private static let lateLiftWindow: TimeInterval = 0.3

    /// The taps of which KeyboardKit has reported no press yet (`TouchPresenceRecognizer`).
    private var unheardTaps = UnheardTaps<KeyboardAction, ObjectIdentifier>()

    /// A gesture of Shift is being handled: a change of the keyboard case now is the person's doing
    /// (`KeyboardViewController.takeBackUnaskedCapitals`).
    private(set) var isHandlingShift = false

    /// When Shift was tapped, as long as no other key had a gesture since; nil after the second tap in a row.
    private var lastShiftTap: TimeInterval?

    /// Two taps of Shift within this time lock the capitals, in seconds: KeyboardKit's `doubleTapThreshold`.
    private static let capsLockWindow: TimeInterval = 0.5

    /// The clock key gestures are timed on; tests set their own.
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// English: the service that answers what Space writes in place of a typed word
    /// (`substituteEnglishWord(before:)`). Set while the English service is the active one.
    weak var englishService: EnglishAutocompleteService?
    /// The word the current event wrote unasked in place of a typed one, or nil. Event-scoped like the
    /// arm: only a Backspace that comes right after it, or a tap on the typed letters in the strip,
    /// brings them back.
    private(set) var englishSubstitution: EnglishWordEdit.Substitution?
    private var englishSubstitutionAtEventStart: EnglishWordEdit.Substitution?
    /// Words in lower case that the user wanted as typed: left alone until the keyboard goes away.
    private var keptEnglishWords: Set<String> = []

    /// English: what the current event did that the keyboard may learn from, or nil. Event-scoped like the
    /// arm: whether it counts is for the next event to say (`ActionHandler+EnglishLearning`).
    var learningMark: LearningMark?
    var learningMarkAtEventStart: LearningMark?
    /// Has the engine learn from a word; tests set their own.
    var learnEnglishWord: (RustEngineBridge.FinishedWord) -> Void = TouchReadingData.learn

    /// English: what the current event's Backspace did to the text before the caret, or nil.
    /// Cleared when an event begins, read once by `syncEnglishKeyboardCase`.
    private var englishBackspaceEdit: EnglishBackspaceEdit?

    /// The text before the caret around one English Backspace: as it stood, and as the
    /// Backspace left it.
    struct EnglishBackspaceEdit: Equatable {
        let before: String
        let after: String

        /// `count` characters deleted from the end of `text`, `inserted` written in their place.
        init(deleting count: Int, from text: String, inserting inserted: String = "") {
            before = text
            after = String(text.dropLast(max(count, 0))) + inserted
        }
    }

    /// Swipe typing: reads the swipes, the one under way for the candidate strip (`ActionHandler+SwipeTyping`).
    lazy var swipeReader = SwipeReader(
        questionAbout: { [unowned self] in swipeQuestion(about: $0) },
        shownText: { [unowned self] in shownSwipeWord($0, isFirst: $1) },
        uptime: { [unowned self] in uptime() },
    )

    /// Swipe typing in English: the words the last swipe could also have meant, which the
    /// autocomplete service offers in the candidate strip (`ActionHandler+SwipeTyping`).
    let swipeAlternatives = SwipeAlternativesStore()

    /// Swipe typing: what the swipe that just ended wrote, or nil. Event-scoped like the arm:
    /// only a Backspace that comes right after the swipe takes the whole word back
    /// (`takeBackSwipedText`); any other key, pick or swipe in between clears it, and Backspace
    /// deletes one character as always.
    private var swipeTakeBack: SwipeTakeBack?
    private var swipeTakeBackAtEventStart: SwipeTakeBack?

    private struct SwipeTakeBack {
        let text: SwipedText
        /// The word, as the engine read it.
        let word: String
        /// Whether the space the swipe was written after was the keyboard's own: taking the
        /// swipe back leaves that space before the caret, armed as it was.
        let wasArmedBefore: Bool
        /// The words taken back at this place before it was swiped.
        let takenBackBefore: [String]
    }

    /// Swipe typing: the swiped words Backspace has just taken back, one after the other at the
    /// same place. Who swipes there again means another word (`RustEngineBridge.readSwipe`).
    /// Event-scoped like the above.
    private(set) var takenBackSwipes: [String] = []

    /// The search for an emoji. While it is open the keys write into it (`ActionHandler+EmojiSearch`).
    var emojiSearch = EmojiSearch()
    /// Adds an emoji that was written, which is `found` or one of its skin tones, to the recent ones of the emoji keyboard.
    var noteRecentEmoji: ((_ emoji: String, _ found: FoundEmoji) -> Void)?

    /// Swipe typing: ends the swipe under way, writing its word or not; nil while there is none.
    private var endOpenSwipe: ((_ writes: Bool) -> Void)?

    /// Swipe typing: the touches that may write one word together, which `KeyTouchController` follows.
    var swipeTouches = SwipeTouches()
    /// Something was written for them in this turn of the main thread. A host may get a delete of the same turn ahead of
    /// it (`HostTextWriter`), so nothing of it is taken out before the next one.
    private(set) var hasWrittenInThisTurn = false

    /// Swipe typing: swallows a character release that no key claims (`HeldKeys`) while a touch is
    /// a swipe, which KeyboardKit still tracks as a press of its start key (`KeyTouchController`).
    private var swipeReleaseGate = SwipeTypingReleaseGate()

    /// Runs one user event — a key, a backspace repeat, a candidate tap, an
    /// emoji or symbol pick — as one host write.
    ///
    /// Consumes the auto-space arm first, so an action that does not re-arm
    /// disarms by doing nothing. The host writer holds a commit over the
    /// marked text until `body` returns and then writes it together with the
    /// literals that followed it (`HostTextWriter`, issue #352). A call
    /// nested in a running event joins it, so the arm is read once per event.
    ///
    /// While an emoji is searched for the keys write into the search, and no event takes place but the few that
    /// `isMeantInSearch`: whatever else may come here then must not touch the text.
    func performInputEvent(isMeantInSearch: Bool = false, _ body: () -> Void) {
        guard !hostText.isInEvent else {
            body()
            return
        }
        guard isMeantInSearch || !emojiSearch.isOpen else {
            logger.debug("[EMOJI] dropped an event while searching")
            return
        }
        wasEngineSpaceArmedAtEventStart = engineSpaceArmed
        engineSpaceArmed = false
        wasEnglishAutoSpaceArmedAtEventStart = englishAutoSpaceArmed
        englishAutoSpaceArmed = false
        didUpdateEngineAutoSpaceInEvent = false
        let wasComposingAtEventStart = composingManager.isComposing
        plainSpaceUptimeAtEventStart = plainSpaceUptime
        plainSpaceUptime = nil
        plainSpaceWasOwnNbspAtEventStart = plainSpaceWasOwnNbsp
        plainSpaceWasOwnNbsp = false
        englishSubstitutionAtEventStart = englishSubstitution
        englishSubstitution = nil
        learningMarkAtEventStart = learningMark.flatMap { isLeftAlone($0) ? $0 : nil }
        learningMark = nil
        englishBackspaceEdit = nil
        swipeTakeBackAtEventStart = swipeTakeBack
        swipeTakeBack = nil
        takenBackSwipes = []
        hostText.beginEvent()
        defer {
            if !composingManager.isComposing {
                compositionCaretMatchesArm = false
                if wasComposingAtEventStart, !didUpdateEngineAutoSpaceInEvent {
                    // Composition exited without an explicit commit verdict (e.g. Backspace-abort
                    // to Idle). Engine `abort_to_idle` clears RomanSpace/BracketSpace and preserves
                    // BareHanji; keep the mirror aligned without calling `disarmAutoSpace()`.
                    if !engineBareHanjiArmed {
                        hostText.clearArmedCaretAnchor()
                    }
                } else if wasEngineSpaceArmedAtEventStart || engineBareHanjiArmed,
                          !engineSpaceArmed,
                          !didUpdateEngineAutoSpaceInEvent
                {
                    composingManager.disarmAutoSpace()
                    engineBareHanjiArmed = false
                    hostText.clearArmedCaretAnchor()
                }
            } else if !wasComposingAtEventStart {
                compositionCaretMatchesArm =
                    wasEngineSpaceArmedAtEventStart && hostText.matchesArmedCaretAnchor()
            }
            // The held commit is the IME's own write: keep `textWillChange`
            // from reading it as a field switch, as the engine call did.
            composingManager.performAsSelfCommit { hostText.endEvent() }
        }
        body()
        learn(from: learningMarkAtEventStart)
    }

    /// Emoji and symbol-panel picks: commit any live preedit together with
    /// the picked text (`INVARIANT_composing_external_insert_commits_preedit_atomically`).
    ///
    /// A punctuation mark picked from the symbol panel right after an English
    /// pick's own space swaps with it as the same mark typed on a key does
    /// (`have ` + `？` → `have？`): the panel opens from the toolbar, which is no
    /// event, so the arm is still the one the pick set. So is a pick made while
    /// composing like a mark typed then: with Space Picks First Candidate on, the
    /// first candidate goes in front of it (`commitFirstCandidate(before:)`).
    func insertExternalText(_ text: String) {
        performInputEvent(isMeantInSearch: true) {
            if !composingManager.isComposing, insertPunctuationOverEnglishSpace(text) {
                return
            }
            if settings.inputMode == .english {
                substituteEnglishWord(before: text)
            }
            // A full stop from the panel ends the sentence for the next-word learning as one typed on a key does (§40).
            defer {
                if settings.inputMode != .english, NextWordController.isContextCharacterOutsideComposition(text) {
                    nextWordController.noteCharacterTypedOutsideComposition(text)
                }
            }
            if commitFirstCandidate(before: text) {
                nextWordController.clearDisplay()
                return
            }
            takeUpLeadingSpelling(before: text)
            let hostCursor = composingManager.isComposing
                ? hostText.cursorContext(caretMatchesArm: compositionCaretMatchesArm)
                : nil
            let outcome = composingManager.commitPreeditThenInsertExternal(text, hostCursor: hostCursor)
            requestSwallowPrecedingSpaceIfNeeded(for: outcome)
            if case let .finalized(_, _, _, _, nextArm) = outcome {
                applyEngineArm(nextArm, fromMarkedCommit: true)
            } else {
                applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: false)
            }
        }
    }

    /// Applies the engine's returned `AutoSpaceArmKind` and updates the host caret anchor.
    func applyEngineArm(
        _ nextArm: Taigi_Engine_AutoSpaceArmKind,
        fromMarkedCommit: Bool,
        preBefore: String? = nil,
        written: String = "",
        after: String? = nil,
    ) {
        didUpdateEngineAutoSpaceInEvent = true
        switch nextArm {
        case .autoSpaceArmRomanSpace:
            engineSpaceArmed = true
            engineBareHanjiArmed = false
            if fromMarkedCommit {
                hostText.armCaretAnchorOnEndEvent()
            } else {
                hostText.snapshotArmedCaretAnchor(
                    preWriteBefore: preBefore ?? "",
                    writtenText: written,
                    after: after,
                )
            }
        case .autoSpaceArmBracketSpace:
            engineSpaceArmed = true
            engineBareHanjiArmed = false
            if fromMarkedCommit {
                hostText.armCaretAnchorOnEndEvent()
            } else {
                hostText.snapshotArmedCaretAnchor(
                    preWriteBefore: preBefore ?? "",
                    writtenText: written,
                    after: after,
                )
            }
        case .autoSpaceArmBareHanji:
            engineSpaceArmed = false
            engineBareHanjiArmed = true
            if fromMarkedCommit {
                hostText.armCaretAnchorOnEndEvent()
            } else {
                hostText.snapshotArmedCaretAnchor(
                    preWriteBefore: preBefore ?? "",
                    writtenText: written,
                    after: after,
                )
            }
        case .autoSpaceArmNone, .UNRECOGNIZED:
            engineSpaceArmed = false
            engineBareHanjiArmed = false
            hostText.clearArmedCaretAnchor()
        }
    }

    /// Clears all host arms and disarms the engine's 2-slot provenance FSM.
    func disarmAutoSpace() {
        engineSpaceArmed = false
        engineBareHanjiArmed = false
        englishAutoSpaceArmed = false
        compositionCaretMatchesArm = false
        hostText.clearArmedCaretAnchor()
        composingManager.disarmAutoSpace()
    }

    /// Syncs the engine after committing a composition followed by a literal (e.g. GoodTaigi shortcut).
    func recordExternalCommitAfterComposition(_: String) {
        composingManager.disarmAutoSpace()
        didUpdateEngineAutoSpaceInEvent = true
        engineSpaceArmed = false
        engineBareHanjiArmed = false
        hostText.clearArmedCaretAnchor()
    }

    /// Hands the arm this event consumed on to the next, for a key that writes
    /// nothing (`keepsAutoSpaceArm`): `Tâi-gí ` + 123 + `…` → `Tâi-gí…`. The learning mark goes with it.
    /// CROSS-PLATFORM INVARIANT — mirrors Android `TaigiKeyboard.retainAutoSpaceArm`.
    func retainAutoSpaceArm() {
        engineSpaceArmed = wasEngineSpaceArmedAtEventStart
        englishAutoSpaceArmed = wasEnglishAutoSpaceArmedAtEventStart
        didUpdateEngineAutoSpaceInEvent = true
        learningMark = learningMarkAtEventStart
        learningMarkAtEventStart = nil
    }

    /// Requests a pre-commit space swallow on `hostText` when the engine verdict approved it.
    func requestSwallowPrecedingSpaceIfNeeded(for outcome: RustEngineBridge.ContinuousCommitOutcome) {
        if case let .finalized(_, swallowsPrecedingAutoSpace, _, _, _) = outcome,
           swallowsPrecedingAutoSpace
        {
            hostText.requestSwallowPrecedingSpace()
        }
    }

    /// Commits the composition via `composingManager` with the current host cursor context
    /// and requests a preceding auto-space swallow when the engine verdict approves it.
    @discardableResult
    func commitCompositionWithLeadingHyphenSwallow() -> RustEngineBridge.ContinuousCommitOutcome {
        let hostCursor = hostText.cursorContext(caretMatchesArm: compositionCaretMatchesArm)
        let outcome = composingManager.commitComposition(hostCursor: hostCursor)
        requestSwallowPrecedingSpaceIfNeeded(for: outcome)
        return outcome
    }

    /// Commits the composition for a caller that writes NO trailing auto-space (e.g. action Return,
    /// Space-flick mode switch, GoodTaigi "direct"), keeping the engine's `idle_arm` in sync.
    @discardableResult
    func commitCompositionWithoutTrailingSpace() -> RustEngineBridge.ContinuousCommitOutcome {
        let outcome = commitCompositionWithLeadingHyphenSwallow()
        if case let .finalized(_, _, _, appendsTrailingSpace, nextArm) = outcome {
            if appendsTrailingSpace {
                composingManager.disarmAutoSpace()
                applyEngineArm(.autoSpaceArmNone, fromMarkedCommit: true)
            } else {
                applyEngineArm(nextArm, fromMarkedCommit: true)
            }
        }
        return outcome
    }

    /// Forgets any armed space and plain-space mark — a new field's document is not ours to rewrite.
    // CROSS-PLATFORM INVARIANT — mirrors Android TaigiKeyboard.clearSpaceMarks.
    func clearSpaceMarks() {
        engineSpaceArmed = false
        engineBareHanjiArmed = false
        englishAutoSpaceArmed = false
        compositionCaretMatchesArm = false
        plainSpaceUptime = nil
        plainSpaceWasOwnNbsp = false
        englishSubstitution = nil
        learnFinishedEnglishWords()
        typedTouches.forgetText()
        swipeTakeBack = nil
        takenBackSwipes = []
        hostText.cancelDeferredWrite()
        composingManager.disarmAutoSpace()
    }

    /// Marks this event as a space press — one that wrote a space, or swallowed
    /// the first idle Space against an armed auto-space — the first half of a
    /// double space, so a rapid second Space stays eligible for
    /// double-space-to-period. `wasOwnNbsp`: the host holds the swallowed space as `\u{00A0}`.
    func notePlainSpace(wasOwnNbsp: Bool = false) {
        plainSpaceUptime = uptime()
        plainSpaceWasOwnNbsp = wasOwnNbsp
    }

    /// Milliseconds since the plain space press the event before this one wrote,
    /// or nil when that event wrote none. The engine owns the double-space window.
    // CROSS-PLATFORM INVARIANT — mirrors Android TaigiKeyboard.millisSincePlainSpace.
    var millisSincePlainSpace: Int64? {
        guard let uptime = plainSpaceUptimeAtEventStart else { return nil }
        return Int64((self.uptime() - uptime) * 1000)
    }

    // MARK: - Action Dispatch

    /// - Returns: true if handled (skip KeyboardKit default)
    private func handleTaigiSpecificAction(_ action: KeyboardAction) -> Bool {
        switch action {
        case .settings:
            openMainAppSettings()
            return false

        case let .character(char):
            return handleCharacterInput(char)

        case .space:
            return handleSpaceAction()

        case .primary(.return):
            return handleReturnAction()

        case .backspace:
            return handleBackspaceAction()

        case let .custom(name):
            handleCustomAction(name)
            return false

        default:
            return false
        }
    }

    // MARK: - KeyboardKit Override

    // KeyboardKit gesture entry. Every key is followed from touch-down to lift (`HeldKeys`), Backspace on its own.
    // A release types what went down; what the Taigi handler leaves falls through to super.
    override public func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        let action = gesture == .press ? action.pressedKey : keyOfFinger(on: action.pressedKey)
        noteShift(action)
        defer {
            isHandlingShift = false
            if gesture == .end {
                // A flick that is not over yet takes the space back (`endSpaceFlick`).
                if action == keyTypedOnPress, !spaceFlickGate.isArmed {
                    keyTypedOnPress = nil
                }
                unheardTaps.ended(action)
                pickedKey = nil
                endLiftedKeySlide()
            }
        }
        switch gesture {
        case .press:
            fingerWentDown()
            if swallowsLatePress(of: action) || swallowsPressWhileShaping(of: action) {
                return
            }
        case .longPress, .repeatPress:
            // KeyboardKit's timers run on for a finger that is gone.
            guard untouched == nil else { return }
        case .release:
            // A touch that the system cancelled does nothing, should KeyboardKit take it for a lift.
            if let untouched, untouched.isCancelled, !isLiftOverdue(since: untouched.since) {
                return
            }
            if !heldKeys.isTouched(action), unheardTaps.heardLift(of: action, at: uptime()) {
                return
            }
        default:
            break
        }
        if action == .backspace {
            handleBackspace(gesture)
            return
        }

        if action == .space, isSpacebarDragGestureEnding(gesture) {
            // A spacebar long-press moves the cursor instead of typing, so this gesture
            // must not emit a space — hand the teardown to KeyboardKit.
            // KeyboardKit 10.9 rebuilt `SpacebarDragGestureHandler` as closure-driven and
            // removed the public `currentDragTextPositionOffset` this branch once reset
            // (the issue-#545 workaround for a leaked drag offset that permanently killed
            // the spacebar). Whether KK still keeps equivalent private state is unknowable
            // (binary-only); drag-end behavior must be re-verified on device after any KK
            // upgrade.
            heldKeys.end(action)
            disarmAutoSpace()
            super.handle(gesture, on: action)
            return
        }

        switch gesture {
        case .press:
            handlePress(of: action)
        case .release:
            handleRelease(of: action)
        case .longPress:
            let hasCallout = opensCallout(action)
            // A key typed for another one has had its say: no callout, no cursor drag. So has the one that a
            // new page put under the finger, and an apostrophe typed on its press. The space bar still moves the
            // cursor when it has typed on its press.
            if action.isTextKey, !heldKeys.isWaiting(action), hasCallout || action != keyTypedOnPress {
                if hasCallout {
                    keyboardController?.state.calloutContext.resetSecondaryActions()
                }
                return
            }
            if hasCallout {
                beginCallout(of: action)
            }
            heldKeys.hear(action, at: uptime())
            // KeyboardKit would have the finger move the caret in the document, while the space belongs to the search.
            if action == .space, emojiSearch.isOpen {
                return
            }
            super.handle(gesture, on: action)
        case .end:
            // The pick from another key's callout took the place of this key's own release.
            if let pickedKey, pickedKey != action {
                handleRelease(of: action)
            }
            typePostponedKey()
            heldKeys.end(action)
            super.handle(gesture, on: action)
        default:
            super.handle(gesture, on: action)
        }
    }

    /// KeyboardKit has a finger for on the place where it came down. The one that brought the letters back is on a letter
    /// there now, and stays with its own key: the space bar goes on to move the cursor, and nothing more is typed.
    private func keyOfFinger(on action: KeyboardAction) -> KeyboardAction {
        guard let keyTypedOnPress, action != .backspace, !heldKeys.isTouched(action),
              calloutKey(offering: action) == nil,
              // The first lift is that of the finger with the mark, unless the cursor moves: any lift ends that.
              keyboardContext.isSpacebarDragGestureActive || !heldKeys.isTurnedUnderAnother(than: keyTypedOnPress)
        else { return action }
        return keyTypedOnPress
    }

    /// A finger went down on a key other than Backspace. The letter or space another finger still holds is
    /// typed now: behind the click of a key that types on its release, ahead of anything a key does on press.
    private func handlePress(of action: KeyboardAction) {
        // The space bar goes on moving the cursor, and its lift is still to end that.
        if !keyboardContext.isSpacebarDragGestureActive {
            keyTypedOnPress = nil
        }
        backspaceHold.interrupt()
        // With two halves the other thumb goes on typing while the key of the swipe is not known.
        if swipeTouches.halves != nil, !mayBeginOpenSwipe(action) {
            heldKeys.endSwipe()
        }
        if !heldKeys.isSwipeKeyMissing, !isPressedForTheWord(action) {
            endOpenSwipe?(true)
        }
        let isSlideOver = keySlide?.press(action) == true
        let isText = action.isTextKey
        let overtakenKeys = pressKey(action, isText: isText)
        if isText {
            super.handle(.press, on: action)
        }
        typePostponedKey()
        if !shapingPair.postpones(overtakenKeys, for: action) {
            overtakenKeys.forEach { typeKey($0) }
        }
        if isSlideOver {
            endKeySlide()
        }
        // Typed on press, as a page key acts: the next finger may be down before this one lifts, and is to find the
        // letters. Whatever key comes under this one then, its lift types nothing more.
        let page = keyboardContext.keyboardType
        if keySlide == nil, pageReturn.isOver(with: action, on: page, isInsideAWord: isApostropheInsideAWord(action)) {
            heldKeys.settle(action)
            performRelease(of: action)
            turnPage()
            keyTypedOnPress = action
        }
        guard !isText else { return }
        beginKeySlide(on: action)
        if case let .keyboardType(page) = action {
            pageReturn.turn(from: keyboardContext.keyboardType, to: page)
            if page == .emojis {
                closeEmojiSearch()
            }
        }
        super.handle(.press, on: action)
        // On press, as KeyboardKit's own page keys: `123` turns the page on press and leaves `ABC` under the
        // finger, so a release on `ABC` may belong to `123`.
        if action == .goodTaigiEnglish {
            performInputEvent(isMeantInSearch: true) {
                showLetters(of: .english)
                retainAutoSpaceArm()
            }
        }
    }

    /// The finger on a key other than Backspace lifted.
    private func handleRelease(of action: KeyboardAction) {
        typePostponedKey()
        pickedKey = calloutKey(offering: action)
        if let pickedKey {
            // KeyboardKit (9.9) has the lift of any finger pick from the open callout and closes it. The key the
            // callout is of has typed with that, and its own finger may still be down.
            heldKeys.settle(pickedKey)
            performUnclaimedRelease(of: action)
            return
        }
        switch heldKeys.release(action, isText: action.isTextKey, on: keyPage, at: uptime()) {
        case let .types(key):
            if holdsReleaseForSpaceFlick(of: key) {
                return
            }
            if case .shift = key {
                // On which key a finger lifts that has slid to one, only its touch says (`TouchPresenceRecognizer`).
                if keySlide?.key == key, keySlide?.isFollowed == false {
                    liftKeySlide()
                }
                return
            }
            typeKey(key)
        case .nothing:
            logger.debug("[INPUT] release of a key typed or swiped already action=\(String(describing: action))")
        case .unclaimed:
            performUnclaimedRelease(of: action)
        }
    }

    /// A release behind which no key is known to have gone down: a callout pick, or an action run by code.
    private func performUnclaimedRelease(of action: KeyboardAction) {
        if holdsReleaseForSpaceFlick(of: action) {
            return
        }
        if swallowsReleaseForSwipeTyping(of: action) {
            logger.debug("[SWIPE] swallowed release action=\(String(describing: action))")
            return
        }
        performRelease(of: action)
    }

    // MARK: - Held Keys

    /// A finger went down on the keyboard. If it is the only one, those before it are gone: a Backspace they held
    /// deletes nothing more, and a lift of theirs that KeyboardKit has not reported by now is lost.
    func fingerWentDown() {
        guard let untouched else { return }
        backspaceHold.interrupt()
        if isLiftOverdue(since: untouched.since) {
            // The keyboard has hung: no timer has come yet.
            typeMissedTaps()
            forgetHeldKeys()
        }
        self.untouched = nil
    }

    /// No finger is on the keyboard any more. KeyboardKit reports no lift for the touches that the system cancelled.
    func lastFingerLeft(isCancelled: Bool) {
        untouched = (uptime(), isCancelled)
        if isCancelled {
            forgetHeldKeys()
        } else {
            liftKeySlide()
        }
        if keyTypedOnPress != nil {
            // KeyboardKit may not have seen the lift: the key is gone.
            closeCallouts()
        }
        if isCancelled {
            keyTypedOnPress = nil
        }
        turnPageBack()
    }

    // MARK: - Taps Without a Press

    /// `finger` came down on `key`, as the keys are drawn now.
    func finger(_ finger: ObjectIdentifier, cameDownOn key: KeyboardAction) {
        // The keys are drawn under the emoji keyboard as well.
        guard keyboardContext.keyboardType != .emojis else { return }
        unheardTaps.cameDown(finger, on: key.pressedKey, isText: key.isTextKey, at: uptime())
    }

    /// `finger` left the keyboard. Should KeyboardKit go on saying nothing of one that lifted, it has tapped its key all
    /// the same.
    func fingerLeft(_ finger: ObjectIdentifier, isCancelled: Bool) {
        guard !isCancelled else {
            unheardTaps.forget(finger)
            return
        }
        guard unheardTaps.lifted(finger, at: uptime()) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.unheardTapCheck) { [weak self] in
            self?.typeMissedTaps()
        }
    }

    /// A little behind `UnheardTaps.patience`, in seconds.
    private static let unheardTapCheck: TimeInterval = 0.06

    /// The keyboard goes: no finger on it has tapped.
    func forgetUnheardTaps() {
        unheardTaps = UnheardTaps()
    }

    func typeMissedTaps() {
        unheardTaps.missed(at: uptime()).forEach(typeMissedTap(of:))
    }

    /// Types the taps before this press that KeyboardKit said nothing of. True for a press that is late itself: its key
    /// is typed already, and types nothing more until it lifts.
    private func swallowsLatePress(of key: KeyboardAction) -> Bool {
        let press = unheardTaps.heard(key, at: uptime())
        press.missed.forEach(typeMissedTap(of:))
        guard press.isTyped else { return false }
        pressKey(key, isText: true).forEach { typeKey($0) }
        heldKeys.settle(key)
        return true
    }

    private func typeMissedTap(of key: KeyboardAction) {
        logger.debug("[INPUT] a tap without a press")
        if !swallowsPressWhileShaping(of: key) {
            handlePress(of: key)
            handleRelease(of: key)
        }
        heldKeys.end(key)
    }

    /// Not while a finger is on the keyboard: its key would go from under it, and KeyboardKit might report no lift.
    private func turnPageBack() {
        guard untouched != nil else { return }
        turnPage()
    }

    private func turnPage() {
        guard let page = pageReturn.take() else { return }
        heldKeys.pageTurned()
        keyboardContext.keyboardType = page
    }

    private func isLiftOverdue(since time: TimeInterval) -> Bool {
        uptime() - time > Self.lateLiftWindow
    }

    /// The touches are gone without their lifts: what they held types nothing, and no callout stays behind.
    private func forgetHeldKeys() {
        if backspaceHold.isTouched {
            isBackspaceTouchDownMissing = true
            handleBackspace(.end)
        }
        // Typed when the key after it went down, so no longer held.
        typePostponedKey()
        cancelKeySlide()
        unheardTaps.forgetFingers()
        guard heldKeys != HeldKeys() else { return }
        heldKeys = HeldKeys()
        closeCallouts()
    }

    /// What the fingers on the keys have still to write is not written, though they lift or swipe later.
    func settleHeldKeys() {
        backspaceHold.interrupt()
        spaceFlickGate.cancel()
        endOpenSwipe?(false)
        typePostponedKey()
        cancelKeySlide()
        unheardTaps.settle(at: uptime())
        heldKeys.waitingKeys.forEach { heldKeys.settle($0) }
        swipeTouches.forget()
        closeCallouts()
    }

    /// Closes the preview of the key under a finger and its long-press callout.
    func closeCallouts() {
        guard let callouts = keyboardController?.state.calloutContext else { return }
        callouts.resetInputAction()
        callouts.resetSecondaryActions()
    }

    /// Notes that `action` went down. Returns the keys other fingers still hold whose text goes in first.
    private func pressKey(_ action: KeyboardAction, isText: Bool) -> [KeyboardAction] {
        var unsettledKeys: [KeyboardAction] = []
        if keyboardContext.isSpacebarDragGestureActive || spaceFlickGate.isArmed {
            unsettledKeys.append(.space)
        }
        if let openCalloutKey {
            unsettledKeys.append(openCalloutKey)
        }
        return heldKeys.press(
            action,
            isText: isText,
            hasTwin: isInHalves,
            on: keyPage,
            at: uptime(),
            leaving: unsettledKeys,
        )
    }

    /// A letter or a space is still under a finger, or a swipe.
    var isTextPending: Bool {
        heldKeys.isAnyWaiting || endOpenSwipe != nil
    }

    var keyPage: KeyPage {
        KeyPage(
            type: keyboardContext.keyboardType,
            inputMode: settings.inputMode,
            isFullWidth: settings.isFullWidthPunctuation,
        )
    }

    /// Whether a long-press callout is open.
    var isCalloutOpen: Bool {
        keyboardController?.state.calloutContext.secondaryActions.isEmpty == false
    }

    /// The key whose long-press callout is open, or nil.
    private var openCalloutKey: KeyboardAction? {
        isCalloutOpen ? lastCalloutKey : nil
    }

    /// The key from whose open callout `action` is picked, or nil for a key's own release.
    private func calloutKey(offering action: KeyboardAction) -> KeyboardAction? {
        guard keyboardController?.state.calloutContext.secondaryActions.contains(action) == true else { return nil }
        return lastCalloutKey
    }

    /// The callout of `key` has opened, with its first cell picked.
    private func beginCallout(of key: KeyboardAction) {
        lastCalloutKey = key
        calloutCell = 0
        tickForSelection()
    }

    /// The finger on `key` moved. KeyboardKit has picked a cell of the open callout for that by now, whosever key it is,
    /// and often not the one above the finger (`CalloutCells`): picks that one. Of a turned key KeyboardKit knows no
    /// callout (`TurnedKeyActionHandler`).
    private func pickCalloutCell(after key: KeyboardAction, from start: CGPoint, to point: CGPoint) {
        guard let openCalloutKey, let callout = keyboardController?.state.calloutContext else { return }
        if key == openCalloutKey, point.y - start.y > callout.buttonFrame.height {
            // Away from the cells, where KeyboardKit closes them too.
            callout.resetSecondaryActions()
            return
        }
        let cells = CalloutCells(
            keyWidth: callout.buttonFrame.width,
            inset: KeyboardLayoutConfiguration.standard(for: keyboardContext).buttonInsets.leading,
            count: callout.secondaryActions.count,
            isLeading: callout.secondaryActionsAlignment == .leading,
        )
        if key == openCalloutKey {
            let cell = cells.index(at: point.x, from: start.x)
            if cell != calloutCell {
                calloutCell = cell
                tickForSelection()
            }
        }
        let place = CGPoint(x: cells.place(picking: calloutCell, scale: callout.dragIndexScaleFactor), y: point.y)
        callout.updateSecondaryActionsSelection(with: GestureButtonDragValue(startLocation: place, location: place))
    }

    /// The tick of a selection that changes under the finger.
    func tickForSelection() {
        if feedbackContext.settings.isHapticFeedbackEnabled {
            triggerHapticFeedback(.selectionChanged)
        }
    }

    /// Whether a long press of `action` opens a callout. One that opens none leaves another key's open.
    private func opensCallout(_ action: KeyboardAction) -> Bool {
        let params = KeyboardCalloutActions.BuilderParams(action: action, context: keyboardContext)
        return TaigiCallouts.taigiCalloutActions(params)?.isEmpty == false
    }

    /// Backspace went down while another finger still holds a letter or a space, is swiping, or has slid to a key.
    /// Returns whether it takes that one back, which is not in the text yet: it is left out. To write and delete it
    /// in one event is no option: a host may get the writes of one main-thread turn merged, text first
    /// (`HostTextWriter`).
    func takeBackHeldKey() -> Bool {
        var overtakenKeys = pressKey(.backspace, isText: false)
        let takesBack: Bool
        if let endOpenSwipe {
            overtakenKeys.removeAll(where: isReadWithSwipe)
            endOpenSwipe(false)
            takesBack = true
        } else {
            takesBack = takeBackKeySlide() || overtakenKeys.popLast() != nil
        }
        typePostponedKey()
        for key in overtakenKeys {
            typeKey(key)
        }
        return takesBack
    }

    /// The finger that went down on `action`'s key at `startLocation` is at `currentLocation`, both from the key's upper
    /// left corner. KeyboardKit reports it on every move, for every key (its last open-source version, 9.9; that 11.3.2,
    /// a binary, does is held by `KeyboardRealTouchTests`). Without it Backspace has no slide, a callout no pick, and a
    /// letter held for long types on its lift.
    override public func handleDrag(
        on action: KeyboardAction,
        from startLocation: CGPoint,
        to currentLocation: CGPoint,
    ) {
        let action = keyOfFinger(on: action.pressedKey)
        pickCalloutCell(after: action, from: startLocation, to: currentLocation)
        guard action == .backspace else {
            heldKeys.hear(action, at: uptime())
            super.handleDrag(on: action, from: startLocation, to: currentLocation)
            return
        }
        slideBackspace(from: startLocation, to: currentLocation)
    }

    /// KeyboardKit gives a custom action no click and no haptic; `台` and `ABC` of the GoodTaigi grid have those of
    /// the other page keys.
    override public func tryTriggerFeedback(for gesture: Keyboard.Gesture, on action: KeyboardAction) {
        super.tryTriggerFeedback(for: gesture, on: action.isGoodTaigiSwitch ? .keyboardType(.alphabetic) : action)
    }

    /// What a key does on its release (Backspace: on touch-down): the Taigi handler first,
    /// KeyboardKit for anything it leaves.
    func performRelease(of action: KeyboardAction) {
        if action.isTextKey {
            // A letter that Shift slid to had no gesture of its own.
            lastShiftTap = nil
            keySlide?.noteText()
            let isInsideAWord = isApostropheInsideAWord(action)
            pageReturn.type(action, on: keyboardContext.keyboardType, isInsideAWord: isInsideAWord)
        }
        if emojiSearch.isOpen {
            let isDone = searchEmoji(with: action)
            turnPageBack()
            if !isDone {
                super.handle(.release, on: action)
            }
            return
        }
        var handled = false
        // A key that writes moves the text on from the last swipe; an English swipe sets its
        // alternatives after its own release.
        if !Self.keepsAutoSpaceArm(action) {
            swipeAlternatives.current = nil
        }
        TraceContext.with(TraceId.next()) {
            logger.debug("[INPUT] fn=handle gesture=release action=\(String(describing: action))")
            // Every release gets exactly one chance at the swap: the arm is
            // consumed here, before any dispatch — including the ones that
            // fall through to KeyboardKit below, which write to the document
            // without telling us. Only the auto-space paths put it back. The
            // event closes before autocomplete and before KeyboardKit's
            // fall-through, so both start with the host text written.
            performInputEvent {
                handled = handleTaigiSpecificAction(action)
                if Self.keepsAutoSpaceArm(action) {
                    retainAutoSpaceArm()
                }
            }
            turnPageBack()
            if handled {
                syncEnglishKeyboardCase()
            }
            if handled, !shouldSkipAutocomplete(for: action) {
                keyboardController?.performAutocomplete()
            }
        }
        if handled {
            return
        }
        super.handle(.release, on: action)
    }

    // MARK: - Space-bar Flick

    /// A touch on the space bar has moved like a flick: until `endSpaceFlick(isFlick:)` its space
    /// release is held back. A long press that begins meanwhile is untouched — the cursor drag's
    /// end never comes this way (`isSpacebarDragGestureEnding`).
    func beginSpaceFlick() {
        spaceFlickGate.begin()
    }

    /// The armed touch ended. A flick types no space: the release is dropped, also when it is
    /// still on its way. Anything else (lifted too late, came back, a second finger) is the space
    /// bar's as always: a release already held back is typed now, a later one passes.
    func endSpaceFlick(isFlick: Bool) {
        if spaceFlickGate.end(isFlick: isFlick) {
            performRelease(of: .space)
        } else if isFlick, keyTypedOnPress == .space {
            // Typed as it went down, before it was a flick.
            performInputEvent {
                guard controllerContext.textDocumentProxy.documentContextBeforeInput?.last == " " else { return }
                hostText.deleteBackward()
            }
        }
        if !heldKeys.isTouched(.space) {
            keyTypedOnPress = nil
        }
    }

    /// The watcher is going away mid-touch, or missed its end: nothing is held back or typed any more.
    func cancelSpaceFlick() {
        spaceFlickGate.cancel()
    }

    /// A new touch went down: a release that arrives from here on is its own.
    func clearPendingSpaceFlickRelease() {
        spaceFlickGate.clearLateRelease()
    }

    /// A flick made while composing: the composition is committed as it stands — no space, no
    /// TPS syllable boundary — before the mode switch, which would drop it (`syncSettings()`).
    func commitCompositionForSpaceFlick() {
        guard composingManager.isComposing else { return }
        performInputEvent(isMeantInSearch: true) {
            commitCompositionWithoutTrailingSpace()
            // As after a Space commit: the switch leaves Taigi, so no next-word row follows.
            nextWordController.clearDisplay()
        }
    }

    /// Whether this release is the one KeyboardKit sends for the space-bar touch that is, or has
    /// just been, a flick.
    private func holdsReleaseForSpaceFlick(of action: KeyboardAction) -> Bool {
        guard action == .space else { return false }
        return spaceFlickGate.holdsRelease()
    }

    // MARK: - Swipe Typing

    /// The newest touch became a swipe across the letter keys: its start key types nothing
    /// (`HeldKeys`), and until `endSwipeTyping(_:)` no long-press callout opens
    /// (`TaigiCallouts.isSwipeTypingActive`). A key another finger presses meanwhile ends the swipe
    /// through `end`, which is told whether to have the word written, and then types as always.
    ///
    /// The start key's preview goes: it says what the key would type, and it lies over the keys the
    /// finger is on its way to. KeyboardKit shows a preview on touch-down only, so none comes back.
    ///
    /// `finger` is the one that swipes. `isNewest` is false for one that was down before the other thumb came
    /// (`SwipeTouches`): its key has had its say by then.
    func beginSwipeTyping(
        with finger: ObjectIdentifier? = nil,
        isNewest: Bool = true,
        end: @escaping (_ writes: Bool) -> Void,
    ) {
        typePostponedKey()
        unheardTaps.allMissed(at: uptime()).forEach(typeMissedTap(of:))
        endOpenSwipe = end
        swipeReleaseGate.begin()
        swipeTouches.forgetUntypedTaps(but: heldKeys.waitingKeys.compactMap(\.swipeLetter))
        if let finger {
            unheardTaps.forget(finger)
        }
        // In two halves their letters say whose the keys are that are still held: the newest press may not be reported.
        let keys = heldKeys.waitingKeys.filter(isReadWithSwipe)
        if isNewest {
            heldKeys.beginSwipe(leaving: keys.filter { !mayBeginOpenSwipe($0) })
        } else {
            keys.filter(mayBeginOpenSwipe).forEach { heldKeys.settle($0) }
        }
        TaigiCallouts.isSwipeTypingActive = true
        closeCallouts()
    }

    /// The swipe is over (`KeyTouchController`): its word is written, or what the end says.
    func endSwipeTyping(_ end: SwipeTypingEnd) {
        endOpenSwipe = nil
        swipeReleaseGate.end(at: uptime())
        heldKeys.endSwipe()
        TaigiCallouts.isSwipeTypingActive = false
        switch end {
        case .abandoned:
            swipeReader.drop()
            swipeTouches.forget()
        case let .tap(character):
            swipeReader.drop()
            performRelease(of: .character(character))
        case let .path(path):
            writeSwipe(path)
            keySlide?.noteText()
        case .touches:
            writeTouches()
            keySlide?.noteText()
        }
        endLiftedKeySlide()
    }

    /// The finger that came down last has its say now: the swipe that it put an end to goes in first.
    func endOvertakenSwipe() {
        guard swipeTouches.isOvertaken else { return }
        endOpenSwipe?(true)
        swipeTouches.settle()
    }

    func noteWrittenInThisTurn() {
        guard !hasWrittenInThisTurn else { return }
        hasWrittenInThisTurn = true
        DispatchQueue.main.async { [weak self] in
            self?.hasWrittenInThisTurn = false
        }
    }

    /// A new touch went down: a release that arrives from here on is its own.
    func clearPendingSwipeTypingRelease() {
        swipeReleaseGate.clearLateRelease()
    }

    /// Remembers what the swipe that is ending wrote for `word`, for the Backspace that may come
    /// next. Called inside the swipe's own event.
    /// `takenBackBefore`: the words taken back at this place before it was swiped.
    /// `keepsArmBefore`: the swipe wrote straight after the text that was there, so taking it
    /// back leaves that text's own space, if it had one, armed as it was.
    /// `replacesSwipe`: the word took the place of another one of the same touches, if the last event wrote one.
    func noteSwipedText(
        _ text: SwipedText?,
        of word: String,
        takenBackBefore: [String],
        keepsArmBefore: Bool,
        replacesSwipe: Bool,
    ) {
        let replaced = replacesSwipe ? swipeTakeBackAtEventStart : nil
        swipeTakeBack = text.map { text in
            SwipeTakeBack(
                text: replaced.map { text.replacing($0.text) } ?? text,
                word: word,
                wasArmedBefore: replaced?.wasArmedBefore ?? (keepsArmBefore && wasEnglishAutoSpaceArmedAtEventStart),
                takenBackBefore: takenBackBefore,
            )
        }
    }

    /// Backspace right after a swipe: the whole swipe goes, as on the system keyboard. English:
    /// the word with the spaces the swipe wrote around it, back to the text as it stood. Taigi:
    /// the swiped letters leave the pre-edit; letters typed before them stay. False when the
    /// previous event was no swipe, text is selected, or the text is no longer what the swipe
    /// left (the caret moved); Backspace then deletes as always.
    func takeBackSwipedText() -> Bool {
        guard let swiped = swipeTakeBackAtEventStart else { return false }
        // Once per event: a second delete of the same event is a plain one.
        swipeTakeBackAtEventStart = nil
        switch swiped.text {
        case .document:
            let proxy = controllerContext.textDocumentProxy
            guard !composingManager.isComposing, (proxy.selectedText ?? "").isEmpty,
                  let textBefore = proxy.documentContextBeforeInput,
                  let count = swiped.text.documentDeleteCount(textBeforeCaret: textBefore)
            else { return false }
            let textAfter = proxy.documentContextAfterInput
            for _ in 0 ..< count {
                hostText.deleteBackward()
            }
            noteBackspaceEdit(EnglishBackspaceEdit(deleting: count, from: textBefore))
            let remaining = textBefore.dropLast(count)
            if swiped.wasArmedBefore, remaining.last == " " {
                armEnglishAutoSpace(textBefore: String(remaining.dropLast()), written: " ", textAfter: textAfter)
            }
        case .preedit:
            guard composingManager.isComposing,
                  let count = swiped.text.preeditDeleteCount(rawInput: composingManager.rawInput)
            else { return false }
            let remainingCount = composingManager.rawInput.count - count
            // The word's first letter takes the space in front of it along.
            for _ in 0 ..< count where composingManager.rawInput.count > remainingCount {
                composingManager.deleteBackward()
            }
        }
        takenBackSwipes = swiped.takenBackBefore + [swiped.word]
        logger.debug("[SWIPE] backspace took the swiped text back")
        return true
    }

    /// Whether this release, which no key claims, is part of the swipe: a callout character, should a
    /// callout have opened after all, or the start key, should its press have gone unreported.
    private func swallowsReleaseForSwipeTyping(of action: KeyboardAction) -> Bool {
        guard case .character = action else { return false }
        return swipeReleaseGate.swallowsRelease(at: uptime())
    }

    /// Whether `action` writes nothing and moves no caret — shift, the layout-page keys (emoji page
    /// included), the `文/A` script-swap key and the TPS ↻ key (it edits only the composition) — so
    /// the auto-space arm outlives it.
    /// CROSS-PLATFORM INVARIANT — mirrors Android `keepsAutoSpaceArm`.
    static func keepsAutoSpaceArm(_ action: KeyboardAction) -> Bool {
        switch action {
        case .shift, .keyboardType, .custom("translate"), .goodTaigi, .goodTaigiEnglish: true
        case let .character(char): char == CustomLayout.cycleKey
        default: false
        }
    }

    /// Whether `gesture` ends an active spacebar drag gesture — the long-press sequence
    /// that moves the input cursor, whether or not the finger actually moved.
    ///
    /// `keyboardContext.isSpacebarDragGestureActive` is KeyboardKit's own drag state.
    /// Observed on KK ≤ 10.4: `.longPress` sets it, and `.release` / `.end` clear it
    /// *inside* `super.handle`, so it must be read before dispatching to `super`. KK is
    /// binary-only since 10.9 — the timing is an observation to re-verify on device, not
    /// a documented contract. `.end` is checked as well because a cancelled gesture
    /// delivers `.end` without a preceding `.release`.
    private func isSpacebarDragGestureEnding(_ gesture: Keyboard.Gesture) -> Bool {
        switch gesture {
        case .release, .end:
            keyboardContext.isSpacebarDragGestureActive
        default:
            false
        }
    }

    /// While composing, the engine asks for the candidates itself with every step that changes what
    /// there is to list (`KeyboardViewController.execute(_:)`, `refreshCandidates`). Another request
    /// would only cancel that one and fetch the same list, on the main thread.
    ///
    /// Align with Android: skip autocomplete to preserve NextWord suggestions
    /// when not composing and pressing space (or the TPS ↻ key, which then does nothing) during NextWord.
    /// English has no engine NextWord: its strip is refreshed after a space, so that it holds the
    /// corrections of the word just finished and no longer its completions, or else the words
    /// likely to follow it (`EnglishNextWords`).
    private func shouldSkipAutocomplete(for action: KeyboardAction) -> Bool {
        guard !composingManager.isComposing else { return true }
        if action == .space {
            return settings.inputMode != .english
        }
        return action == .character(CustomLayout.cycleKey)
    }

    // KeyboardKit entry for a candidate tap: English mode replaces the word before the caret, Taigi mode takes our path.
    override public func handle(_ suggestion: AutocompleteSuggestion) {
        // A tap is an event like any key: consume the arm first, so a commit
        // that writes no auto space leaves none for the next punctuation key.
        // English mode: `insertEnglishPick`. KK's own auto-learn has nothing to
        // do here (`EnglishAutocompleteService` exposes an empty engine
        // collection); the strip refreshes as after a key release.
        if settings.inputMode == .english {
            // A swipe alternative replaces the swiped word, also once a space follows it.
            if let pick = suggestion.additionalInfo[SwipeAlternatives.infoKey] {
                pickEnglishSwipeAlternative(pick)
                return
            }
            swipeAlternatives.current = nil
            performInputEvent {
                switch EnglishStrip.role(of: suggestion) {
                case .replaced:
                    _ = takeBackEnglishSubstitution(keepsEnding: true, as: .chosen)
                    learnFinishedEnglishWords()
                case .typed:
                    keptEnglishWords.insert(suggestion.text.lowercased())
                    insertEnglishPick(suggestion, as: .chosen)
                    learnFinishedEnglishWords()
                case .chosen, nil:
                    insertEnglishPick(suggestion, as: .written)
                }
            }
            syncEnglishKeyboardCase()
            keyboardController?.performAutocomplete()
            return
        }
        // Taigi mode: custom handling
        TraceContext.with(TraceId.next()) {
            performInputEvent { handleSuggestionSelection(suggestion) }
        }
    }

    /// One English pick: the word the strip was built for gives way to it, read at tap time
    /// (`englishPickEdit`; issue #826). Where the text or the line ends there, the pick takes the
    /// keyboard's own space (`writeEnglishWord`), written whatever Auto-Space says, as the system
    /// keyboard does after a pick. Nothing is written for a stale strip: the caller refreshes it.
    /// `finish`: the user chose the letters they had typed, or a word of the keyboard.
    // Android (`CandidateClickHandler.handleEnglishCandidateClick`) still replaces only up to the
    // caret and spaces under Auto-Space alone.
    private func insertEnglishPick(_ suggestion: AutocompleteSuggestion, as finish: Taigi_Engine_WordFinish) {
        let proxy = controllerContext.textDocumentProxy
        let textBeforeCaret = proxy.documentContextBeforeInput
        guard let edit = Self.englishPickEdit(
            suggestion.text,
            madeFor: suggestion.additionalInfo[EnglishWordEdit.wordInfoKey],
            after: suggestion.additionalInfo[EnglishWordEdit.previousWordInfoKey],
            textBeforeCaret: textBeforeCaret,
            textAfterCaret: proxy.documentContextAfterInput,
            hasSelection: !(proxy.selectedText ?? "").isEmpty,
        ) else { return }
        writeEnglishWord(edit.insertText, over: edit.deleteCount, appendsSpace: edit.appendsSpace)
        let textBefore = String((textBeforeCaret ?? "").dropLast(edit.deleteCount))
        noteFinishedEnglishWords([
            finish == .chosen
                ? ownEnglishWord(suggestion.text, .chosen, behind: textBefore)
                : .written(suggestion.text),
        ])
    }

    /// Writes an English word (a pick, a swipe) in place of the last `deleteCount` characters
    /// before the caret, behind a space where Han-Lo spacing asks for one (`spacedBehindHanji`).
    /// With `appendsSpace` the keyboard's own space follows it. That space is armed: an attaching
    /// mark takes its place (`insertPunctuationOverEnglishSpace`) and a Space press takes it up.
    /// Returns what went into the document.
    @discardableResult
    func writeEnglishWord(_ word: String, over deleteCount: Int, appendsSpace: Bool) -> String {
        let proxy = controllerContext.textDocumentProxy
        let textBefore = String((proxy.documentContextBeforeInput ?? "").dropLast(deleteCount))
        let textAfter = proxy.documentContextAfterInput
        let text = spacedBehindHanji(
            word,
            textBefore: textBefore,
            textAfter: textAfter,
            hasSelection: !(proxy.selectedText ?? "").isEmpty,
        )
        let written = appendsSpace ? text + " " : text
        if deleteCount > 0 {
            // The word goes that the last event finished.
            learningMarkAtEventStart = nil
        }
        for _ in 0 ..< deleteCount {
            hostText.deleteBackward()
        }
        hostText.insert(written)
        if appendsSpace {
            armEnglishAutoSpace(textBefore: textBefore, written: written, textAfter: textAfter)
        } else {
            hostText.clearArmedCaretAnchor()
        }
        return written
    }

    /// Arms the keyboard's own space at the end of `written`, which now stands between
    /// `textBefore` and `textAfter`.
    func armEnglishAutoSpace(textBefore: String, written: String, textAfter: String?) {
        englishAutoSpaceArmed = true
        hostText.snapshotArmedCaretAnchor(preWriteBefore: textBefore, writtenText: written, after: textAfter)
    }

    /// The edit an English pick makes at the caret (`EnglishWordEdit`), or nil when the strip is
    /// stale. The word is the one the strip was built for: after Space that is the word before the
    /// space, so the pick replaces it and keeps the space, where it used to be inserted as a second
    /// word (`teh ` + `the` → `teh the`). A pick whose word (`word`, carried by the suggestion) is
    /// no longer the one at the caret writes nothing. Not `insertAutocompleteSuggestion`: since
    /// KeyboardKit 11 it deletes only the suggestion's `deleteBackwardsCount`, fixed when the strip
    /// was built. A next word (`previousWord`, the word it was offered after; `EnglishNextWords`)
    /// replaces nothing: it is written after that word and its space. With text selected the pick
    /// replaces the selection, and the word before it stays.
    static func englishPickEdit(
        _ text: String,
        madeFor word: String?,
        after previousWord: String? = nil,
        textBeforeCaret: String?,
        textAfterCaret: String?,
        hasSelection: Bool = false,
    ) -> EnglishWordEdit.Replacement? {
        if hasSelection {
            return EnglishWordEdit.Replacement(deleteCount: 0, insertText: text, appendsSpace: false)
        }
        if let previousWord {
            return EnglishWordEdit.nextWordInsertion(
                pick: text,
                previousWord: previousWord,
                textBeforeCaret: textBeforeCaret,
                textAfterCaret: textAfterCaret,
            )
        }
        return EnglishWordEdit.replacement(
            pick: text,
            expectedWord: word,
            textBeforeCaret: textBeforeCaret,
            textAfterCaret: textAfterCaret,
        )
    }

    /// An English word going in between `textBefore` and `textAfter`: behind a space when Hanji
    /// stands right before it and Han-Lo spacing is on (`我` + `hello` → `我 hello`, D13) — the
    /// engine's rule, which also moves its bare-Hanji arm; with the setting off that arm is dropped.
    func spacedBehindHanji(
        _ word: String,
        textBefore: String,
        textAfter: String?,
        hasSelection: Bool,
    ) -> String {
        guard settings.isAutoSpaceEnabled, settings.isHanLoAutoSpaceEnabled else {
            if wasEngineSpaceArmedAtEventStart || engineBareHanjiArmed {
                composingManager.disarmAutoSpace()
                engineBareHanjiArmed = false
                didUpdateEngineAutoSpaceInEvent = true
            }
            return word
        }
        let resolution = composingManager.resolveIdleKey(
            text: word,
            isBareSpace: false,
            isExternalText: true,
            hostCursor: HostTextWriter.makeCursorContext(
                hasSelection: hasSelection,
                before: textBefore,
                after: textAfter,
                caretMatchesArm: false,
            ),
        )
        didUpdateEngineAutoSpaceInEvent = true
        engineBareHanjiArmed = resolution.nextArm == .autoSpaceArmBareHanji
        return resolution.action == .idleAutoSpacePrependLeadingSpaceToText ? resolution.replacementText : word
    }

    // MARK: - English: what Space writes

    /// What Space may do to the word that ends `textBeforeCaret`, by the settings. Nothing in a field that
    /// has turned auto-correction off or takes an address, with text selected, inside a word, and for one
    /// that no key has just typed (the caret was moved there, a pick or a swipe wrote it) or that the user
    /// wanted as it is.
    func allowedEnglishEdits(atEndOf textBeforeCaret: String) -> EnglishAutoEdits {
        var edits: EnglishAutoEdits = []
        if settings.isEnglishAutocorrectEnabled {
            edits.insert(.corrections)
        }
        if settings.isSpacePickEnabled {
            edits.insert(.completions)
        }
        guard !edits.isEmpty, typedTouches.hasTypedEnd(of: textBeforeCaret),
              let word = EnglishWordEdit.wordFinishedBySpace(textBeforeCaret: textBeforeCaret),
              !keptEnglishWords.contains(word.lowercased())
        else { return [] }
        let proxy = controllerContext.textDocumentProxy
        let isInsideWord = proxy.documentContextAfterInput?.first.map(EnglishWordEdit.isWordCharacter) ?? false
        guard isAutocorrectionAllowed, !isInsideWord, (proxy.selectedText ?? "").isEmpty else { return [] }
        return edits
    }

    /// What a space typed now writes in place of the word before the caret: the word the strip highlights.
    func pendingEnglishSubstitution(allowing allowed: EnglishAutoEdits = .all) -> EnglishWordEdit.Substitution? {
        guard let textBeforeCaret = controllerContext.textDocumentProxy.documentContextBeforeInput else { return nil }
        return englishService?.substitution(
            atEndOf: textBeforeCaret,
            allowing: allowedEnglishEdits(atEndOf: textBeforeCaret).intersection(allowed),
        )
    }

    /// English, before `ending` is written: a space, a mark, a line break or an emoji ends the word before
    /// the caret, which then gives way to its correction (`teh` → `the`) or to the word it begins (`tomor` →
    /// `tomorrow`). Nothing for a letter, nor for a mark in the field of a web search, where an address may
    /// go on with it, nor for a full stop behind a single letter, which may be the first of `i.e.`. Return
    /// only corrects: whoever sends a message wants no more words in it than they typed, and the letters it
    /// replaced are not offered again, for the message may be gone.
    func substituteEnglishWord(before ending: String) {
        guard EnglishWordEdit.endsWord(ending),
              ending.first?.isWhitespace == true || keyboardContext.textInputType != .webSearch
        else { return }
        let isReturn = ending == "\n"
        let pending = pendingEnglishSubstitution(allowing: isReturn ? .corrections : .all)
        noteFinishedEnglishWords([endedEnglishWord(replacedBy: pending)])
        guard var substitution = pending else { return }
        substitution.ending = ending
        write(EnglishWordEdit.edit(from: substitution.typed, to: substitution.written))
        englishSubstitution = isReturn ? nil : substitution
        logger.debug(
            "[AUTOCORRECT] applied typedLength=\(substitution.typed.count) writtenLength=\(substitution.written.count)",
        )
    }

    /// `I.` and a letter right behind it: the `i` was no word but the beginning of `i.e.`, and is written
    /// as it was typed again.
    func takeBackEnglishLetter(before typed: String) {
        guard typed.first?.isLetter == true,
              let substitution = englishSubstitutionAtEventStart,
              substitution.typed.count == 1, substitution.ending == ".",
              let edit = EnglishWordEdit.revert(
                  substitution,
                  textBeforeCaret: controllerContext.textDocumentProxy.documentContextBeforeInput,
                  keepsEnding: true,
              )
        else { return }
        write(edit)
    }

    /// Right after `substituteEnglishWord(before:)`: the typed letters come back, and are left alone from
    /// then on. With `keepsEnding` what ended the word is written back behind them, and they stand there as a
    /// word finished by `finish`. False when the previous event replaced no word, or the text before the caret is
    /// no longer that word.
    func takeBackEnglishSubstitution(keepsEnding: Bool, as finish: Taigi_Engine_WordFinish) -> Bool {
        guard let substitution = englishSubstitutionAtEventStart,
              let textBeforeCaret = controllerContext.textDocumentProxy.documentContextBeforeInput,
              let edit = EnglishWordEdit.revert(
                  substitution,
                  textBeforeCaret: textBeforeCaret,
                  keepsEnding: keepsEnding,
              )
        else { return false }
        write(edit)
        noteBackspaceEdit(
            EnglishBackspaceEdit(deleting: edit.deleteCount, from: textBeforeCaret, inserting: edit.insertText),
        )
        keptEnglishWords.insert(substitution.typed.lowercased())
        if keepsEnding {
            let textBefore = textBeforeCaret.dropLast(substitution.written.count + substitution.ending.count)
            noteFinishedEnglishWords([ownEnglishWord(substitution.typed, finish, behind: String(textBefore))])
        } else {
            learningMark = .broughtBack(substitution.typed)
        }
        logger.debug("[AUTOCORRECT] taken back")
        return true
    }

    /// Backspace right after the keyboard replaced a word. A word finished too soon goes back to the
    /// letters it began with, to type on from; a corrected one is as it was typed, with the space or mark
    /// behind it.
    func takeBackEnglishSubstitutionByBackspace() -> Bool {
        guard let substitution = englishSubstitutionAtEventStart else { return false }
        return takeBackEnglishSubstitution(keepsEnding: !substitution.isCompletion, as: .takenBack)
    }

    private func write(_ edit: EnglishWordEdit.Replacement) {
        for _ in 0 ..< edit.deleteCount {
            hostText.deleteBackward()
        }
        if !edit.insertText.isEmpty {
            hostText.insert(edit.insertText)
        }
    }

    /// `allowsAutocorrection` of the field there is.
    var isAutocorrectionAllowed: Bool {
        let proxy = controllerContext.textDocumentProxy
        return Self.allowsAutocorrection(
            autocorrectionType: proxy.autocorrectionType,
            keyboardType: proxy.keyboardType,
            contentType: proxy.textContentType ?? nil,
        ) && proxy.isSecureTextEntry != true
    }

    /// Whether the field takes auto-correction: not one that turned it off (code, a search), nor one that is
    /// for a name or a word to sign in with, an address or a number.
    static func allowsAutocorrection(
        autocorrectionType: UITextAutocorrectionType?,
        keyboardType: UIKeyboardType?,
        contentType: UITextContentType? = nil,
    ) -> Bool {
        guard autocorrectionType != .no else { return false }
        switch contentType {
        case .username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL:
            return false
        default:
            break
        }
        switch keyboardType ?? .default {
        case .URL, .emailAddress, .namePhonePad, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad,
             .numbersAndPunctuation:
            return false
        default:
            return true
        }
    }

    // MARK: - English Auto-capitalization

    /// English, after an event of the keyboard's own that wrote to the document (a key, a
    /// pick): Shift follows the text now before the caret, so the next letter starts a
    /// sentence with a capital and nothing else does. These events never reach
    /// KeyboardKit's `tryChangeKeyboardCase`, and the host's text-change callback, the only
    /// other thing that sets the case, comes after the next key of a fast typist, or not at
    /// all. Auto-capitalisation off, Caps Lock and a Shift under a finger are left alone.
    /// The English service is told the same, for the next words it offers
    /// (`EnglishAutocompleteService.setNextWordStartsCapitalized`): it knows
    /// neither the field nor the keyboard case.
    func syncEnglishKeyboardCase() {
        let backspaceEdit = englishBackspaceEdit
        englishBackspaceEdit = nil
        guard settings.inputMode == .english else { return }
        var startsCapitalized = false
        defer { englishService?.setNextWordStartsCapitalized(startsCapitalized) }
        guard isAutocapitalizing,
              keyboardContext.keyboardCase != .capsLocked
        else { return }
        let proxy = controllerContext.textDocumentProxy
        // A host that reports no text (an empty field, or one that never tells) is left to
        // KeyboardKit: "no text" must not capitalise every letter there. After a Backspace
        // the text it left is known (`englishTextBeforeCaret`).
        guard let textBeforeCaret = Self.englishTextBeforeCaret(
            reported: proxy.documentContextBeforeInput,
            after: backspaceEdit,
        ) else { return }
        startsCapitalized = Self.englishStartsCapitalized(
            textBeforeCaret: textBeforeCaret,
            autocapitalizationType: proxy.autocapitalizationType,
        )
        let wanted: Keyboard.KeyboardCase = startsCapitalized ? .uppercased : .lowercased
        if keyboardContext.keyboardCase != wanted, !isShiftPressed {
            keyboardContext.keyboardCase = wanted
            logger.debug("[AUTOCAP][SYNC] english keyboardCase=\(String(describing: wanted))")
        }
    }

    /// Backspace in the document (a character, a word, an auto-correction or a swiped word taken
    /// back): the text it left, for the rest of its touch (`BackspaceHold`), and in English for the
    /// case to follow (`syncEnglishKeyboardCase`). What the last event finished has not been left standing.
    func noteBackspaceEdit(_ edit: EnglishBackspaceEdit) {
        learningMarkAtEventStart = nil
        backspaceHold.noteEdit(before: edit.before, after: edit.after)
        guard settings.inputMode == .english else { return }
        englishBackspaceEdit = edit
    }

    /// The text before the caret the English case is read from after an event. The host's
    /// report, unless the event was a Backspace whose edit is known: right after the deletes a
    /// host may still report the text as it stood before them, or nothing at all once the
    /// field is empty, so the case would stay as the deleted word left it (lower case at the
    /// start of the text). Then the text the Backspace left is used.
    static func englishTextBeforeCaret(reported: String?, after backspace: EnglishBackspaceEdit?) -> String? {
        guard let backspace else { return reported }
        guard let reported, reported != backspace.before else { return backspace.after }
        return reported
    }

    /// Whether the next English letter is a capital, as the system keyboard decides it from the
    /// text before the caret and the field's capitalisation (sentences when it names none):
    /// - sentences: at the start of the text or of a line, and after `.`, `!` or `?` (and any
    ///   closing quote or bracket) followed by whitespace;
    /// - words: at the start of the text and after whitespace;
    /// - all characters: always; none: never.
    static func englishStartsCapitalized(
        textBeforeCaret: String?,
        autocapitalizationType: UITextAutocapitalizationType?,
    ) -> Bool {
        let text = textBeforeCaret ?? ""
        switch autocapitalizationType ?? .sentences {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return text.last?.isWhitespace ?? true
        case .sentences:
            return startsSentence(after: text)
        @unknown default:
            return startsSentence(after: text)
        }
    }

    private static func startsSentence(after text: String) -> Bool {
        guard let last = text.last else { return true }
        guard last.isWhitespace else { return false }
        var rest = Substring(text)
        while let character = rest.last, character.isWhitespace {
            if character.isNewline {
                return true
            }
            rest.removeLast()
        }
        while let character = rest.last, "\"')]}\u{201D}\u{2019}".contains(character) {
            rest.removeLast()
        }
        guard let end = rest.last else { return true }
        return ".!?".contains(end)
    }

    /// An action run by code, such as a key of the GoodTaigi grid, which follows its own touches.
    override public func handle(_ action: KeyboardAction) {
        noteShift(action)
        defer { isHandlingShift = false }
        performUnclaimedRelease(of: action)
    }

    /// `action` is about to be handled, Shift or another key.
    private func noteShift(_ action: KeyboardAction) {
        isHandlingShift = action.isShiftAction
        if !isHandlingShift {
            lastShiftTap = nil
        }
    }

    /// FIXME: Workaround for KeyboardKit 10–11, which starts sentences with a capital with
    /// auto-capitalization off as well — see `KeyboardViewController.takeBackUnaskedCapitals()`.
    /// 2026-08-28: removing all of it after migrating to `setupKeyboardKit(for:)`
    /// (KK 10.9.0) still produced sentence-initial uppercase on device with
    /// auto-cap OFF — the benchmark-extension result did not reproduce in this
    /// app, so the workaround stays. Do NOT remove again without a passing
    /// on-device dogfood of the standard path in THIS app.
    ///
    /// - Shift: two taps in a row lock the capitals, counted here. KeyboardKit takes its own start for a tap
    ///   (`StandardKeyboardBehavior.lastShiftCheck`), so the first one of a keyboard that has just come up would lock
    ///   them, and a letter between two taps makes no difference to it.
    /// - Other actions: only call super when auto-cap is on, and never while a finger is on Shift
    override public func tryChangeKeyboardCase(
        after gesture: Keyboard.Gesture,
        on action: KeyboardAction,
    ) {
        let beforeCase = keyboardContext.keyboardCase
        let isAutoCap = isAutocapitalizing

        logger.debug("[CASE][tryChange] gesture=\(String(describing: gesture)) action=\(String(describing: action)) before=\(String(describing: beforeCase)) isAutoCap=\(isAutoCap)")

        if action.isShiftAction {
            if gesture == .release {
                lockCapitalsAfterTwoTaps()
            }
            logger.debug("[CASE][tryChange] after shift: \(String(describing: keyboardContext.keyboardCase))")
            return
        }

        if isAutoCap, !isShiftPressed {
            super.tryChangeKeyboardCase(after: gesture, on: action)
            logger.debug("[CASE][tryChange] after autoCap: \(String(describing: keyboardContext.keyboardCase))")
        } else {
            logger.debug("[CASE][tryChange] skipped")
        }
    }

    /// Shift was tapped.
    private func lockCapitalsAfterTwoTaps() {
        let now = uptime()
        let isSecondTap = lastShiftTap.map { now - $0 < Self.capsLockWindow } ?? false
        lastShiftTap = isSecondTap ? nil : now
        if isSecondTap {
            keyboardContext.keyboardCase = .capsLocked
        }
    }
}

// MARK: - AutocompleteContextUpdater

extension ActionHandler: EnglishTypingStateProvider {}

extension ActionHandler: AutocompleteContextUpdater {
    /// Engine-side predictions arrive here and are mapped to KeyboardKit
    /// `AutocompleteSuggestion` values. This is the only place the
    /// engine's `RustEngineBridge.NextWordEnginePrediction` touches
    /// KeyboardKit types.
    func setNextWordPredictions(_ predictions: [RustEngineBridge.NextWordEnginePrediction]) {
        keyboardController?.state.autocompleteContext.suggestionsFromService =
            Self.predictionSuggestions(predictions)
    }

    /// NextWord prediction cells. Hanji with Romanization (§42): the engine lists a
    /// prediction with romanization as a Hanji row then a romanization row sharing
    /// its identity, deduped per script (`EnginePrediction.cell_script`), each a
    /// `singleScriptCell`. Every other display lists `.paired` rows, one
    /// dual-script suggestion each.
    // CROSS-PLATFORM INVARIANT — mirrors android/.../nextword/NextWordController.kt buildPredictionWords.
    // Drift causes silent divergence (one platform's Hanji with Romanization predictions render hanji-led).
    static func predictionSuggestions(
        _ predictions: [RustEngineBridge.NextWordEnginePrediction],
    ) -> [AutocompleteSuggestion] {
        predictions.map { prediction in
            let roman = romanization(of: prediction)
            switch prediction.cellScript {
            case .hanji, .roman, .english:
                return singleScriptCell(
                    showingHanji: prediction.cellScript == .hanji,
                    hanji: prediction.hanji,
                    roman: roman.isEmpty ? nil : roman,
                    sidechannels: predictionIdentity(prediction),
                )
            case .paired, .UNRECOGNIZED:
                return AutocompleteSuggestion(
                    text: prediction.text,
                    title: prediction.text,
                    subtitle: prediction.subtitle,
                    additionalInfo: predictionIdentity(prediction),
                )
            }
        }
    }

    private static func predictionIdentity(
        _ prediction: RustEngineBridge.NextWordEnginePrediction,
    ) -> [String: String] {
        [
            "isNextWord": "true",
            "hanzi": prediction.hanji,
            // The stored spelling the tap is counted under and NextWord learns;
            // `hanzi` is the shown Hanji the document gets.
            "displayText": prediction.displayText,
            // R5 pair-key (#7): canonical-TL reading for the
            // `(hanji, canonicalTl)` usage the engine counts.
            // `prediction.tl` is the engine-side canonical TL (only
            // `text`/`subtitle` are mode-shaped), matching the
            // Continuous read key. Without it the freq write would
            // land in the legacy `tl == ""` bucket and 重/tāng could
            // inherit a count learned from 重/tîng.
            "canonicalTl": prediction.tl,
            // D1: the romanization the engine resolves the tap from — the
            // view swaps `text` / `subtitle` in swapped and TPS modes, so the
            // tap never reads them back. Empty for a Hanji-only prediction.
            "roman": romanization(of: prediction),
        ]
    }

    /// The romanization a prediction tap is resolved from: `text` when the engine
    /// shaped a subtitle, or when the prediction has no Hanji — Hàn-Lô lām's
    /// word written in romanization, a romanization-only prediction whose `text`
    /// the tap writes. Empty for a Hanji-only prediction.
    // CROSS-PLATFORM INVARIANT — mirrors android/.../nextword/NextWordController.kt predictionWord.
    static func romanization(of prediction: RustEngineBridge.NextWordEnginePrediction) -> String {
        prediction.subtitle != nil || prediction.hanji.isEmpty ? prediction.text : ""
    }

    func resetNextWordSuggestions() {
        keyboardController?.state.autocompleteContext.reset()
    }
}
