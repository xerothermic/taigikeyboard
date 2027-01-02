# Cross-Platform Alignment (iOS ↔ Android)

iOS and Android are two shells over one Rust engine. Align them on **intended behaviour**, not on API calls; logic both phones need belongs in the engine (`rust-migration-policy.md`). Observable contracts live in `docs/architecture/behavioral-invariants.md`; the Rust / native ownership inventory in `docs/engine/migration-inventory.csv`.

## 1. Refactors freeze behaviour

A refactor may move code; it does not change what the user sees or what is persisted. Two exceptions, each named in the PR:

### 1a. Emergency

Security hole, reproducible crash, or loss of user data (custom dictionary, frequency, settings). Mirror the fix on the other platform or say why not; if it changes an invariant, update `behavioral-invariants.md` and its test in the same PR. Performance, UX glitches and "while we're here" fixes are not emergencies — they get their own round.

### 1b. Parity correction

A refactor exposes an existing iOS / Android divergence and forces a choice. Correct toward the documented invariant, describe before / after on both platforms, pin the result with a test on both, and keep it out of unrelated refactor work. Not a route for feature work.

### 1c. Shared-core candidates

A file marked `// MARK: - Shared-Core Candidate` (Swift) or `// region Shared-Core Candidate` (Kotlin) is pure platform logic with no platform dependency. The marker is a dependency contract, not a claim that the logic is in the engine. Roster: `native_keep` rows of `migration-inventory.csv`; marker syntax in `ios-architecture.md` §5 / `android-guidelines.md` §1.

