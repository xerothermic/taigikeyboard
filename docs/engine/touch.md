# Typing by touch: swipes and key presses

> **Type**: Feature
> **Keywords**: `swipe typing`, `auto-correction`, `learned words`, `touch crate`, `ReadSwipe`, `ReadTaps`, `LearnWord`, `PrepareTouch`, `PendingWord`, `CTC`, `noisy channel`, `swipe_network.kvsw`
> **Related**: rust-core-proto.md §4, ../architecture/ios-swipe-typing.md and ../architecture/ios-english-typing.md (the iOS side), ../architecture/bigram-lm-roadmap.md D6, binary-format.md
> **Status**: Active. iOS is the only caller; the request is platform-neutral. No platform sends `FetchAtPos.pending_word` yet.

---

## Summary

- A finger drawn across the letter keys writes a word. `engine/touch` reads the path and answers the words it may mean, each with a probability.
- A small neural network says for each stretch of the path which key was meant; an exact search finds the words that spell it; the words' keys, frequency and the word before rank them. The network knows key positions, not letters or words, so one network serves English, TL, POJ and every layout.
- English letter keys pressed one by one are read from where each finger came down (`taps.rs`): which word was meant, what Space should write in its place, and how an unfinished one goes on. No network here: a noisy channel over the same words and word pairs.
- Taigi letter keys pressed one by one are read the same way, several words without a space between them and the last one maybe unfinished (`run.rs`, `taigi.rs`). What they may have been meant to spell comes with the candidates of the letters as typed, and stands in for them where it is far likelier.
- An English word that no list has is learned from who types it (`learning.rs`), and read from then on like a listed one.
- Everything runs on the device. No path and no touch is stored or sent; of what is typed, only the words learned are kept.

## Request

`TouchRequest` ([`touch.proto`](../../engine/protos/proto/touch.proto), payload tag 16); the language is `AppConfig.input_mode`. TPS has no swipes, and only English reads key presses here (`FAIL_INVARIANT`): under TL / POJ they come with the fetch of the candidates (§ Taigi typed key by key).

| Op | What it does |
|---|---|
| `PrepareTouch` | Names the data files and loads what the input mode needs and is not loaded yet; in English the learned words are read from their file again, for what another process has changed. Idempotent; sent off the main thread before the first swipe or key press, and again when the input mode, the dictionary switches or the dictionary change |
| `ReadSwipe` | Keys as laid out, samples with time, and for English the word before the cursor → `SwipeReadings`, those worth showing, likeliest first. A reading is a word as written (English) or the letters of a toneless reading (`taiuan`, TL / POJ) |
| `ReadTaps` | An English word as it stands, where the finger came down for each of its characters, and the word before → `TapReadings`: what it may be (finished) or become (unfinished), what Space should write in its place (the rest of the word too with `may_finish`), and whether it is a word as it stands |
| `SetOwnWords` | The user's own English words (names of contacts), which swipes and key presses may mean too |
| `LearnWord` | An English word the user has finished and left standing, and how it came there: typed, chosen by the user as it was typed, typed and brought back after a correction, or written by the keyboard. § Words the user teaches the keyboard |

Each loaded part sits behind its own lock (`touch::EngineHandle`): a swipe that comes while the background still loads waits for it and never starts a second load. A read takes a reference to each part and holds none of these locks while it works, so two reads on two threads do not wait for each other: iOS has a swipe that is still being drawn read in the background, and the finished one on the main thread. Both are the same request, for a path need not be finished to be read.

Memory, counted in allocated bytes: 6 MB with one mode's words (3 MB of it the network), 8 MB once English and one Taigi romanization have both been used, and 7 MB more while the words of a mode are made. An iOS keyboard is stopped at about 64 MB, so readings are handed over one at a time and never stand in a list (`vocabulary::Builder`, `lexicon::for_each_reading`).

## Reading a path

