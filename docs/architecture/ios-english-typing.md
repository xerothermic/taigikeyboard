# iOS English typing — design

> **Type**: Reference
> **Keywords**: `English`, `auto-correction`, `word completion`, `EnglishAutocompleteService`, `EnglishStrip`, `EnglishWordEdit`, `TypedTouches`, `Space`, `learned words`, `FinishedWord`, `PendingLetters`
> **Status**: Active. The strip always; what the keyboard writes unasked is off by default (Settings: Auto-Correction (English), Space Picks First Candidate), and so are English words while typing Taigi (English Words in Taigi) and Taigi read by its key presses (Auto-Correction (Taigi)).
> **Related**: ../engine/touch.md (how typed letters are read), ios-swipe-typing.md, ../contributing/cross-platform-alignment.md §3 (iOS only, Android to follow)

---

## Summary

- A word need neither be hit exactly nor spelled out: `teh` + Space writes `the`, `tomor` + Space writes `tomorrow`.
- Which word it is the engine says, from where the fingers came down, the word before and how common each word is (`taps.rs`). iOS notes the touches, shows the readings, and writes.
- The strip shows beforehand what Space will write, highlighted, and the letters as typed in quotes beside it. Nothing is written that was not shown, and one tap or one Backspace undoes it.
- A word nobody knows the keyboard learns from the user, and then treats like a listed one.
- In the Taigi input modes an English word can be typed or swiped among the Taigi ones, if the user turns that on (§ English words in Taigi).

## Touches

`TypedTouches` (`ios/Sources/TaigiKeyboard/Input/`) brings a finger and its letter together: the finger comes down on a key (`KeyTouchRecognizer`, ios-swipe-typing.md § Capture), and the key types when it lifts or when the next finger comes down. `HostTextWriter` tells it every character the keyboard writes and deletes, so it can go back from the caret letter by letter. For a capital that a finger slid to from Shift the touch is where it lifted. For text it did not see written it knows no touch, and the engine then counts the letter as hit anywhere in its key.

The touches are kept in memory for the last 64 characters and never stored. Nothing is noted in TPS unless swipe typing is on, nor in Taigi unless that or English Words in Taigi is.

## The strip

`EnglishStrip.cells` is pure and decides the order, `EnglishAutocompleteService` asks the engine, `EnglishCandidateRow` draws three columns of equal width.

| State | Cells |
| --- | --- |
| Space would write another word | the letters as typed, in quotes · that word, highlighted · the next likely one |
| Space leaves the letters | the other words they may be or become; no highlight |
| Right after the keyboard replaced a word | the typed letters, in quotes · the words likely to come next |
| After a finished word that is none | the words it may have been |
| After any other finished word | the words likely to come next (setting: English Next-Word Suggestions) |
| While a swipe is under way | the word a lift would write, highlighted · two others it may mean (ios-swipe-typing.md § The strip while the finger is on its way) |
| Right after a swipe | the swiped word, highlighted · the other words of the swipe |

Apple's guideline for a set of choices: "If you want to highlight the preferred or most likely option in a set," use a more prominent style for it ([HIG, Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)). On what a suggestion bar shows: `Guideline silent: searched Virtual keyboards, Entering data, Buttons`.

## What Space writes

`ActionHandler.allowedEnglishEdits(atEndOf:)` says what may be written unasked, each by its own setting: **corrections** (Auto-Correction (English)) and **completions** (Space Picks First Candidate, as Space writes the first Hanji in Taigi). Neither

- in a field that turned auto-correction off, or that takes an address or a number;
- inside a word, with text selected, or in an address, a path or a tag (`EnglishWordEdit.wordFinishedBySpace`);
- for a word that no key has just typed: the caret was moved there, or a pick or a swipe wrote it;
- for a word the user wanted as it is, until the keyboard is closed.

`substituteEnglishWord(before:)` then writes it, for everything that ends a word:

| What ends the word | Corrects | Finishes |
| --- | --- | --- |
| Space, a mark, an emoji or a symbol, the space a swipe writes in front of its word | yes | yes |
| Return | yes | no: it may send the message, which should have no word nobody typed |
| `-` `'` `@` `/` `_` `#`, an opening bracket, a digit | no | no |
| A mark in the field of a web search | no | no |

