# iOS swipe typing — design

> **Type**: Reference
> **Keywords**: `swipe typing`, `gesture typing`, `both thumbs`, `SwipeTypingTracker`, `SwipeTouches`, `KeyboardHalves`, `SwipePath`, `SwipedTail`, `SwipeReader`, `SwipePreview`, `TouchReadingData`, `ios-lexicons`, `experimental`
> **Status**: Experimental, off by default (Settings: Swipe Typing). English is the more mature mode; Tâi-lô and Pe̍h-ōe-jī are alpha.
> **Related**: ../engine/touch.md (how the path is read), ios-english-typing.md, ../contributing/cross-platform-alignment.md §3 (iOS only, Android to follow), ../BUILDING.md §4–5

---

## Summary

- With the setting on, a finger slid across the letter keys of the Tâi-lô, Pe̍h-ōe-jī or English keyboard writes the word it means. TPS (Bopomofo keys) has no swipe.
- While the finger is on its way, the strip shows the word it would write now.
- On a keyboard in two halves, the split keyboard and the fan, both thumbs may draw one word together (§ Both thumbs).
- With the setting off no swipe starts and nothing of it is loaded. In Tâi-lô, Pe̍h-ōe-jī and TPS its gesture recogniser is not installed either. English always notes where a typed letter's finger came down, and so do the two romanizations where English Words in Taigi is on (ios-english-typing.md).
- iOS captures the path and writes the word. Which word it is, the engine says (`engine/touch`); nothing leaves the device and no swipe is stored.

## Capture

| Piece | File | Role |
| --- | --- | --- |
| `KeyTouchRecognizer` | `ios/Sources/TaigiKeyboard/KeyboardExtension/` | A gesture recogniser that only watches: it never recognises, cancels or delays a touch, so taps, long presses and the space drag reach KeyboardKit as before. It reports every finger |
| `KeyTouchSurface` | same | What the SwiftUI keyboard reports to UIKit: every letter key with its touch area as drawn, the digits, marks and room around them, and whether a panel is open. Apart from these, every key of every page, for a finger that slides from Shift or a page key ([`layout.md`](../ui/layout.md)) |
| `SwipeTypingTracker` | `ios/Sources/TaigiKeyboard/Input/SwipeTyping/` | Pure state machine of one touch: tap or swipe (below) |
| `SwipeTouches` | same | Pure: which touches may write one word together, what of it stands in the text, and what to write for the engine's answer. On a keyboard in one piece the newest touch alone |
| `KeyboardHalves` | same | The letter keys on either side of the gap, and which half a finger is on |
| `SwipePath` | same | The keys as they were when the finger went down and every sample with its time, coalesced ones included |
| `SwipeTypingReleaseGate` | same | Swallows a character release during a swipe that no key claims; the start key's own types nothing because `Actions/HeldKeys.swift` knows the key for a swipe's |
| `KeyTouchController` | `KeyboardExtension/` | Owns the recogniser and the trails, brings the fingers to `SwipeTouches` (which `ActionHandler` holds) and tells `TypedTouches` where each came down; hands a swipe on its way to `SwipeReader` and its end to `ActionHandler.endSwipeTyping(_:)` |
| `SwipeTypingTrailView` | same | The line that follows a finger, one for each half |

Keys are measured from the keyboard on screen, so one-handed mode, the split keyboard and custom layouts are read as drawn; there is no fixed QWERTY table. Bent rows are the exception: they are read on the straight keyboard (ios-ergonomic-layouts.md). A letter the split keyboard draws in both halves is the one the finger came nearer to. `o͘` is a key of its own.

## Tap or swipe

Of 607 recorded English swipes between two neighbouring keys (How We Swipe) the finger goes 1.45 key widths in 257 ms at the median; two in a hundred stay under 0.75 key widths, one in a hundred is over within 72 ms. From these (`SwipeTypingTracker`):