1. **Keys and points** (`keyboard.rs`, `geometry.rs`) — distances are in key widths, so nothing depends on the size of the keyboard. `o͘` is a key of its own where a POJ layout has it.
2. **Network** (`network.rs`) — 64 points, spaced evenly *in time*, in the unit box around the letter keys → for each of 32 frames the probability of every key, or of no new key. Slowing down is what tells a key meant from a key passed, so the samples' times matter. A finger that stops, to look for a key or at the strip, would take points away from the rest of the word, so a stay within a quarter of a key that lasts longer than a fifth of the time the finger moves is cut down to that (`geometry::without_long_rests`). 760,000 weights, 1.5 MB in half precision, 3–4 ms on one core of a server.
3. **Search** (`search.rs`, `vocabulary.rs`) — the words of the vocabulary with the highest probability under the network's output (connectionist temporal classification), less 0.8 times the word's −ln p. Words are kept in an in-memory `fst::Map` by their keys, doubled letters once, each branch with its cheapest word; depth first with that bound, so the 60 best words are exact, not a beam's guess.
4. **Alignment** (`alignment.rs`) — for each of the 60, how close the path passes its keys in order, how straight it heads for the next one, and how far it begins and ends from the first and the last key.
5. **Rank** (`swipe.rs`) — a weighted sum of the above, the word's −ln p, and what the word before adds to its ln p. The weights come from softmax regression, so the scores are on the scale of natural logarithms and the softmax over the 60 is a probability. A word just taken back is 3 nats worse.
6. **Answer** (`swipe.rs`, `worth_showing`) — the likeliest reading, in English the second as well, the others of 1 % or more, and, however unlikely, the first one with an `h` more or less inside it (`tsi` and `tshi`, `then` and `ten`): the key lies on the way between many others, and the network can be far too sure of a finger that came past it. A second word nearly never meant would push a Hanji candidate aside in the Taigi strip.

One read takes about 4 ms on one core of a server, whether a quarter of the word is drawn or all of it, and 8 ms for the longest path the engine takes (1,200 samples).

## Reading key presses

`taps.rs` reads a typed word as one sent over a noisy line. The cost of a reading is −ln p:

- **Touches** — how likely the word comes out as these touches: a normal distribution around the middle of each key meant (spread 0.38 of its width, 0.24 of its height), plus the slips a hand makes, each with its own cost: a letter left out, doubled, halved, hit by mistake, two in the wrong order, another letter altogether. A letter with no known touch counts as hit anywhere in its key.
- **Word** — its −ln p, less what the word before adds (`english_bigrams.bin`).
- **The letters as typed** — a reading of their own, which costs what letters in that order cost as an English word nobody listed (a letter trigram of the word list), less when they begin with a capital inside a sentence, or when the platform's spelling checker knows the word (`known_as`). A letter three times in a row or more may be drawn out on purpose: `sooo` costs 7 nats more than `so`. In capitals among words that are not, they may be an abbreviation, in which any letter follows any: `HDR` costs 4 nats and ln 26 for each letter, so that it is no slip for `her`, while `TEH` is one for `the`.
- **Two words** — a space left out (`ofthe`), or hit as the letter above the space bar (`thisbis`). **A possessive** is read by its owner (`taiwna's`). **An `s` more** than a contact or a learned word has is no slip (`bobas` stays where only `boba` is known), nor is one less than a learned word has. The word list has both of its own words.

One exact branch-and-bound search of the word tree finds the words that cost least, those the touches may be all of and those they may be the beginning of; the softmax over them is a probability. Words that cost 7 nats more than the best one, and touches with more than about three slips, are not followed up.

`correction` is the likeliest reading when it is likely enough to be written unasked: 0.7 for letters that are no word, 0.95 for a word, drawn out or not. Words on the same keys count together there, since either of `its` and `it's` is better than `itd`. Never for what was written on purpose (digits, capitals inside it, a word in capitals, an apostrophe in front or behind, one letter again and again) and never for a single letter but `i`. Where every key is right and only the writing is in question, the readings on the same keys count alone: a capital (`monday`) is written at 0.7 of them, an apostrophe that makes another word of it (`its`, `were`) at 0.9. Which of those it is the word before tells, so `of its` and `think we're` both come out right. A learned word is never given up for another, however likely that one is; at most it gets its capitals (`hdr`, and `Hdr` at the start of a sentence, for `HDR`).

With `may_finish` a space also writes the rest of a word (`tomor` → `tomorrow`). To stop early costs 3 nats, and the word must come out at 0.6 among everything the letters may be, or may be the beginning of. A word as it stands is never gone on with (`he` stays), and letters that are likelier the beginning of a word than all of it are not corrected to another (`tomor` is no `tumor`).

Simulated typing (the word pairs of typed sentences, where fingers really come down on a phone, and slips at the rates above), words right after Space, of 100:

