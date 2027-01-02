# Emoji Keyboard

> **Type**: Feature
> **Keywords**: `emoji`, `ISEmojiView`, `skin-tone`, `media-input`, `emoji-search`
> **Related**: ../architecture/behavioral-invariants.md (§13 atomic external insert), ../architecture/data-artifacts-portability.md, ../architecture/system-overview.md

---

## Summary

- Full emoji palette on both platforms, backed by the in-repo `emoji` data pipeline (`dist/emoji.json`, Unicode Emoji 17.0 / CLDR 48, 1889 emoji, 9 categories).
- **Intentional UI divergence**: iOS uses the vendored third-party `ISEmojiView` (UIKit); Android uses a custom Jetpack Compose palette. This is recorded per `docs/contributing/cross-platform-alignment.md` §3, not a parity bug.
- Both insert emoji through the engine's atomic preedit-commit path (`ComposingManager.commitPreeditThenInsertExternal`) — the one strict parity point.
- On iOS an emoji is found by an English, Mandarin or Taigi word (§ Search); Android has no search yet.

---

## Files

### iOS

| File | Responsibility |
|------|----------------|
| `Emojis/EmojiService.swift` | Wraps vendored `ISEmojiView`; configures `KeyboardSettings`, bridges `EmojiViewDelegate` → `EmojiServiceDelegate`; exposes `emojiKeyboardView` via `UIViewRepresentable` |
| `Emojis/EmojiSearch.swift` | The search while it is open: the query, and the emoji found for it |
| `Emojis/EmojiSearchViews.swift` | The key above the emoji that opens the search (`EmojiSearchKeyPlace`), and the strip above the letters (`EmojiSearchRow`) |
| `Actions/ActionHandler+EmojiSearch.swift` | What the keys do while the search is open, its beginning and its end |
| `Emojis/EmojiFinder.swift`, `EmojiSearchTerms.swift`, `EmojiSearchIndex.swift` | From the query to the emoji: the lookup in the lexicon, the words to look for, and the emoji that have them. The last two are pure |
| `ios/tools/build_emoji_search.py` | Writes `Emojis/emoji_search.txt`, the words by which an emoji is found |
| `Emojis/TaigiEmojiData.swift` | Loads bundled `emoji.json`, maps `emoji/` categories → ISEmojiView `[EmojiCategory]`, CoreText glyph-filters. Single source, no fallback |
| `KeyboardExtension/KeyboardViewController+EmojiDelegate.swift` | `EmojiServiceDelegate`: emoji insert (atomic), switch-to-alphabetic, dismiss, backspace |
| `Layout/KeyDef.swift` / `LayoutConverter.swift` | `.emoji` key def → KeyboardKit `.keyboardType(.emojis)` |
| `ios/Vendor/ISEmojiView/` | Vendored third-party emoji UI (category bar, grid, skin-tone pop-preview, recents). Emoji are drawn with `EmojiFontSource`, never a label with a font made by name: CoreText keeps every image drawn from such a font, which took the extension to 200 MB |

### Android

| File | Responsibility |
|------|----------------|
| `ime/media/emoji/EmojiLayoutData.kt` | Moshi-decodes `emoji.json` → model; `PaintCompat.hasGlyph` gate. Single source of truth |
| `ime/media/emoji/EmojiPaletteView.kt` | Compose UI: category tab row + `HorizontalPager` + `LazyVerticalGrid` (7 cols); long-press `EmojiVariationsPopup` |
| `ime/media/emoji/EmojiKeyboardView.kt` | `FrameLayout` host embedding `ComposeView`; async data load on IO; routes taps to `MediaInputManager` |
| `ime/media/emoji/EmojiPreferences.kt` | DataStore (`emoji_preferences`) — persisted preferred skin tone |
| `ime/media/emoji/EmojiSkinTone.kt` | 6 Fitzpatrick tones (incl. DEFAULT) + codepoint mapping |
| `ime/media/MediaInputManager.kt` | Media-mode host (ViewFlipper, switch-to-text + backspace buttons, `sendEmojiKeyPress`) |

---

## Show + insert flow

