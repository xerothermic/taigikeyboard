# iOS swipe typing — design

> **Type**: Reference
> **Keywords**: `swipe typing`, `gesture typing`, `SwipeTypingTracker`, `SwipePath`, `SwipedTail`, `TouchReadingData`, `ios-lexicons`, `experimental`
> **Status**: Experimental, off by default (Settings: Swipe Typing). English is the more mature mode; Tâi-lô and Pe̍h-ōe-jī are alpha.
> **Related**: ../engine/touch.md (how the path is read), ios-english-typing.md, ../contributing/cross-platform-alignment.md §3 (iOS only, Android to follow), ../BUILDING.md §4–5

---

## Summary

- With the setting on, a finger slid across the letter keys of the Tâi-lô, Pe̍h-ōe-jī or English keyboard writes the word it means. TPS (Bopomofo keys) has no swipe.
- With the setting off no swipe starts and nothing of it is loaded. In Tâi-lô, Pe̍h-ōe-jī and TPS no gesture recogniser is installed and no key is measured either; English always notes where a typed letter's finger came down (ios-english-typing.md).
- iOS captures the path and writes the word. Which word it is, the engine says (`engine/touch`); nothing leaves the device and no swipe is stored.

## Capture

| Piece | File | Role |
| --- | --- | --- |
| `KeyTouchRecognizer` | `ios/Sources/TaigiKeyboard/KeyboardExtension/` | A gesture recogniser that only watches: it never recognises, cancels or delays a touch, so taps, long presses and the space drag reach KeyboardKit as before. It reports the newest finger |
| `KeyTouchSurface` | same | What the SwiftUI keyboard reports to UIKit: every letter key with its touch area as drawn, the digits, marks and room around them, and whether a panel is open |
| `SwipeTypingTracker` | `ios/Sources/TaigiKeyboard/Input/SwipeTyping/` | Pure state machine: tap or swipe (below) |
| `SwipePath` | same | The keys as they were when the finger went down and every sample with its time, coalesced ones included |
| `SwipeTypingReleaseGate` | same | Swallows a character release during a swipe that no key claims; the start key's own types nothing because `Actions/HeldKeys.swift` knows the key for a swipe's |
| `KeyTouchController` | `KeyboardExtension/` | Owns the recogniser, the path and the trail; tells `TypedTouches` where each finger came down, and hands the end of a swipe to `ActionHandler.endSwipeTyping(_:)` |
| `SwipeTypingTrailView` | same | The line that follows the finger |

Keys are measured from the keyboard on screen, so one-handed mode, the split keyboard and custom layouts are read as drawn; there is no fixed QWERTY table. Bent rows are the exception: they are read on the straight keyboard (ios-ergonomic-layouts.md). A letter the split keyboard draws in both halves is the one the finger came nearer to. `o͘` is a key of its own.

## Tap or swipe

Of 607 recorded English swipes between two neighbouring keys (How We Swipe) the finger goes 1.45 key widths in 257 ms at the median; two in a hundred stay under 0.75 key widths, one in a hundred is over within 72 ms. From these (`SwipeTypingTracker`):