| Criterion | Swift | Kotlin |
|---|---|---|
| Framework imports | Foundation only | Kotlin stdlib only (+ the project's `engine/*Bridge.kt`) |
| Engine calls | `RustEngineBridge` allowed | `engine/*Bridge.kt` allowed |
| Singletons | no `*.shared`, no KeyboardKit settings store; settings arrive as `EngineSettingsProvider` | no `object` / companion mutable state, no `Application` / `BuildConfig` reach-in; settings arrive as `EngineSettingsProvider` |
| I/O | no `FileManager`, App Group, `Bundle`, DB | no `File`, DB, SharedPreferences, DataStore |
| Clock | caller passes the time | caller passes `nowMs` |
| Concurrency / side effects | no `NotificationCenter`, `Timer`, `DispatchQueue.main`, `@MainActor` / `@Published` / `ObservableObject` | no coroutines / `Dispatchers`, no `java.util.concurrent` |
| Logging | `LoggerBackend` protocol only | `LoggerBackend` interface only |
| External | no URL building, no network | same |

A new tunable constant in a candidate is mirrored on the other platform in the same PR (§3a).

## 2. Where each concept lives

Same concept, different names — check both columns before porting. Paths: iOS under `ios/Sources/TaigiKeyboard/`, Android under `android/app/src/main/java/com/siansiansu/taigikeyboard/`.

| Concept | iOS | Android |
|---|---|---|
| Engine bridge | `Engine/RustEngineBridge+<Domain>.swift` | `engine/<Domain>Bridge.kt` (DTOs top-level in the same file; Kotlin cannot nest them into `RustEngineBridge` from another file) |
| Composing executor | `Input/Composing/ComposingManager`, `ComposingDelegate` | `ime/text/composing/ComposingManager`, `ComposingDelegate` |
| Key events | `Actions/ActionHandler` + `+KeyActions` | `ime/text/keyboard/TextInputKeyHandler`, `ime/text/TextInputManager` |
| Overlapping touches (two thumbs), cancelled touches | `Actions/HeldKeys`, `KeyboardExtension/TouchPresenceRecognizer` | `ime/text/keyboard/KeyTouchCoordinator` |
| Candidate taps | `Actions/ActionHandler+Suggestions` | `ime/text/candidates/CandidateClickHandler` |
| Candidate strip | `Candidates/Views/CandidateView` | `ime/text/candidates/CandidateStrip`, `ime/text/smartbar/` |
| Autocomplete | `Candidates/Services/{Taigi,English}AutocompleteService` | `ime/text/candidates/{Taigi,English}AutocompleteService` |
| Next word | `NextWord/NextWordController` | `ime/text/nextword/NextWordController` |
| Dictionary / user data clients | `Lexicon/Services/` | `ime/dictionary/` |
| Settings store | `Settings/SharedSettings` (`SettingsKey`) | `ime/settings/PrefHelper` (`PreferenceKeys`) |
| Engine settings | `Settings/EngineSettings`, `EngineSettingsProvider` | `ime/settings/EngineSettings`, `EngineSettingsProvider` |
| Service graph | `ServiceGraph/CompositionRoot` | `ime/core/CompositionRoot` |
| Keyboard theme | `Theme/` (model) + `Styling/` (render) | `ime/theme/` + `ime/text/keyboard/KeyContent` |
| Keyboard layouts | `Layout/TaigiLayouts.swift` (code tables) | `assets/ime/text/` JSON + `ime/text/layout/LayoutManager` |
| Split keyboard | `Layout/SplitKeyboardLayout`, `Layout/SplitKeyboardTrigger` | `ime/text/keyboard/SplitKeyboardLayout`, `ime/text/keyboard/FoldableWindowTracker` |
| Space-bar flick | `Actions/SpaceFlick`, `KeyboardExtension/SpaceFlickController` + `SpaceFlickSurface` | `ime/text/keyboard/SpaceFlick`, `ime/text/keyboard/KeyTouchCoordinator` |
| Long-press callouts | `Callouts/` | `ime/popup/` + `LayoutManager` tone marks (engine `GetToneVariations`) |
| Overlays | `Overlays/` | `ime/text/overlays/` |
| App tabs | `App/Tabs/<Tab>/` (`*Tab`, `*View`) | `ui/tabs/<tab>/` (`*Screen`) + `settings/*Activity` |
| i18n runtime | `Strings/` | `i18n/` |

## 3. Name every divergence

When the same behaviour needs different code, the PR names the divergence and classes it **intentional** (platform-imposed, keep) or **pending** (to reconcile). Silent divergence is what this rule prevents.

Intentional today:

- Key-press haptics: Android drives `Vibrator` directly; iOS cannot bypass the System Haptics master (`behavioral-invariants.md` §36 `INVARIANT_KEYPRESS_FEEDBACK_APP_TOGGLE_GATE`).
- Emoji palette: iOS vendored `ISEmojiView`; Android Compose palette (`docs/ui/emoji.md`).
- Layouts and callouts: Swift tables on iOS, JSON assets on Android (loader modeled on FlorisBoard's).
- Settings UI: SwiftUI `Form` + SF Symbols on iOS; the `ui/components/` row kit + `TaigiIcons` on Android; native toggle colours on each (`ui-style-guide.md` § Switch / Toggle).
- Committed-text deletion: Android sends a raw key only to `TYPE_NULL` editors (`android-guidelines.md` §5); iOS always uses `deleteBackward()`.
- Default keyboard font: iOS `system`, Android `openHuninn` — iOS bundles rare-character fonts Android does not (maintainer 2026-10-12).
- Spacebar: iOS long-press drags the cursor (KeyboardKit) and keeps flick alongside it; Android horizontal swipe moves the cursor by default and long-press opens the IME picker (Gboard / FlorisBoard convention), ignoring cursor swipe while composing. Shared EN / Taigi flick behavior lives in `behavioral-invariants.md` §65 (`INVARIANT_space_flick_*`); when **Flick Space Bar to Switch EN / Taigi** is on (off by default), Android aligns with iOS — a quick left or right flick (`<= 300 ms`) switches EN ↔ last Taigi mode, and holding the space bar `>= 300 ms` moves the cursor (`SpaceCursorSwipe.activateAtOrigin`, replacing space-bar long-press IME picker while on; the IME picker stays on the Globe key / system switcher). On a slow drag where a touch was armed and held past `300 ms` without further movement, Android enters cursor mode and emits no space on lift (`TouchOutcome.NONE`), whereas on iOS KeyboardKit retains ownership of a non-flick touch (`SpaceFlickReleaseGate` replays a held space if KeyboardKit released before long-press cursor drag began).
- Layout conventions: Android English bottom row carries `,` `.` (with the 0.15 / 0.095 Return key) and the number row has fraction / superscript popups, while iOS English omits them and widens Return to the built-in iOS width (0.25 portrait / 0.195 landscape) on whole rows, except beside the `台` key back to the GoodTaigi grid, which takes 0.10 of it (on Android that key takes the place of the emoji key); iOS symbols bottom row has the emoji key where Android has the numeric-pad key. Letter-page bottom rows with a `,` key put it after the emoji key on iOS (`123 😊 ,`, the iOS keyboard's emoji-next-to-123 slot) and before it on Android (`?123 , 😊`, Gboard's order); custom layouts keep the same stored order and each platform renders its own.
- Feedback and pickers: Settings reset gives a haptic on iOS and nothing on Android (a failure toast only); a dictionary search result opens an action sheet on iOS, expands inline on Android.
- Split keyboard: shared rules in `behavioral-invariants.md` §64 (`INVARIANT_split_keyboard_*`), plus four intentional platform divergences: (1) **Forced split (iOS only)**: Android shows `Split` only where auto-split applies (Gboard convention); iOS also offers a transient, unpersisted manual split from the toolbar callout on splittable pages when width >= 424 pt (`manualMinimumGapWidth = 64`, `manualPreferredHalfWidth = 200`), clearing on re-tap, one-handed pick, narrow resize, or screen-size change. (2) **Hinge detection & clearance (Android only)**: Android observes Jetpack WindowManager vertical `FoldingFeature` (`FoldableWindowTracker`) to support varied foldable shapes and clear off-center or wide hinges (`HINGE_PADDING_DP = 12`); iOS uses the `600 / 600` size rule for the current book-style foldable iPhone (revisit `UIView.ReservedRegion` / `UIHingeInteraction` if more foldable iPhones ship). (3) **5-key Shift/Backspace overflow, key height, and popups**: on 5-key halves (`⇧ z x c v`, `v b n m ⌫`), Android keeps `0.12f` Shift/Delete fixed and flex-shrinks letters slightly (matching Gboard), keeps full portrait key height in split landscape when `screenHeightDp >= 500`, and sizes split key-press popups in portrait proportion; iOS keeps uniform `halfWidth / 5` letters by scaling Shift/Backspace down to `1.0×` on 5-key halves and keeps KeyboardKit's default row height and preview balloon. (4) **Default**: the Split Keyboard setting is off on iOS (iPad, foldable iPhone) until the user turns it on; Android keeps it on.

Pending today (the feature ships on one mobile platform and the other is to follow; when it does, it becomes an `INVARIANT_*` entry in `behavioral-invariants.md` with a test on both platforms):

- Swipe typing: iOS only, Android to follow. With Swipe Typing (experimental, off by default), a finger slid across the letter keys of the Tâi-lô, Pe̍h-ōe-jī or English keyboard writes the word the engine reads in its path (`engine/touch`, `docs/engine/touch.md`); while the finger is on its way the strip shows the word it would write now, read off the main thread eight times a second at most (`SwipeReader`); the swipe's other words wait in the candidate strip (in Taigi their Hanji stand among those of the swiped word, `behavioral-invariants.md` §68), a Backspace right after the swipe takes the whole word back, and the same swipe drawn again then writes another word. In Taigi each swiped word stays a word of its own in the composition (§67). TPS has no swipe. Android sends the same `PrepareTouch` and `ReadSwipe`, `alternative_raws` and `pending_raw` when it follows, with the files iOS bundles. Keep the stored key `swipeTypingEnabled` with the default off. Design: `docs/architecture/ios-swipe-typing.md`.
- One-handed candidate strip: iOS only, Android to follow. With one-handed mode on (off by default), the candidate bar with its tool shortcuts, the expanded candidate grid and the one-handed callout take the docked key area (the bar goes back to full width under the emoji keyboard and the settings, layout and symbol panels, which are never docked; on a narrow docked bar the tool shortcuts draw compact, and the callout stays inside the docked area, shrinking its labels to 70% where four cells would not fit); Android docks the keys and keeps its smartbar full width. Keep the key area's span for the strip: `OneHandedMode.keyAreaFraction` / `KEY_AREA_FRACTION` (0.8) on the mode's side, its leading or trailing edge like the docked keys (both mirror in a right-to-left layout).
- The space after an English pick: iOS only, Android to follow. iOS writes it whatever Auto-Space says, arms it (`ActionHandler.englishAutoSpaceArmed`), and asks no setting for what an arm allows: an attaching mark, typed or picked from the symbol panel, takes its place, and a Space press right after it writes nothing and counts as the first half of a double space (`INVARIANT_AUTO_SPACE_SWALLOW_FIRST_IDLE_SPACE`). Android does all of that only under Auto-Space (`TaigiKeyboard.armEnglishAutoSpace`). Keep that a space the user typed never arms.
- English words read from the touches: iOS only, Android to follow. The engine reads the word before the caret from where the fingers came down, the word before it and how common each word is (`ReadTaps`, `docs/engine/touch.md` § Reading key presses), a missed space and a digit hit for the letter under it included (`ofthe` → of the, `h3llo` → hello). With Auto-Correction (English) on (off by default), Space, a mark, an emoji and Return write the word that was meant (`teh` → `the`); with Space Picks First Candidate on, all of these but Return also finish a word (`tomor` → `tomorrow`). The strip highlights that word beforehand beside the typed letters in quotes, and a tap on those or a Backspace right after it brings them back. A pick replaces the word before the caret also once a space follows it (`teh ` + `the` → `the `), with a space of its own at the end of the text or a line whatever Auto-Space says. Android matches prefixes and edit distance (`EnglishWordMatcher`), writes nothing unasked, and its pick replaces only up to the caret and spaces under Auto-Space (`CandidateClickHandler.handleEnglishCandidateClick`). Android sends the same `ReadTaps` when it follows. Keep the pick's word rule (`EnglishWordEdit.fragment`) and the stored key `englishAutocorrectEnabled` with the default off. Design: `docs/architecture/ios-english-typing.md`.
- Learned English words: iOS only, Android to follow. An English word that neither the bundled list nor the contacts nor the system's spelling checker has is learned when the user chose it, or the second time it was typed and left standing; it is then never corrected, offered, finished and swiped, and listed and deleted under Learning Records (`docs/engine/touch.md` § Words the user teaches the keyboard). Android opens the user data without `OpenUserData.learns_english`, so the engine keeps no such store there, and its Learning Records page does not list the kind. Keep the counting in the engine: the platform only says how a word came to stand in the text (`LearnWord`), and nothing for fields that take no auto-correction. Design: `docs/architecture/ios-english-typing.md` § Learning.
- English next words: iOS only, Android to follow. With English Next-Word Suggestions on (off by default; app Settings tab only), after a finished English word with nothing to correct and its space, the strip offers the words likeliest to follow it from a bundled bigram list (`EnglishNextWords`, `english_next_words.txt`); a tap writes the word after that space. Android's English mode offers no next words (its NextWord is Taigi's, from the engine). Keep the stored key `englishNextWordEnabled` with the default off.
- English accents: iOS only, Android to follow. A long press on a letter of the English keyboard offers the letter itself and its accents (`e é è ê ë …`, `TaigiCallouts.EnglishCallouts`), and a word with one is left alone (the engine reads the letters a–z only). Android's English letters have no pop-ups (`LayoutManager.mergeLayouts`). Keep that the letter comes first: a finger that only rested on its key types it.
- English punctuation width: iOS only, Android to follow. iOS English mode is always half-width on every page whatever the full-width setting says (`SharedSettings.isFullWidthPunctuation` returns false there): its keys and long-press callouts never offer `，` `。`, and the 文/A key is hidden. Android's `PrefHelper.isFullWidthPunctuation` has no input-mode guard. Keep that the stored width is Taigi's and English never changes it.
- Backspace: iOS only, Android to follow. iOS deletes when the finger goes down, with the key's click and haptic, and never on the lift; held, the key repeats ten times a second after half a second and takes whole words from the document once it has been down for two seconds (`BackspaceHold`, `BackspaceWord`). A composition loses characters only, and the delete that empties it rests the key for 0.75 s: a hold that clears a syllable does not run on into the text before it unless the key stays down through that pause. Another key going down ends the hold, and so does the system when it cancels the touch (`TouchPresenceRecognizer`). A finger that slides left from the key instead takes a word about every 22 pt, brings the words back on its way back and keeps what is gone when it lifts, with a selection haptic for each (`BackspaceSlide`): in the document only, on its own line, and not once the key has begun to repeat. Android deletes on the lift and, held, one character every 50 ms after 500 ms, from an emptied composition straight into the document (`KeyTouchCoordinator`); it has no slide. Keep that one tap is one delete of one user-perceived character.
- Slides from Shift and the page keys, Shift held: iOS only, Android to follow. Shift, `123`, `#+=` and `ABC` act when the finger comes down; the key it then slides to is typed when it lifts, and the keyboard goes back to lower case or to the page before. What other fingers type while one stays on Shift comes in capitals, and Shift goes off when that one lifts (`KeySlide`). On Android these keys act on the lift, or when the next finger comes down, and a finger that leaves its key cancels it (`KeyTouchCoordinator`). Keep that a lift beside all keys, or back on the key, is a tap. Design: `docs/ui/layout.md` § Shift and the page keys under a finger.
- Back to the letters: iOS only, Android to follow. A Space behind a mark brings the letters back in every input mode, and in English an apostrophe does (`PageReturn`); Android stays on the marks until `ABC`. Keep that a Space ahead of any mark leaves them, and so does a field that opened on them.
- Space Picks First Candidate: iOS only, Android to follow. With it on (off by default), Space while composing writes the strip's first candidate and goes on composing what the candidate leaves over (`taigi` → 台語, `taigig` → 台語 with `g` still composing), and a mark, a symbol or an emoji writes the first candidate in front of itself (`taigi` + `，` → `台語，`), in one engine step (`ConfirmCompositionThenInsert`) as the desktops' punctuation does. A mark ends the composition, so unlike Space, and unlike the desktops, it picks only a candidate that takes in every letter (`hello,` stays `hello,`). Return still writes the letters as typed, and so do Space and a mark when the strip lists no candidate or the field takes an address (`KeyboardContext.isAddressField`), `@` anywhere, and marks in the field of a web search, where an address may be typed. What Space picks is the first candidate on screen, however long ago it was listed: the candidates of a composition are ranked by the time of its last edit (`ComposingManager.lastEditMs`). The Space that picked is the space behind the word: under Hanji nothing follows, after romanization one space does, whatever Auto-Space says, and a quick second Space makes the period of a double space. In TPS Space is still the syllable's first tone where it can be one. The Space key then says 選 (suán / soán) while composing and Return 好 (hó). The GoodTaigi grid, whose marks commit the highlighted candidate in any case, keeps its own rule for marks. In English the same setting finishes words (above). Android writes the letters as typed for Space and marks. Keep the stored key `spacePickEnabled` with the default off.
- English words in Taigi: iOS only, Android to follow. With English Words in Taigi on (off by default), the letters of a Tâi-lô or Pe̍h-ōe-jī composition, or a swipe there, may be an English word, which the engine sets among the candidates (`behavioral-invariants.md` §70, `docs/engine/touch.md` § English among Taigi): `send` + Space writes `send` and not 細 with `nd` left over, and `台語 typing in English` is typed in one go. Android leaves `AppConfig.english_in_taigi` unset and gets the candidates it always had; it knows neither `CELL_SCRIPT_ENGLISH` nor `COMMIT_SCRIPT_ENGLISH`. When it follows it sends the switch, names the English files in `PrepareTouch`, sends with the fetch where the fingers came down and the English word before (`FetchAtPos.pending_word`), and draws and commits such a cell as the one word it is. Keep the stored key `englishInTaigiEnabled` with the default off, and that Space and a mark write an English word that comes first also with Space Picks First Candidate off. Design: `docs/architecture/ios-english-typing.md` § English words in Taigi.

### 3a. Invariants: constants, tests and docs move together

- Behaviour that must match carries an `INVARIANT_*` label in `behavioral-invariants.md`. A rule both platforms compute belongs in the engine (examples: `IsAttachingPunctuation`, `ExternalLookupDigitForm`, `DictionarySearchRow.sources`); a mirrored platform pair is the fallback for what cannot move.
- A mirrored constant carries `// CROSS-PLATFORM INVARIANT — mirrors <other file>[:<symbol>]. Drift causes silent divergence.`
- The pinning test names its label: a `// INVARIANT_<LABEL> (<doc> §N)` comment above it, or a name prefix (`fn invariant_<label>_…` / `func testINVARIANT_<label>_…` / `fun INVARIANT_<label>_…`). CI `INVARIANT labels` (`tools/invariant_labels.py`) fails when a documented label is in no test; `tools/invariant_labels_pending.txt` only shrinks.
- Changing an invariant constant updates iOS source, Android source, `behavioral-invariants.md` and the test in one PR.

### 3b. Verify a divergence before asserting it

Before writing "iOS does X, Android does Y", grep both sides case-insensitively for `(matches|mirrors) (the )?(iOS|Android)` and `CROSS-PLATFORM INVARIANT`. Such a comment means parity was intended — an observable difference there is a bug, not a design choice.

## 4. Boundaries

### 4.1 Engine non-goals

The engine never owns, and these stay in Swift / Kotlin:

- Candidate UI navigation, layout and styling — the engine returns neutral candidate values (as `khiin-rs/protos/src/command.proto:114` leaves display to the client).
- Platform text-region types (`NSRange`, `UITextDocumentProxy`, `InputConnection`, `EditorInfo`, view types) — protos carry strings, numbers and engine value types only.
- KeyboardKit / Android IME bindings.
- Asset copy and path resolution (`Bundle.main`, `filesDir`, `AssetManager`) — the engine receives a path or handle (`docs/architecture/data-artifacts-portability.md` §7).