**iOS** — tapping the `.emoji` key maps (via `LayoutConverter`) to KeyboardKit's `.keyboardType(.emojis)`; KeyboardKit swaps in `TaigiKeyboardView`'s `emojiKeyboard:` builder, which renders the key of the search at the height of the candidate bar and below it the `ISEmojiView` at the height of the keys, so the page is as high as the letters. Selecting an emoji → `EmojiServiceDelegate.emojiDidSelect` → `ComposingManager.commitPreeditThenInsertExternal(emoji)`. The ABC button returns to `.alphabetic`.

**Android** — the emoji-toggle key carries `KeyCode.SWITCH_TO_MEDIA_CONTEXT (-213)`; `TextInputKeyHandler` calls `setActiveInput(R.id.media_input)`, flipping to the media ViewFlipper. `EmojiKeyboardView` async-loads `emoji.json` on `Dispatchers.IO`, sets Compose content observing the skin-tone Flow. Tap → `MediaInputManager.sendEmojiKeyPress` → `ComposingManager.commitPreeditThenInsertExternal(emoji, ic)`. The switch-to-text button emits `SWITCH_TO_TEXT_CONTEXT`.

The atomic-insert routing is `INVARIANT_composing_external_insert_commits_preedit_atomically` (behavioral-invariants §13) — both platforms honor it; an in-progress preedit is committed before the emoji, never interleaved.

---

## Search (iOS)

The key above the emoji opens the letters again. Above them, in the place of the candidate bar, stands the strip of the search: the query with a caret, the emoji found in a row that scrolls, and a cross.

- A tap on an emoji writes it as the emoji keyboard does and adds it to the recent ones. The search stays open for another one.
- An emoji that is held shows its skin tones in the same row, until one is tapped or the cross takes them away.
- The cross and the emoji key end the search and bring the emoji keyboard back. Another text field ends it too, and so does the keyboard when it goes away.

### While it is open, the text gets nothing but the emoji

The keys write into the query (`EmojiSearch`), a plain string: the engine has one composition, and that is the one in the text. `ActionHandler` sees to it in two places, so that it holds for a tap, a long press, a pop-up, a swipe and a held key alike:

- `performRelease(of:)` gives every key to `searchEmoji(with:)`. Space writes a space, Backspace deletes (the whole word right after a swipe), Return writes the first emoji, and Shift, the page keys, the globe and the key that hides the keyboard do what they always do. Any other key does nothing.
- `performInputEvent`, through which every key, pick and panel writes into the text, drops what comes while the search is open. Only what `isMeantInSearch` passes: the emoji that was picked, and the commit of a composition when the input mode is switched.

Backspace is a case of its own, because it acts while it is down: its repeats and its slide go to the query too (`ActionHandler+Backspace`), and a finger that stays on the space bar takes hold of no caret.

A composition under way stays marked in the text during the whole search. The emoji that is picked commits it in the same write (§ Show + insert flow); after the cross it goes on where it was.

Fingers may still be down when the search ends. `settleHeldKeys()` comes first, so that a lift, a repeat of Backspace or the rest of a swipe does nothing in the text that has the keys again.

The GoodTaigi grid writes into the text by strokes of its own, so the letters stand in its place during a search. The letters are small at the start of a sentence too: auto-capitalization is for the text.

### What a query finds

`EmojiFinder` looks off the main thread, on the queue on which the user data is read, and for the query as it stands: a letter more cancels the search before it.

1. **English.** Every word of the query has to be one of the words in the name and the keywords of the emoji, or the plural or the beginning of one. Words that say nothing of what is meant (`EmojiSearchTerms.fillers`: `i`, `you`, `the`, `my`) are not looked for next to others: `i'm sorry` finds what `sorry` finds. A flag has the two letters of its land too.
2. **Taigi and Mandarin.** The lookup of the app's dictionary page (`RustEngineBridge.dictionarySearch`) says which Hanji the letters may be written with, tones or none, in the romanization of the input mode, and asks every dictionary, also one that is switched off; English mode takes that of the Taigi mode before it, or TL after TPS. The ten likeliest are looked for among the Mandarin and Taigi words of each emoji: `kau` finds 🐕 by 狗.
3. **Order** (`EmojiSearchIndex`). What a word means first by the list below comes before everything else. After it a whole name counts for more than a whole word, and that for more than the beginning or the end of one. In an English name the last word says what the emoji is, so `heart` finds the red heart before the heart hands; a Taigi word for the name counts for more than one for a keyword. The many emoji of one word do not keep those of the next from the first places.
4. **The language that the keyboard types.** Where it has the query as a whole word, one of its emoji comes first: `hi` is 👋 in English mode and 🐟 (魚) in a Taigi mode. What the other language has follows behind the first ones.