- A touch that went down on a letter key is a swipe as soon as the finger is on another letter key, 0.75 key widths or more from where it went down.
- A finger that aims at a letter at the edge may come down on the digit or the mark beside it. Its swipe begins at the first letter key it comes to and is read from where it went down; a slide that reaches no second letter stays a press of the digit. The room beside a short row (`A` to `L`) counts as the letter next to it (`LayoutConverter`). A key of several letters (`tsh`, in MOE2 and custom layouts) starts no swipe: none is read with it.
- Right after a letter, a digit or a mark was tapped it has to go 2 key widths, easing back to 0.75 over 0.4 s: in fast typing fingers slide, and nobody swipes that soon.
- A swipe that stayed within 1.2 key widths and was over in 70 ms was a hurried tap, and types its first key.
- There is no time limit for the start. In one recorded swipe of twenty the finger takes more than 0.3 s over the first half key, and the long-press callout opens at 0.5 s only under a finger that has moved 10 points at most (`TouchedKey`, KeyboardKit's `longPressMaxDragDistance`). While a callout is open the finger picks in it, and the touch is no swipe.

When a touch becomes a swipe its key preview goes, and until it ends no callout opens (`ActionHandler.beginSwipeTyping(end:)`, `TaigiCallouts.isSwipeTypingActive`).

**Two fingers.** Thumbs take turns, so a swipe ends when another finger goes down, and its word is written before what that finger types; when that finger is on Backspace the swipe is dropped instead. Whether the recogniser or KeyboardKit hears of a finger first is not documented, so both ways lead to the same text (`KeyTouchControllerTests`).

## Reading

`TouchReadingData.load(for:)` has the engine load the network and the words of the input mode, off the main thread, whenever the settings are synced; once loaded that costs next to nothing. `ActionHandler.writeSwipe(_:)` sends the path with the word before it (`RustEngineBridge.readSwipe`) and gets up to five words with their probabilities, those the engine finds worth showing (`../engine/touch.md` § Reading a path):

- English: the word before the caret, when only spaces part it from the swipe (`SwipeTypingText.previousWord`).
- Taigi: the engine takes it from the pre-edit, or from the last word committed.
- Words just taken back with Backspace go along, so that the same swipe drawn again writes the next likely word.

## Writing the word

- **Taigi.** The word goes into the pre-edit as one event, in the case Shift or Caps Lock asks for, and stays a word of its own (`ComposingManager.appendSwipedWord`): a space parts it from the text in front of it, and from the next letter tapped behind it, which begins the next word. The engine reads the words as they were swiped (`behavioral-invariants.md` §67), so with Space Picks First Candidate on, one Space writes the whole sentence (`gua beh tsiah png` → 我欲食飯). A tone digit behind the word belongs to it, and so does the nasal mark typed with one key (`ⁿ`, by a long press on `n`, or the `nn` key); a hyphen joins it to the next one.
- **What else a Taigi swipe may mean** goes to the engine with the request for candidates, each reading as the whole text it would make (`SwipedTail`, `FetchAtPos.alternative_raws`, §68). Their likeliest words stand among those of the swiped one in the strip, and a tap on one writes it with the text it reads (`CommitContinuous.pending_raw`, §69). They are offered while the swiped word ends the text, also once a Backspace has taken back what came behind it. A tap on a cell of theirs drawn before the last key writes nothing.
- **English.** The word is written to the document under the keyboard's case, with a space before it when it would run into the text there (which ends a typed word as Space does, ios-english-typing.md § What Space writes), and the keyboard's own space after it as after an English pick. The strip shows the word kept, the other readings, and in the cells left the words that may come next; a tap on another word replaces the swiped one.
- **Backspace** right after a swipe takes the whole swipe back (`SwipedText`, `ActionHandler.takeBackSwipedText`): in English the word with the spaces the swipe wrote, in Taigi the word with the space in front of it. The mark is event-scoped like the auto-space arm, and is checked against the text at the Backspace, so after any other key or a moved caret Backspace deletes one character as always; in the pre-edit the first letter of a word takes the space in front of it along (`ComposingManager.deleteBackward`).

## Bundled data

All in `ios/Sources/TaigiKeyboard/Input/SwipeTyping/`, a synchronized group of the app and the keyboard target, so the files are bundled with no project edit. Formats: `../engine/touch.md`.

| File | From | Committed |
| --- | --- | --- |
| `swipe_network.kvsw` | KeyVox's swipe encoder (MIT, `THIRD_PARTY_LICENSES.md`) | yes, with its licence beside it |
| `english_words.txt`, `english_bigrams.bin` | SymSpell's English words and word pairs (MIT), by `ios/tools/build_swipe_lexicons.py` (below) | no: `make ios-lexicons` |
| `english_next_words.txt` | The same: the likeliest next words, for the English strip (`EnglishNextWords`) | no: `make ios-lexicons` |

The Taigi words are those of the bundled dictionary under the user's dictionary switches. `make ios-libs` runs `make ios-lexicons` first; the script is deterministic and needs no network (`tools/ios_swipe_lexicons_test.py`).

### English word data

SymSpell's lists were counted on books and web pages from before smartphones, in lower case and split at apostrophes. The script corrects that for a phone:

- **Words.** `ios/tools/english_vocabulary.txt` holds some 26,000 words with the rate each is typed at, as the keyboard writes them: contractions, chat words and newer words, which the source lacks; names, with their capital; and the words the source counts badly. Some 4,400 rarer names stand there for their capital alone (`=` in place of the rate): like every other word of the source they keep its count, scaled. The rates are estimates from general knowledge: what counts is the order among words on the same path. Web tokens and rare abbreviations (`com`, `org`, `al`) are rated down, not taken out: typed or swiped clearly they are still words.
- **American English.** `ios/tools/english_spellings.txt` names some 1,150 words with two spellings. The British one counts as a twentieth of the American one at most (`BRITISH_SHARE`), both have the word pairs of either, and only the American one is a next word. So `analyzer` comes before `analyser` unless the swipe or the taps clearly say `s`; a British spelling typed on its keys stays a word and is not corrected.
- **Capitals.** A word is listed with a capital only when it is always written so. `may`, `mark` or `apple` is an everyday word as well, and stays in lower case.
- **Word pairs.** What the word before adds to a word (`english_gains`) comes from SymSpell's pairs, each scaled as the count of its second word was: a word the web has ten times too often is there ten times too often after every word. A word without pairs takes those of its twin (`mom` of `mother`; `PAIR_TWINS`). The source has `I` only where somebody wrote it small, a fifteenth of its pairs, so these are counted up (`PAIRS_MISSING_OF_I`). Coarse words are taken out of the pairs.
- **Words on one path.** `its` and `it's`, `of` and `off` or `met` and `meet` are the same swipe, and `its` and `it's` the same taps, so only the rate and the word before tell them apart, and after many words the pairs do not: they hold no contraction and nothing rare on the web. `ios/tools/english_pairs_by_hand.txt` names the words after which one of them is meant (`of its`) or is not (`or it's`); `told_apart` moves its gain as far as that takes at the weights of swipes and of taps. It does the same for a plural, which loses to the possessive where the pairs know the noun (`good girl's` for `good girls`).
- **Next words.** The likeliest of these pairs. `ios/tools/english_next_words_by_hand.txt` gives those after a contraction and after the commonest words, and lists the pairs of adult pages and shops that are not offered; after a person or a place the same few words follow (`SECTION_NEXT_WORDS`).

To add a word, or to have one win over another, edit `english_vocabulary.txt`; a word with a British spelling also goes into `english_spellings.txt`; to have it win after certain words only, `english_pairs_by_hand.txt`; never a count in the script or the source.

## Known limits

- There are no recorded Taigi swipes: how well Taigi is read is measured on swipes put together from English ones (`../engine/touch.md` § Measured).
- A letter tapped behind a swiped Taigi word begins the next word, as in English, also where it would complete the syllable: `h` behind `tsia` gives `tsia h`, not `tsiah`, and two taps on `n` behind `sia` give `sia nn`, not the nasal `siann` (`siaⁿ`), whatever Double-tap nn → ⁿ says. The other readings in the strip and a Backspace for the whole word are the way there, and for the nasal mark a long press on `n`.
- A swiped Taigi word that a pick settled and a Backspace brought back comes without its other readings.
- iOS only. Android can send the same requests.
