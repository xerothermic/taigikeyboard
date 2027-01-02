# iOS English typing — design

> **Type**: Reference
> **Keywords**: `English`, `auto-correction`, `word completion`, `EnglishAutocompleteService`, `EnglishStrip`, `EnglishWordEdit`, `TypedTouches`, `Space`
> **Status**: Active. The strip always; what the keyboard writes unasked is off by default (Settings: Auto-Correction (English), Space Picks First Candidate).
> **Related**: ../engine/touch.md (how typed letters are read), ios-swipe-typing.md, ../contributing/cross-platform-alignment.md §3 (iOS only, Android to follow)

---

## Summary

- A word need neither be hit exactly nor spelled out: `teh` + Space writes `the`, `tomor` + Space writes `tomorrow`.
- Which word it is the engine says, from where the fingers came down, the word before and how common each word is (`taps.rs`). iOS notes the touches, shows the readings, and writes.
- The strip shows beforehand what Space will write, highlighted, and the letters as typed in quotes beside it. Nothing is written that was not shown, and one tap or one Backspace undoes it.

## Touches

`TypedTouches` (`ios/Sources/TaigiKeyboard/Input/`) brings a finger and its letter together: the finger comes down on a key (`KeyTouchRecognizer`, ios-swipe-typing.md § Capture), and the key types when it lifts or when the next finger comes down. `HostTextWriter` tells it every character the keyboard writes and deletes, so it can go back from the caret letter by letter. For text it did not see written it knows no touch, nor for a capital that a finger slid to from Shift, and the engine then counts the letter as hit anywhere in its key.

The touches are kept in memory for the last 64 characters and never stored. Nothing is noted in Taigi or TPS unless swipe typing is on.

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

The engine's list has 86,000 words. A word that it lacks is left alone when the user's contacts have it (`EnglishUserLexicon`, which also tells the engine the names, so that they are read and finished too) or when the system's spelling checker passes it (three letters and more).

## Known limits

- The word before the caret is read from the host's text. A host that reports it late (three characters at most are noticed) gets no correction for that word.
- Help stops at a hyphen: in `well-knwon` nothing is read.
- No word is shown in grey behind the caret as on the system keyboard. A keyboard extension can only mark text, which a host may send as if it had been typed.
- Whatever the user kept or took back is forgotten when the keyboard closes.