Both languages are always looked for, whatever the input mode.

### Words

`emoji_search.txt` has one line for each emoji of `emoji.json`, with its English and Mandarin names and its English, Mandarin and Taigi keywords. An emoji with the Mandarin word 貓 also gets the Taigi words that 台華線頂對照典 and iTaigi 華台對照典 have for it, but for those that insult somebody or are foul (`LEFT_OUT` and `CONTEMPT` in the script): 賊頭 finds no police officer.

`emoji/src/search_first.tsv` says by hand which emoji an everyday word means first, in English and in Taigi, for the words that find the wrong one, or none, by themselves: `car` is 🚗 and not a railway car, 新年 is 🎉. A Taigi or Mandarin word is there with its reading, and the build stops at a pair of both that the lexicon does not have. Any other word that is missing goes into `emoji/src/overrides.tsv` ([authoring](../../emoji/docs/emoji-data-authoring.md)), a Taigi one in Hanji: how it is read comes from the lexicon. `make ios-lexicons` generates the file (`ios/tools/build_emoji_search.py`, tests `tools/ios_emoji_search_test.py`); it is not committed, and its license is in [`THIRD_PARTY_LICENSES.md`](../../THIRD_PARTY_LICENSES.md).

### Memory

The keyboard extension may have 64 MB. So the file (240 KB) is opened for each search, gone through as bytes and let go again, and the strip draws its emoji with `EmojiDrawingView`, as the cells of the emoji keyboard do. Nothing of it is there before the first search.

---

## Cross-platform divergence

| Aspect | iOS | Android |
|---|---|---|
| Emoji UI | Vendored **ISEmojiView** (UIKit) in `UIViewRepresentable` | Custom **Jetpack Compose** (`EmojiPaletteView`) |
| Mode switch | KeyboardKit native `.keyboardType(.emojis)` | `SWITCH_TO_MEDIA_CONTEXT` keycode → ViewFlipper |
| Recently-used | ISEmojiView built-in, persisted to `UserDefaults` (count 30) | **None** — no recents category or persistence |
| Skin-tone persistence | None app-side (ISEmojiView pop-preview only) | DataStore `emoji_preferences` (`preferred_skin_tone`), applied as default base |
| Categories shown | 8 (+ recents) — merges `smileys_emotion`+`people_body` | 9 — those two are separate tabs |
| Keyword search | § Search, from a file of its own; `TaigiEmojiData` does not decode the keywords (memory-lean) | Keywords decoded but **no search UI consumes them** |
| Glyph filter | CoreText `CTFontGetGlyphsForCharacters` (AppleColorEmoji) | `PaintCompat.hasGlyph` |
| Atomic insert | `commitPreeditThenInsertExternal` | `commitPreeditThenInsertExternal` — **parity** |

---

## Data — `emoji/dist/emoji.json`

Generated by the in-repo `emoji/` pipeline; pipeline and pinned versions: [emoji/README.md](../../emoji/README.md); JSON schema and the invariants both platforms rely on: [output-contract.md](../../emoji/docs/output-contract.md). Each platform decodes the file into its own native model and glyph-filters the whole grapheme cluster at load. iOS bundles it as a keyboard-extension resource (missing file → `assertionFailure`, no fallback); Android mounts `../emoji/dist` as an assets srcDir (`app/build.gradle.kts`), and a parse failure logs and returns an empty map.

## Constants

- iOS recents count: 30 (`EmojiService.swift`); ISEmojiView cap `MaxCountOfRecentsEmojis = 50`.
- iOS search: at most 60 emoji, and 200 words of the lexicon looked at for a query (`EmojiFinder`).
- Android grid: 7 columns, 240.dp grid height, 35.sp emoji font, variations popup 6/row.
- Android skin tones: `EmojiSkinTone` — DEFAULT + the five Fitzpatrick modifiers (U+1F3FB–1F3FF).

---

## See also

- `behavioral-invariants.md` §13 (atomic external insert), popup-hide invariants.
- [callouts.md](callouts.md) (the long-press popup mechanism the emoji skin-tone variations reuse on Android).