Only the letters that differ are deleted and written anew. A lone `i` is a word in front of a full stop too (`so do I.`); a letter typed right behind that full stop puts it back (`i.e.`, `takeBackEnglishLetter(before:)`). A text replacement of the system's settings (`omw`) is written as it reads there, as a correction.

**Taking it back.** Backspace right after it brings the letters back: a word finished too soon without the space, to type on from; a corrected one with its space. A tap on the quoted letters keeps the space in both cases. After Return nothing is taken back, for the text may be gone.

## Words the list does not have

The engine's list has 86,000 words. A word that it lacks is left alone when the user's contacts have it (`EnglishUserLexicon`, which also tells the engine the names, so that they are read and finished too), when the system's spelling checker passes it (three letters and more), or when the user taught it the keyboard.

### Learning

A word that none of them has the keyboard learns from the user. From then on it is read, offered, finished, swiped and left alone like a listed one. Which words are taken, after how many uses, how they are written and how likely they are is the engine's to say (../engine/touch.md § Words the user teaches the keyboard). `ActionHandler+EnglishLearning` tells it which words the user finished and how each came to stand there (`RustEngineBridge.FinishedWord`):

| How it came to stand there | Told as | Counts |
| --- | --- | --- |
| Keys typed it from its first letter to its last | typed | when the next event leaves it standing |
| A tap on the letters in quotes, before or after Space | chosen | at once |
| Backspace right behind a word finished too soon brought the letters back, and they end there | chosen | when the next event leaves it standing |
| Backspace right behind a correction brought the letters back: meant, or one Backspace too many for the space | taken back | when the next event leaves it standing |
| A correction, a finished word, a pick, a swipe or another word of the swipe | written: it was used, no more | when the next event leaves it standing |

- Shift and 123 write nothing and leave the question to the next event. Leaving the field or closing the keyboard leaves the word standing. A Backspace, a pick over the word, a selection or a caret moved back into it drops it.
- Nothing is told from a field that takes no auto-correction or wants capitals throughout, from one for a name, a password or a code to sign in with (`allowsAutocorrection`, which keeps such a field from being corrected too), from an address (`EnglishWordEdit.wordFinishedBySpace`; also where a letter follows the mark at once, `example.com`), or of a word that stood in the text before, in whole or in part. Nor in Taigi or TPS.
- With the word go where the fingers came down, the word before it, how the contacts or the system write it (`EnglishAutocompleteService.knownSpelling(atEndOf:)`) and whether its place gives a word a capital anyway. All of it is read when the word ends, so the next key cannot change it. The engine works on it off the main thread (`TouchReadingData.learn`).
- The words are in a user-data store of the engine, which the keyboard opens only with Full Access: without it nothing is learned.
- The app lists them (Dictionary, Learning Records, English Words). One deleted there is a stranger again to the keyboard the next time it appears.

## English words in Taigi

English Words in Taigi (Settings, off by default, without effect in TPS): in TL and POJ the letters being composed, or a swipe, may be an English word. Which word, and its place among the candidates, the engine decides (../engine/touch.md § English among Taigi); what holds of the outcome is behavioral-invariants.md §70. iOS says where the fingers came down and which English word stands before, and writes the pick.

- **Asking.** `PendingLetters` follows the letters of the composition through `TypedTouches`, and knows the English word the last commit wrote, for as long as it stands right before the caret with nothing but spaces behind it. Both go with the fetch (`RustEngineBridge.PendingWord`), and with them whether a word may be mended (Auto-Correction (English), and a field that takes corrections). Behind a swipe go its readings.
- **The cell** is one word under every Candidate Display (`CandidateCellScript.english`), in the candidate bar as in the full grid.