| | Typed right | With this reader | With the corrections before it (edit distance, until 2027-01) |
|---|---|---|---|
| Ordinary typing | 59 | 97 | 81 |
| Sloppy typing (spread × 1.3) | 43 | 94 | 70 |
| Common misspellings | 0 | 82 | 34 |

`may_finish` changes these by less than one in 100. A space as soon as it writes the right word saves 18 % of the letters of ordinary typing.

About 0.3 ms a word, 2–3 ms for letters that are no word, 30 ms at worst, on one core of a server.

## Taigi typed key by key

`FetchAtPos.pending_word` says how the pending tail was typed (`PendingWord`): `typed.typed` is the tail without the spaces at its two ends, and `keys`, `x` and `y` are the touches, one for each of its characters. With `corrects` and under TL / POJ the engine reads how else it may be spelled (`touch::taigi::spellings`) and lists those spellings as other readings of the tail (`../architecture/behavioral-invariants.md` §71); `ContinuousResponse.alternative_raws` names them, and a pick brings the one it reads as `CommitContinuous.pending_raw`. Without the field, without `corrects`, for touches of another text, and until `PrepareTouch` has loaded the words, the list is the one of the letters as typed: a fetch waits for nothing.

Costs are −ln p, and the slips of a hand cost what they do in § Reading key presses.

- **Parts** — a digit, a hyphen or a space stays where it is, and the letters on its two sides are read by themselves: no word goes across. Letters with a tone mark or another sign among them stay as they are, for nobody types those by mistake. So does a letter with no known touch (NaN), such as one a swipe has written: nothing is left out in front of it and it changes places with no other. Capitals come back as they were typed.
- **Reading** (`run.rs`) — where one word ends and the next begins is not known, so the search goes along the touches. After each of them it keeps the 200 best ways to read the touches so far that cost at most 10 nats more than the best one: where in the word tree the word begun stands, and the words before it, each at its own −ln p. A word may stop at the end of the letters for 3 nats.
- **The letters as typed** — a reading of their own. As Taigi they cost what the cheapest words cost that they are made of, 1 nat more where the last word is unfinished, 11 as the first letters of the syllables of a word (§46), and 6 and 2.5 for each letter at most: a name or an English word is not Taigi, but it was typed all the same.
- **What comes of it** — another spelling stands in for the letters where it costs 5 nats less, so is 150 times as likely. Whole-word spellings within 4 nats of the likeliest are offered: two, or one and the letters as typed where another spelling stands in.

The words are those a swipe can mean (`TaigiWords`, § Words), and those of one key, which no swipe writes. At most 64 letters are read.

Simulated typing (words by how often they are used, pairs and runs of five words of sentences, no tones and no hyphens, the whole tail written before a candidate is picked; where fingers come down and the rate of slips as above). Of 100, the word, the pair or the run meant is the first candidate / among the first three / among the first ten:

| | TL, letters as typed alone | TL, with the touches | POJ, with the touches |
|---|---|---|---|
| Keys hit in the middle: words | 80 / 92 / 96 | 80 / 91 / 96 | 80 / 91 / 96 |
| … pairs, runs | 80 / 81 / 81, 72 / 72 / 72 | 80 / 81 / 81, 72 / 72 / 72 | 80 / 81 / 81, 72 / 72 / 72 |
| Ordinary typing: words | 44 / 51 / 54 | 68 / 86 / 93 | 69 / 87 / 94 |
| … pairs, runs | 27 / 28 / 28, 5 / 5 / 5 | 64 / 75 / 76, 48 / 57 / 59 | 65 / 75 / 76, 52 / 60 / 62 |
| Sloppy typing (spread × 1.3): words | 30 / 35 / 38 | 62 / 83 / 91 | 63 / 84 / 92 |
| … pairs, runs | 14 / 14 / 14, 1 / 1 / 1 | 57 / 70 / 73, 35 / 46 / 46 | 58 / 70 / 73, 40 / 49 / 51 |
| Narrow keys (24 pt across, 40 pt down): words | 19 / 22 / 24 | 56 / 79 / 87 | 57 / 80 / 87 |
| … pairs, runs | 6 / 6 / 6, 0 / 0 / 0 | 48 / 62 / 65, 25 / 34 / 34 | 49 / 63 / 67, 29 / 39 / 40 |

