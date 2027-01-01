# iOS swipe typing — design

> **Type**: Reference
> **Keywords**: `swipe typing`, `gesture typing`, `SHARK2`, `SwipeDecoder`, `ios-lexicons`, `experimental`
> **Status**: Experimental, off by default (Settings: Swipe Typing). English is the more mature mode; Tâi-lô and Pe̍h-ōe-jī are alpha.
> **Related**: ../contributing/cross-platform-alignment.md §3 (iOS only, Android to follow), build-artifacts.md, ../BUILDING.md §4–5

---

## Summary

- With the setting on, a finger slid across the letter keys of the Tâi-lô, Pe̍h-ōe-jī or English keyboard writes the word its path matches best. TPS (Bopomofo keys) has no swipe.
- With the setting off nothing is installed: no gesture recogniser, no trail view, no key-frame measuring.
- The decoder is rule-based template matching (SHARK2, Kristensson & Zhai 2004). No model, no network, nothing leaves the device and no swipe is stored.
- Word lists are generated at build time from sources already in the repository (`make ios-lexicons`) and are not committed.

## Capture

| Piece | File | Role |
| --- | --- | --- |
| `SwipeTypingRecognizer` | `ios/Sources/TaigiKeyboard/KeyboardExtension/` | A gesture recogniser that only watches: it never recognises, cancels or delays a touch, so taps, long presses and the space drag reach KeyboardKit as before |
| `SwipeTypingSurface` | same | What the SwiftUI keyboard reports to UIKit: the frame of every letter key as drawn, and whether a panel is open |
| `SwipeTypingTracker` | `ios/Sources/TaigiKeyboard/Input/SwipeTyping/` | Pure state machine: a touch that starts on a letter key becomes a swipe when it enters a second letter key, far enough from where it went down, before the long-press delay |
| `SwipeTypingReleaseGate` | same | Swallows a character release during a swipe that no key claims; the start key's own types nothing because `Actions/HeldKeys.swift` knows the key for a swipe's, and a key another finger presses meanwhile types as always |
| `SwipeTypingController` | `KeyboardExtension/` | Owns the recogniser and the trail, decodes on touch-up, hands the result to `ActionHandler.endSwipeTyping(_:)` |
| `SwipeTypingTrailView` | same | The line that follows the finger |

Key frames are measured from the keyboard on screen, so one-handed mode, the split keyboard and custom QWERTY layouts are decoded as drawn; there is no fixed QWERTY table. While a swipe is open, long-press callouts stay closed (`TaigiCallouts.isSwipeTypingActive`).

## Decoding

`SwipeLexicon` and `SwipeDecoder` (`Input/SwipeTyping/`, CoreGraphics value types only, no UIKit, no clock):

1. **Lexicon.** Each `SwipeWord` has its text, its key stops (letters `a`–`z`; a doubled letter is one stop; apostrophes and hyphens are skipped) and a log prior from its count. Words are grouped by first key.
2. **Template.** A word's ideal path is the polyline through the centres of its keys on the frames measured at touch-down, resampled to a fixed number of evenly spaced points.
3. **Pruning.** A word is dropped when its first key is not near where the finger went down, its last key not near where it lifted, or its polyline is much longer or shorter than the path.
4. **Score.** Two channels over the resampled points: *location* (mean distance in key widths, the two ends weighted up) and *shape* (the same after both are centred and scaled). Cost = location term + shape term − weight × log prior; the lowest cost wins. A key the finger only grazes costs nothing.
5. **Output.** The best few words, best first (`SwipeTypingResult.words`). A loaded list with no match writes nothing; a missing list types the letters of the keys passed, so a build without the lists shows.

## Writing the word

- **Taigi.** The best word's letters go into the pre-edit through the key-tap path (`ActionHandler.performRelease`), so the pre-edit, Shift and the engine's candidates behave as if it had been tapped. The swipe's other words follow the engine's top candidate in the strip; a tap swaps the swiped letters for the alternative.
- **English.** The word is written to the document under the keyboard's case, with a space before it when it would run into the text there, and the keyboard's own space after it under the rule of an English pick (Auto-Space on; with Auto-Space off the next swipe writes the space before its own word). The strip shows the word kept and the swipe's other words; a tap replaces the word.
- **Backspace** right after a swipe takes the whole swipe back (`SwipedText`, `ActionHandler.takeBackSwipedText`): in English the word with the spaces the swipe wrote, in Taigi the swiped letters of the pre-edit. The mark is event-scoped like the auto-space arm, and is checked against the text at the Backspace, so after any other key or a moved caret Backspace deletes one character as always.

## Word lists

Three text files, `text<TAB>count`, most frequent first, about 12 000 words each, written by `ios/tools/build_swipe_lexicons.py` into `ios/Sources/TaigiKeyboard/Input/SwipeTyping/` (a synchronized group of the app and the keyboard target, so they are bundled with no project edit). `SwipeLexiconStore` reads the list of the current input mode off the main thread and keeps one list in memory at a time.

| List | Source | Notes |
| --- | --- | --- |
| `swipe_words_taigi_tl.txt`, `swipe_words_taigi_poj.txt` | `dictionary/shared/data/word_unigrams.tsv` | Toneless key strings (tone marks stripped, hyphens dropped, POJ respelled per syllable); readings that share a key string are added up, and each syllable of a longer word counts at half weight |
| `swipe_words_english.txt` | `android/app/src/main/assets/english_freq.txt` (SymSpell, MIT) | The source holds no contraction, no chat word and no capital: the script adds them (`ENGLISH_CONTRACTIONS_MILLIONS`, `ENGLISH_CHAT_WORDS_MILLIONS`, `ENGLISH_CAPITALIZED`; estimated counts) |

The script is deterministic and needs no network; `tools/ios_swipe_lexicons_test.py` tests it. `make ios-libs` runs `make ios-lexicons` first.

## Known limits

- The decoder constants are tuned on synthetic paths (`SwipeDecoderTests`), not on recorded swipes.
- The Taigi lists are cut from corpus counts; their coverage and ranking have had little real use.
- The start key's preview bubble can stay up for the whole swipe: KeyboardKit 11.3.2 ships as a binary and documents no call that resets the input callout from outside.
- English with Auto-Space off (the default): a swiped word gets no space after it, so a letter tapped right after a swipe joins the word; the next swipe spaces itself.
- A Taigi alternative picked from the strip is typed under the Shift state at the tap, so a capital the swiped word had is not carried over.
- Split keyboard: key frames are kept by letter, so a letter drawn on both halves is measured once (the copy reported last), and paths across the gap have had little testing.
- iOS only. The decoder is Swift; when Android follows it moves to the engine so both platforms rank the same words.
