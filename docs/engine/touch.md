# Typing by touch: swipes

> **Type**: Feature
> **Keywords**: `swipe typing`, `touch crate`, `ReadSwipe`, `PrepareTouch`, `CTC`, `swipe_network.kvsw`
> **Related**: rust-core-proto.md §4, ../architecture/ios-swipe-typing.md (the iOS side), ../architecture/bigram-lm-roadmap.md D6, binary-format.md
> **Status**: Active. iOS is the only caller; the request is platform-neutral.

---

## Summary

- A finger drawn across the letter keys writes a word. `engine/touch` reads the path and answers the words it may mean, each with a probability.
- A small neural network says for each stretch of the path which key was meant; an exact search finds the words that spell it; the words' keys, frequency and the word before rank them. The network knows key positions, not letters or words, so one network serves English, TL, POJ and every layout.
- Everything runs on the device. No path is stored or sent, and the network does not learn from the user.

## Request

`TouchRequest` ([`touch.proto`](../../engine/protos/proto/touch.proto), payload tag 16); the language is `AppConfig.input_mode`. TPS has no swipes (`FAIL_INVARIANT`).

| Op | What it does |
|---|---|
| `PrepareTouch` | Names the data files and loads what the input mode needs and is not loaded yet. Idempotent; sent off the main thread before the first swipe, and again when the input mode, the dictionary switches or the dictionary change |
| `ReadSwipe` | Keys as laid out, samples with time, and for English the word before the cursor → `SwipeReadings`, likeliest first. A reading is a word as written (English) or the letters of a toneless reading (`taiuan`, TL / POJ) |

Each loaded part sits behind its own lock (`touch::EngineHandle`): a swipe that comes while the background still loads waits for it and never starts a second load.

Memory, counted in allocated bytes: 6 MB with one mode's words (3 MB of it the network), 8 MB once English and one Taigi romanization have both been used, and 7 MB more while the words of a mode are made. An iOS keyboard is stopped at about 64 MB, so readings are handed over one at a time and never stand in a list (`vocabulary::Builder`, `lexicon::for_each_reading`).

## Reading a path

1. **Keys and points** (`keyboard.rs`, `geometry.rs`) — distances are in key widths, so nothing depends on the size of the keyboard. `o͘` is a key of its own where a POJ layout has it.
2. **Network** (`network.rs`) — 64 points, spaced evenly *in time*, in the unit box around the letter keys → for each of 32 frames the probability of every key, or of no new key. Slowing down is what tells a key meant from a key passed, so the samples' times matter. 760,000 weights, 1.5 MB in half precision, 3–4 ms on one core of a server.
3. **Search** (`search.rs`, `vocabulary.rs`) — the words of the vocabulary with the highest probability under the network's output (connectionist temporal classification), less 0.8 times the word's −ln p. Words are kept in an in-memory `fst::Map` by their keys, doubled letters once, each branch with its cheapest word; depth first with that bound, so the 60 best words are exact, not a beam's guess.
4. **Alignment** (`alignment.rs`) — for each of the 60, how close the path passes its keys in order, how straight it heads for the next one, and how far it begins and ends from the first and the last key.
5. **Rank** (`swipe.rs`) — a weighted sum of the above, the word's −ln p, and what the word before adds to its ln p. The weights come from softmax regression, so the scores are on the scale of natural logarithms and the softmax over the 60 is a probability. A word just taken back is 3 nats worse.

## Words

| Mode | Words | Word before |
|---|---|---|
| English | `english_words.txt` (82,000 words of SymSpell's list with capitals and contractions; `text<TAB>count`) | `ReadSwipe.previous_word`, by `english_bigrams.bin` |
| TL / POJ | `lexicon::for_each_reading`: every toneless reading of the words a sentence may use under the user's dictionary switches (the switched-on dictionaries and `SENTENCE_SOURCES`), and every syllable | `composing::Engine::preceding`: the last pending word, else the last nailed or committed one; `lexicon::gains_after` by the walker's bigram |

A reading's probability is that of all its words together. An open previous reading counts as the words it may be, by their share. A hyphen at the end of the pending text means the swipe goes on with that word: no word before.

`english_bigrams.bin` — little-endian: `TKBG`, version `1` u32, count u32, `count` ascending u32 keys, `count` i16 gains in thousandths of a nat. A pair's key is FNV-1a-32 of `previous next` in lower case; the key of `previous ` holds the gain of every word never seen after it. `ios/tools/build_swipe_lexicons.py` writes both English files.

## The network

`swipe_network.kvsw` is the swipe encoder of KeyVox (MIT, `THIRD_PARTY_LICENSES.md`), trained by its author on the swipes people recorded at swipe.futo.org (MIT). `network.rs` is this project's own forward pass; `touch/tests/fixtures/network_reference.txt` holds what a second implementation (numpy) makes of three drawn paths.

File: `KVSW`, version `1` u32, the network's shape (u32 count, then points, width, expansion, kernel, head, waves, blocks and each block's dilation), the tensors' names and shapes, then their values as half-precision numbers in the same order; little-endian.

## Measured

Share of recorded English swipes whose word comes first / among the first four, decoded word by word with the word before where the recording has one (held out: none of these people's swipes set the weights):

| Swipes | This decoder | Template matching (`SwipeDecoder`, until 2027-01) |
|---|---|---|
| How We Swipe, sentences people typed, 3,642 | 93.6 / 96.8 % | 80.4 / 89.3 % |
| How We Swipe, random sample of its words, 10,000 | 82.8 / 88.5 % | 70.8 / 80.1 % |
| FUTO, 966 swipes of words in the list | 91.1 / 93.8 % | 73.5 / 81.7 % |

Seven in a hundred of the random sample's words are not in the list (company names, mostly) and cannot be found.

There are no recordings of Taigi swipes. On swipes put together from pieces of the English recordings the right reading comes first for 91.6 % (TL) and 92.2 % (POJ), and is among the first four for 99 %; template matching has 72 and 73 %. Real Taigi swipes will do worse than these.