While a word is still being typed, its Hanji is the first candidate after 19 of 100 key presses of ordinary typing instead of 14, and among the first three after 31 instead of 21.

With every key hit in its middle the first candidate changed for none of 2,000 words and their beginnings and of 1,000 pairs, and for 1 of 500 runs, in both romanizations; over the beginnings of pairs and runs (12,000) for 3 in TL and 2 in POJ. No first candidate that was right was lost. Of 344 English words of chats typed like that under TL another spelling stands in for 41, mostly three or four letters long. None of 870 abbreviations lost its first candidate.

Reading takes 0.15 ms for a word, 0.8 ms for 20 letters and 4 ms at worst, on one core of a server. The list takes longer, for another spelling has a list too:

| Mean (95 of 100 within), ms | Words | 17–24 letters | 25–32 letters |
|---|---|---|---|
| Letters as typed alone, every key right | 0.7 (1.2) | 2.2 (3.4) | 3.3 (4.9) |
| With the touches, every key right | 0.9 (1.4) | 4.1 (6.5) | 5.7 (9.3) |
| With the touches, ordinary typing | 1.1 (2.0) | 5.2 (8.8) | 7.7 (13.1) |

With a user's picks to rank by (1,000 of them) a list is made twice: 2.1, 6.9 and 10.2 ms for the letters as typed, and 2.8, 12.6 and 18.3 ms with the touches of ordinary typing; the longest texts, 40 letters, took up to 67 ms. The words of one key are all that is added to the memory of a swipe's words.

## Words