| The user does | The keyboard writes |
| --- | --- |
| Space, where an English word comes first | the word and that space, with Space Picks First Candidate on or off |
| A mark there | the word and the mark right behind it |
| `'` or `’` behind letters that are an English word, or begin one (`don't`, `o'clock`) | nothing yet: the apostrophe goes on with the word |
| A tap on the cell | the word, and behind it a space where the text or the line ends; the next Space takes that one up, a closing mark takes its place |
| Return | the letters as typed |
| Backspace after any of these | takes one character away, as after every pick in Taigi |
| A swipe that means an English word | the word is being composed: Backspace takes it out again, and what is typed or swiped next begins another one and picks it first |

- **In a field for an address**, and in front of `@`, nothing is picked and the letters stay. No English word is picked in a field that takes no correction, or is for a name or a word to sign in with.
- **Right behind a letter** no English word is picked either: `check`, Space, Backspace, `ed` is `checked`. Behind what Backspace left of the English word written last nothing is, so a last letter can be put right (`PendingLetters.Front`).
- **What the keyboard learns**: nothing. An English word typed here is no Taigi word and teaches no next word, and the learning of English words (§ Learning) is for the English input mode.
- **Keys**: a layout without Q, W, X and Z, as PhahTaigi's, types no word with one of them (`wifi`, `show`, `new`): one in nine of the English words mixed into Taigi. Swiped they are all the same: a mark in the place of a QWERTY letter, in front of the next letter of its row (`?` in front of `e` is `w`), counts for that letter (`SwipeTypingKeys.letters(missingFrom:marks:)`). A tap there types the mark. The QWERTY layout has them all.

## Auto-Correction (Taigi)

Auto-Correction (Taigi) (Settings, off by default, without effect in TPS): in TL and POJ a key hit beside the one meant is read as the one meant. Which spelling that is, and whether it is likely enough to lead, the engine decides (../engine/touch.md § Taigi typed key by key); what holds of the outcome is behavioral-invariants.md §71. It has a switch of its own: whoever wants English corrected may well type Taigi names that no dictionary has.

- **Asking.** The touches go with the fetch as they do for English words in Taigi, by the same `RustEngineBridge.PendingWord`, and with them whether Taigi may be corrected: the switch, in a field that takes corrections (`allowsAutocorrection`). The letter keys then report where they are, and the engine loads the Taigi words without swipe typing too (`KeyTouchSurface.isNeeded`, `TouchReadingData.load`).
- **The letters stay as typed** in the text field until a word is written. A candidate that reads another spelling carries it (`pendingRaw`), and writes nothing once the letters have changed.

| The user does, over `raigi` for `taigi` | The keyboard writes |
| --- | --- |
| Space or a mark, with Space Picks First Candidate on | the first candidate, 台語 |
| Space or a mark, with it off | the letters as they were meant, `taigi` |
| A mark in the field of a web search, or `@` | the letters as typed: they may be part of an address |
| A tap on a candidate | that word; what it leaves over goes on being composed |
| Return | the letters as typed, `raigi` |
| A swipe behind the letters | `taigi` and the swiped word behind it, both still being composed |

## Known limits

- The word before the caret is read from the host's text. A host that reports it late (three characters at most are noticed) gets no correction for that word.
- Help stops at a hyphen: in `well-knwon` nothing is read.
- No word is shown in grey behind the caret as on the system keyboard. A keyboard extension can only mark text, which a host may send as if it had been typed.
- What cannot be learned is kept as typed only until the keyboard closes: a listed word (`its` where `it's` would stand) or one with a digit.
- A word that only the system's spelling checker knows is left alone, but not learned: nothing offers it and no swipe finds it.
- A word that Space leaves as typed although the reader thinks another one likelier than not (`yaas` beside `yass`) is not learned, and the strip has no cell to tap to teach it.
- The last word of a message counts only when a key ends it. A Send button of the app tells the keyboard nothing.
- Taigi put right with Space Picks First Candidate off: of a word that is not finished yet (`kinggiamr`, 經驗 with a letter behind it) the slip stays where the first candidate takes only the letters in front of it (`takeUpLeadingSpelling`).
- English words in Taigi: no next words follow a pick, and when the word right before the caret is deleted, the one in front of it is not known for an English one. In single quotes a word that is both (`'in'`) goes on with the closing one. In POJ the letters being composed show its spelling until they are picked (`go͘gle`).
