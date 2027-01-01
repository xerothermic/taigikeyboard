# symspell — SymSpell English word and word-pair lists

English reference data, not a Taiwanese dictionary source: it sits outside the
`official/` / `community/` / `supplementary/` categories and has no
`config.yaml`, so `./run.sh` and `./build.sh` never read it, and nothing from it
goes into `dictionary.bin`, `dictionary.fst`, `association.bin` or
`syllables.fst`.

`data/raw/` holds two upstream files, byte for byte, both in lower case and
counted on text split at apostrophes:

- `frequency_dictionary_en_82_765.txt`: one `word count` line per English word,
  most frequent first. 82,834 lines: the last 67 are words added by hand
  (contractions, `hi`, `covid`), all with the count 300000, which is no count.
- `frequency_bigramdictionary_en_243_342.txt`: one `word1 word2 count` line per
  pair of English words, 242,342 lines (the number in its name is not theirs).

`ios/tools/build_swipe_lexicons.py` (`make ios-lexicons`) makes the iOS
keyboard's English word data out of them at build time, after checking their
SHA-256: the words its engine reads swipes and taps with, the corrections and
the next-word suggestions. What the word list lacks or counts badly for a phone
is corrected in `ios/tools/english_vocabulary.txt`, never here.

- **Upstream**: <https://github.com/wolfgarbe/SymSpell>, folder `SymSpell/` on
  `master`
  (<https://raw.githubusercontent.com/wolfgarbe/SymSpell/master/SymSpell/frequency_dictionary_en_82_765.txt>,
  <https://raw.githubusercontent.com/wolfgarbe/SymSpell/master/SymSpell/frequency_bigramdictionary_en_243_342.txt>)
- **Captured**: the words 2027-01-01, 1,332,881 bytes, SHA-256
  `c604e1121e398ae7c7fbf777f11e0a0f2fa66eda932cb9fba1321466cf3acd7b`; the pairs
  2026-12-05, 5,137,213 bytes, SHA-256
  `fd892a160184101dd7ae807ac5a302d01fcea1c47304181a8ed7ed9c94545bcd`
- **Licence**: MIT, Copyright (c) 2018 Wolf Garbe. The licence text is
  `LICENSE` beside this file, copied from the upstream repository.

Android's `android/app/src/main/assets/english_freq.txt` is the head of the same
word list, 30,000 words, made by `android/tools/build_english_freq.py`.

To refresh: download a file again and compare its SHA-256; when it changed,
update the values above together with `ENGLISH_SHA256` or `BIGRAMS_SHA256` in
`build_swipe_lexicons.py`.