| Mode | Words | Word before |
|---|---|---|
| English | `english_words.txt` (86,000 words: SymSpell's list, with the words, capitals and counts of a phone; `text<TAB>count`), the user's own (`SetOwnWords`) and those they have taught the keyboard (`LearnWord`) | `previous_word` of the request, by `english_bigrams.bin`. The pairs hold no contraction; one leads on like its last word (`don't` like `not`) and stands where its verb does (`don't`: `do`) or, if it begins a clause, where `they` does (`it's`: not after `of`) |
| TL / POJ | `lexicon::for_each_reading`: every toneless reading of the words a sentence may use under the user's dictionary switches (the switched-on dictionaries and `SENTENCE_SOURCES`), and every syllable | `composing::Engine::preceding`: the last pending word, else the last nailed or committed one; `lexicon::gains_after` by the walker's bigram |

A reading's probability is that of all its words together. An open previous reading counts as the words it may be, by their share. A hyphen at the end of the pending text means the swipe goes on with that word: no word before.

`english_bigrams.bin` — little-endian: `TKBG`, version `1` u32, count u32, `count` ascending u32 keys, `count` i16 gains in thousandths of a nat. A pair's key is FNV-1a-32 of `previous next` in lower case; the key of `previous ` holds the gain of every word never seen after it. `ios/tools/build_swipe_lexicons.py` writes both English files (`../architecture/ios-swipe-typing.md` § English word data).

## Words the user teaches the keyboard

Slang, a product, a friend's nickname: a word in no list costs a lot as typed, is offered by nobody and cannot be swiped. The platform says of every English word how it was finished (`LearnWord`); the rest is the engine's.

- **Which words** (`touch/src/learning.rs`) — those that the word list, the contacts and the platform's spelling checker do not have. Only what the reader could find again: letters alone, on two keys or more, none three times in a row (so no `mp3`, no `sooo`, nothing with a hyphen). Quotes around it and an `'s` behind it are no part of it; an accent is, over the plain key of its letter.
- **No slips** — a word that was merely typed teaches nothing when the reader thinks another one 50 % likely for its touches. What the user chose needs no such test, nor what they brought back after a correction. Another name is no slip either: letters that begin with a capital inside a sentence and are more than about one slip away from a name that only the user has (`Jiahui` beside `Jiahao`). The same rule keeps that name from being written over them.
- **When** (`userdata/src/learned_english.rs`) — at once when they chose it, else the second time it was typed or brought back: the Backspace behind a correction may have been for the space. What was typed once waits in a table of its own (`seen_english`, 500 words, 30 days). 2,000 words are kept; the one unused for longest goes first.
- **How it is written** — as they wrote it last. A capital in a place that has one anyway (`capital_is_given`) says nothing, nor do capitals among other words in capitals; capitals throughout do not replace a spelling with small letters unless they were chosen, nor do two capitals before small letters (`KWame`), which are mostly a Shift held for too long. A word learned in small letters is written with the capital of a contact who has the same name.
- **How likely it is** (`english::learned_words`) — its uses among 100,000 words typed, half of that after 30 days without one, a third after 60, and never likelier than `people`, one word in 1,100.

The words are in `learned_english.db`, which only a platform that reads English key presses has (`OpenUserData.learns_english`: iOS), beside the other user-data stores (`../architecture/user-data-engine-roadmap.md`). They are learning records of a kind of their own, listed, counted and deleted like the others, and emptied with them. **They are not part of the `.taigi` backup.** Nothing is recorded while learning is paused.

The key path never touches the file: the store's worker reads it after each change and keeps the words in memory. The first key press or swipe after a change makes the vocabulary of them: 0.2 ms for 300 words, 1 ms for 2,000, on one core of a server.

What 300 learned words do (names, firms, abbreviations and made-up words; the most used one 600 times, the next 300, the third 200 and so on):

| | Without them | With them |
|---|---|---|
| Ordinary typing / sloppy typing, words right | 96.8 / 93.9 % | 96.6 / 93.7 % |
| Swipes, sentences / FUTO, right word first | 93.8 / 91.1 % | 93.7 / 91.1 % |
| The learned words themselves, typed the ordinary way | 39 % | 97 % |
| Letters of them that Space saves | 0 % | 28 % |
| The same words with an `s` more or less, which nobody knows either | 35 % | 44 %, all that were typed right |
| Rare words taken out of the list and learned with two uses, swiped (472 recorded swipes) | 0 % | 93 % |

The few ordinary words lost are slips that spell a learned word exactly (`wr`, `os` for `we`, `is`), which then stands.

Passive learning, simulated: in 36,420 words typed without any correction, 14,627 of them wrong, 9 wrong ones are learned; by mere repetition 1,817 would be. Of 592 unlisted words of e-mails, half are learned after two uses and three quarters after ten, or after two where they have a capital inside a sentence. Common misspellings, typed the same way each time: 6 % after two uses, 13 % after twenty.

## The network

`swipe_network.kvsw` is the swipe encoder of KeyVox (MIT, `THIRD_PARTY_LICENSES.md`), trained by its author on the swipes people recorded at swipe.futo.org (MIT) and tuned further for Taigi: each weight is 0.3 of the author's plus 0.7 of the one that more training arrived at, on English swipes (How We Swipe, MIT) and on TL and POJ words put together from pieces of them. The seven ranking weights and the bar of 1 % belong to this network. `network.rs` is this project's own forward pass; `touch/tests/fixtures/network_reference.txt` holds what a second implementation (numpy) makes of three drawn paths.

File: `KVSW`, version `1` u32, the network's shape (u32 count, then points, width, expansion, kernel, head, waves, blocks and each block's dilation), the tensors' names and shapes, then their values as half-precision numbers in the same order; little-endian.

## Measured

Share of recorded English swipes whose word comes first / is among the first four readings, decoded word by word with the word before where the recording has one (held out: none of these people's swipes trained the network or set the ranking weights, but the author's share of the network was chosen with the FUTO swipes in view):

| Swipes | This decoder | Template matching (`SwipeDecoder`, until 2027-01) |
|---|---|---|
| How We Swipe, sentences people typed, 3,642 | 94.6 / 97.4 % | 80.4 / 89.3 % |
| How We Swipe, random sample of its words, 10,000 | 84.6 / 89.0 % | 70.8 / 80.1 % |
| FUTO, 966 swipes | 91.2 / 94.7 % | 73.5 / 81.7 % |

Of the random sample's words 7.4 % are not in the list (company names, mostly), of FUTO's 5 %; those cannot be found.

There are no recordings of Taigi swipes. On swipes put together from pieces of the English recordings, after a word still pending, the right reading comes first for 92.9 % (TL) and 93.0 % (POJ), and is among the first four for 99 %; template matching has 72 and 73 %. Real Taigi swipes will do worse than these.

With a rest of half a second to two seconds put into recorded swipes, at the beginning, in the middle or at the end, the right word comes first for 95.1 % of 911 English ones (94.0 % where the rest is not cut down, 95.7 % without any rest) and for 93.3 % of 807 in TL (92.8 %; 94.1 %). Swipes as they were recorded come out the same either way.