- A touch that went down on a letter key is a swipe as soon as the finger is on another letter key, 0.75 key widths or more from where it went down.
- A finger that aims at a letter at the edge may come down on the digit or the mark beside it. Its swipe begins at the first letter key it comes to and is read from where it went down; a slide that reaches no second letter stays a press of the digit. The room beside a short row (`A` to `L`) counts as the letter next to it (`LayoutConverter`). A key of several letters (`tsh`, in MOE2 and custom layouts) starts no swipe: none is read with it.
- Right after a letter, a digit or a mark was tapped it has to go 2 key widths, easing back to 0.75 over 0.4 s: in fast typing fingers slide, and nobody swipes that soon. On a keyboard in two halves it is 0.2 s: there one thumb taps its letter of a word and the other one draws a short stroke right behind it (`her`).
- A swipe that stayed within 1.2 key widths and was over in 70 ms was a hurried tap, and types its first key.
- There is no time limit for the start. In one recorded swipe of twenty the finger takes more than 0.3 s over the first half key, and the long-press callout opens at 0.5 s only under a finger that has moved 10 points at most (`TouchedKey`, KeyboardKit's `longPressMaxDragDistance`). While a callout is open the finger picks in it, and the touch is no swipe.

When a touch becomes a swipe its key preview goes, and until it ends no callout opens (`ActionHandler.beginSwipeTyping(end:)`, `TaigiCallouts.isSwipeTypingActive`).

**Two fingers.** On a keyboard in one piece thumbs take turns, so a swipe ends when another finger goes down, and its word is written before what that finger types; when that finger is on Backspace the swipe is dropped instead. Whether the recogniser or KeyboardKit hears of a finger first is not documented, so both ways lead to the same text (`KeyTouchControllerTests`). In two halves the other thumb may go on with the word instead (§ Both thumbs).

## Reading

`TouchReadingData.load(for:)` has the engine load the network and the words of the input mode, off the main thread, whenever the settings are synced; once loaded that costs next to nothing. When the finger lifts, `SwipeReader.finish(_:)` sends the path with the word before it (`RustEngineBridge.readSwipe`) and gets up to five words with their probabilities, those the engine finds worth showing (`../engine/touch.md` § Reading a path):

- English: the word before the caret, when only spaces part it from the swipe (`SwipeTypingText.previousWord`).
- Taigi: the engine takes it from the pre-edit, or from the last word committed. Where English Words in Taigi is on, an English word right before the swipe goes along (`ComposingManager.englishWordBeforeSwipe`), and a word read may be English (`TouchReading.isEnglish`).
- Words just taken back with Backspace go along, so that the same swipe drawn again writes the next likely word.

## The strip while the finger is on its way

The strip shows the word that a lift would write now, highlighted, and the next two likely ones. Nothing is written and the composition stays as it is; in Taigi the Hanji come with the lift.

| Piece | File | Role |
| --- | --- | --- |
| `SwipePreviewTiming` | `ios/Sources/TaigiKeyboard/Input/SwipeTyping/` | Pure: when to read, and whose answer still counts |
| `SwipeReader` | `ios/Sources/TaigiKeyboard/Actions/` | Puts the questions to the engine: those for the strip off the main thread (`TouchReadingData.read`), the one at the lift on it |
| `SwipePreview` | `ios/Sources/TaigiKeyboard/Candidates/Services/` | The words and the cells they stand in |
| `SwipePreviewOverlay` | `ios/Sources/TaigiKeyboard/Candidates/Views/` | Draws them in place of the strip's own |

- **When it reads.** As soon as the touch is a swipe, but not in its first 70 ms, when it may still be a hurried tap. Then every 0.125 s at most, one read at a time and always the newest path, and only when the finger has gone a quarter of a key from where the last read found it. A finger that stops is read where it stopped.
- **What it shows.** Three cells of equal width in every mode, like those for a typed word (ios-english-typing.md § The strip, also for the guideline). The best word stands in the first. Another word that is still among the three keeps its cell, so a cell in the middle may be empty. Nothing shows before the best word has a probability of 0.25; from then on the strip follows the finger, for it would write even an unlikely word. The words look as they will when written: in the case of the keyboard, and with the marks of Pe̍h-ōe-jī (`PojMarkerOptions.rendered`, held to the engine's by `PojMarkerOptionsTests`).
- **The lift does not wait.** The whole path is read at once. A read for the strip that is still under way does not hold that up (`../engine/touch.md` § Request), and its answer is dropped. Only two answers are taken in place of a read. One is that to the very same question (`SwipeQuestion`: path, word before, composition, settings), when another finger ends the swipe where the last read found it. The other is the last one for a finger that has rested since where that read found it: who looks at the strip before they lift gets the word it highlights. A read of the whole path would weigh the rest as well, and where the two differ the strip is right more often.
- **The strip's own words** stay underneath as they are. A refresh that is under way when the swipe begins does not mix with the swipe's words, and after a swipe that writes nothing (the system took the finger, Backspace dropped it, the finger shapes the keys, the keyboard goes away) the strip is at once what it was. After one that writes a word, the swipe's words stay until the strip has its own for it, for 0.25 s at most (`SwipeReader.stripChanged(isEmpty:)`), so no older ones flash up in between.

On recorded English swipes (How We Swipe, 607) that is 7.6 reads a second. The word shown last is the one the lift writes in 94 of 100, and the first word changes three times on the way. On the Tâi-lô swipes put together from English ones it is 91 of 100.

## Writing the word

- **Taigi.** The word goes into the pre-edit as one event, in the case Shift or Caps Lock asks for, and stays a word of its own (`ComposingManager.appendSwipedWord`): a space parts it from the text in front of it, and from the next letter tapped behind it, which begins the next word. The engine reads the words as they were swiped (`behavioral-invariants.md` §67), so with Space Picks First Candidate on, one Space writes the whole sentence (`gua beh tsiah png` → 我欲食飯). A tone digit behind the word belongs to it, and so does the nasal mark typed with one key (`ⁿ`, by a long press on `n`, or the `nn` key); a hyphen joins it to the next one.
- **What else a Taigi swipe may mean** goes to the engine with the request for candidates, each reading as the whole text it would make (`SwipedTail`, `FetchAtPos.alternative_raws`, §68). Their likeliest words stand among those of the swiped one in the strip, and a tap on one writes it with the text it reads (`CommitContinuous.pending_raw`, §69). They are offered while the swiped word ends the text, also once a Backspace has taken back what came behind it. A tap on a cell of theirs drawn before the last key writes nothing.
- **An English word among Taigi** goes into the pre-edit like a Taigi one, with the other readings of both languages among the candidates. It is no part of a Taigi sentence: the next word, swiped or typed, picks it first, and where it is the next word, what waits in front of it is picked as Space would (`ActionHandler.beginWord`, ios-english-typing.md § English words in Taigi).
- **English.** The word is written to the document under the keyboard's case, with a space before it when it would run into the text there (which ends a typed word as Space does, ios-english-typing.md § What Space writes), and the keyboard's own space after it as after an English pick. The strip shows the word kept, the other readings, and in the cells left the words that may come next; a tap on another word replaces the swiped one.
- **Backspace** right after a swipe takes the whole swipe back (`SwipedText`, `ActionHandler.takeBackSwipedText`): in English the word with the spaces the swipe wrote, in Taigi the word with the space in front of it. The mark is event-scoped like the auto-space arm, and is checked against the text at the Backspace, so after any other key or a moved caret Backspace deletes one character as always; in the pre-edit the first letter of a word takes the space in front of it along (`ComposingManager.deleteBackward`).

## Both thumbs

On the split keyboard and the fan (ios-ergonomic-layouts.md) each thumb has the letters of its own half, and both may write one word: `something` is `s` `e` `t` `g` for the left thumb and `o` `m` `h` `i` `n` for the right one. Either may tap its letter (`h` of `hat`) or come down more than once (`from`: `f` `r`, then `o` `m`), and a letter of the middle that both halves have (`g`, `v`) may be drawn by either. One finger may still draw a whole word, over the gap and back.

Whether two thumbs draw one word or one each, no clock tells: the second thumb comes as soon either way. Two questions are kept apart.

- **Which touches may be one word** is for `SwipeTouches`. A finger goes on with the word when it comes down on a letter of the half that no finger is on, while the other one is on the keyboard or not more than 0.25 s after it has lifted (`longestPause`), 8 touches at most. Not with a finger that has gone over to the other half, which draws its word alone, and not with one that has been on its key for 0.5 s, which waits for its callout.
- **Whether they are one** is for the engine, which reads them both ways and answers with the words they wrote (`../engine/touch.md` § Both thumbs). It is one word only where that is likelier than what each finger drew by itself. With English Words in Taigi on, either word may be of either language.

**Nothing waits.** No swipe is held back for a thumb that may still come: its word is written as soon as no finger draws any more, and a tap's letter as ever. That text stands. If the other thumb then goes on with it, the engine is asked about all touches, and the longer word takes the place of what stands. So the word of a thumb that lifts early is there for a moment (`no`, then `now`), and so is a letter whose key was overtaken by the other thumb before its finger had moved.

- What stands gives way only while it is the last thing before the caret and begins a word. Otherwise every touch is read by itself, as one finger's.
- The longer word keeps what the first one began with: the case of its first letter, the space in front of it and the words taken back there. The one that gave way is not learned.
- A thumb that lifts while the other one is still drawing has the words written that are over for certain: those before the last one.
- A letter that is tapped while the other thumb draws types nothing by itself: it is read with the swipe.
- Taps alone are no word. Two thumbs that tap fast type letter by letter, as on any keyboard.

**The end of the turn.** On a keyboard in two halves a word is written at the end of the turn of the main thread in which a finger lifted. When the main thread is late, several touches arrive in one turn; then they are read together. It also keeps every deletion out of the turn that wrote the text: a host may get a deletion ahead of an insertion of the same turn (`HostTextWriter`), so a letter typed in this turn is taken back in the next one, and the word that takes its place is written in the one after that.

The strip shows the last of the words that a lift would write now, whichever thumb moves, taps or lifts; the other readings of a written word stand there as for one finger. iOS reports nothing of a thumb that rests, so the engine is told that it is down until the newest time of the other one: else the rest would count as time without a finger. Backspace right behind the word takes all of it back, the tapped letters too. Backspace while a thumb draws drops what is drawn; a letter that stands already stays.

Haptics, callouts and trails are those of one finger: a finger that swipes has no callout and no key preview, and each half has its own trail.

Tests: `SwipeTouchesTests` has the decisions, with a clock of its own; `BothThumbsTests` goes from the touches to the text, in both orders in which the recogniser and KeyboardKit may hear of a finger, and with a main thread that is late; `ErgonomicKeyboardOnScreenTests` and `KeyboardRealTouchTests` do it on the real keyboard.

## Bundled data

All in `ios/Sources/TaigiKeyboard/Input/SwipeTyping/`, a synchronized group of the app and the keyboard target, so the files are bundled with no project edit. Formats: `../engine/touch.md`.

| File | From | Committed |
| --- | --- | --- |
| `swipe_network.kvsw` | KeyVox's swipe encoder, tuned further for Taigi (MIT, `THIRD_PARTY_LICENSES.md`) | yes, with its licence beside it |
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

A word in no list can be swiped once the user has taught it the keyboard (`ios-english-typing.md` § Learning).

To add a word, or to have one win over another, edit `english_vocabulary.txt`; a word with a British spelling also goes into `english_spellings.txt`; to have it win after certain words only, `english_pairs_by_hand.txt`; never a count in the script or the source.

## Known limits

- There are no recorded Taigi swipes: how well Taigi is read is measured on swipes put together from English ones (`../engine/touch.md` § Measured).
- A letter tapped behind a swiped Taigi word begins the next word, as in English, also where it would complete the syllable: `h` behind `tsia` gives `tsia h`, not `tsiah`, and two taps on `n` behind `sia` give `sia nn`, not the nasal `siann` (`siaⁿ`), whatever Double-tap nn → ⁿ says. The other readings in the strip and a Backspace for the whole word are the way there, and for the nasal mark a long press on `n`.
- A swiped Taigi word that a pick settled and a Backspace brought back comes without its other readings.
- The strip's last look at a swipe may be an eighth of a second old when a finger lifts on its way, so the word written can be another one than the strip had highlighted (the shares above).
- Both thumbs: there are no recorded swipes of two thumbs, and how they do is measured on ones put together (`../engine/touch.md` § Measured).
  - `form` and `from` are the same two swipes: the order of time tells them apart, or else the commoner one is written and the other one stands in the strip.
  - Who takes more than 0.25 s from one thumb's lift to the other's next touch gets two words. Backspace takes back the last one only.
  - A stroke between two neighbouring keys right behind a tapped letter counts as a tap when it is drawn as fast as one types, some 0.07 s a letter (`her`, `sui`).
  - Where a letter is taken back just before the word is written, and the host has not reported that by then, the word may get a second space in front of it.
  - A word that begins with a tap and follows a typed word directly is not one of both thumbs, since its letter is part of that word. After a Space it is.
- iOS only. Android can send the same requests.
