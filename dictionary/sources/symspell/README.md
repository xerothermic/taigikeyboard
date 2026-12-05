# symspell — SymSpell English bigram dictionary

English reference data, not a Taiwanese dictionary source: it sits outside the
`official/` / `community/` / `supplementary/` categories and has no
`config.yaml`, so `./run.sh` and `./build.sh` never read it, and nothing from it
goes into `dictionary.bin`, `dictionary.fst`, `association.bin` or
`syllables.fst`.

`data/raw/frequency_bigramdictionary_en_243_342.txt` is the upstream file,
byte for byte: one `word1 word2 count` line per English word pair (243,342
pairs, lower case, split at apostrophes). It is the source of the iOS
keyboard's English next-word suggestions: `ios/tools/build_swipe_lexicons.py`
(`make ios-lexicons`) cuts the likeliest next words of its English word list
out of it at build time, after checking its SHA-256.

- **Upstream**: <https://github.com/wolfgarbe/SymSpell>, file
  `SymSpell/frequency_bigramdictionary_en_243_342.txt` on `master`
  (<https://raw.githubusercontent.com/wolfgarbe/SymSpell/master/SymSpell/frequency_bigramdictionary_en_243_342.txt>)
- **Captured**: 2026-12-05; 5,137,213 bytes; SHA-256
  `fd892a160184101dd7ae807ac5a302d01fcea1c47304181a8ed7ed9c94545bcd`
- **Licence**: MIT, Copyright (c) 2018 Wolf Garbe. The licence text is
  `LICENSE` beside this file, copied from the upstream repository.

The unigram list from the same project (`frequency_dictionary_en_82_765.txt`)
is already in the repository, filtered, as Android's
`android/app/src/main/assets/english_freq.txt`
(`android/tools/build_english_freq.py`).

To refresh: download the file again and compare its SHA-256; when it changed,
update the values above together with `BIGRAMS_SHA256` in that script.
