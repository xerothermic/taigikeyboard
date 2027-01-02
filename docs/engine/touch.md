# Typing by touch: swipes and key presses

> **Type**: Feature
> **Keywords**: `swipe typing`, `auto-correction`, `learned words`, `English words in Taigi`, `touch crate`, `both thumbs`, `ReadSwipe`, `ThumbTouches`, `ReadTaps`, `LearnWord`, `PrepareTouch`, `PendingWord`, `CTC`, `noisy channel`, `swipe_network.kvsw`
> **Related**: rust-core-proto.md §4, ../architecture/ios-swipe-typing.md and ../architecture/ios-english-typing.md (the iOS side), ../architecture/bigram-lm-roadmap.md D6, binary-format.md
> **Status**: Active. iOS is the only caller; the request is platform-neutral.

---

## Summary

- A finger drawn across the letter keys writes a word. `engine/touch` reads the path and answers the words it may mean, each with a probability.
- A small neural network says for each stretch of the path which key was meant; an exact search finds the words that spell it; the words' keys, frequency and the word before rank them. The network knows key positions, not letters or words, so one network serves English, TL, POJ and every layout.
- On a keyboard in two halves both thumbs may draw one word together: the same network and the same search, with the letters of each half drawn by its thumb (`thumbs.rs`).
- English letter keys pressed one by one are read from where each finger came down (`taps.rs`): which word was meant, what Space should write in its place, and how an unfinished one goes on. No network here: a noisy channel over the same words and word pairs.
- Taigi letter keys pressed one by one are read the same way, several words without a space between them and the last one maybe unfinished (`run.rs`, `taigi.rs`). What they may have been meant to spell comes with the candidates of the letters as typed, and stands in for them where it is far likelier.
- An English word that no list has is learned from who types it (`learning.rs`), and read from then on like a listed one.
- Letters typed among Taigi, and swipes there, may be English words too, if the user wants that (`mixed.rs`): the two languages are weighed against each other.
- Everything runs on the device. No path and no touch is stored or sent; of what is typed, only the words learned are kept.

## Request

`TouchRequest` ([`touch.proto`](../../engine/protos/proto/touch.proto), payload tag 16); the language is `AppConfig.input_mode`. TPS has no swipes, and only English answers `ReadTaps` (`FAIL_INVARIANT`): the key presses of a Taigi composition go with the fetch of its candidates (§ Taigi typed key by key, § English among Taigi).

| Op | What it does |
|---|---|
| `PrepareTouch` | Names the data files and loads what the input mode needs and is not loaded yet; in English the learned words are read from their file again, for what another process has changed. With `AppConfig.english_in_taigi` TL and POJ need the English words as well, and get them after their own. Idempotent; sent off the main thread before the first swipe or key press, and again when the input mode, the dictionary switches or the dictionary change |
| `ReadSwipe` | Keys as laid out, samples with time, and the word before the cursor where that is an English one → `SwipeReadings`, those worth showing, likeliest first. A reading is a word as written (English; among Taigi ones `is_english`) or the letters of a toneless reading (`taiuan`, TL / POJ). With `thumbs` in place of the samples: what both thumbs drew → the words they wrote, each with its readings (§ Both thumbs) |
| `ReadTaps` | An English word as it stands, where the finger came down for each of its characters, and the word before → `TapReadings`: what it may be (finished) or become (unfinished), what Space should write in its place (the rest of the word too with `may_finish`), and whether it is a word as it stands |
| `SetOwnWords` | The user's own English words (names of contacts), which swipes and key presses may mean too |
| `LearnWord` | An English word the user has finished and left standing, and how it came there: typed, chosen by the user as it was typed, typed and brought back after a correction, or written by the keyboard. § Words the user teaches the keyboard |

Each loaded part sits behind its own lock (`touch::EngineHandle`): a swipe that comes while the background still loads waits for it and never starts a second load. A read takes a reference to each part and holds none of these locks while it works, so two reads on two threads do not wait for each other: iOS has a swipe that is still being drawn read in the background, and the finished one on the main thread. Both are the same request, for a path need not be finished to be read.

Memory, counted in allocated bytes: 6 MB with one mode's words (3 MB of it the network), 8 MB once English and one Taigi romanization have both been used or are used together, and 7 MB more while the words of a mode are made. An iOS keyboard is stopped at about 64 MB, so readings are handed over one at a time and never stand in a list (`vocabulary::Builder`, `lexicon::for_each_reading`).

## Reading a path

1. **Keys and points** (`keyboard.rs`, `geometry.rs`) — distances are in key widths, so nothing depends on the size of the keyboard. `o͘` is a key of its own where a POJ layout has it.
2. **Network** (`network.rs`) — 64 points, spaced evenly *in time*, in the unit box around the letter keys → for each of 32 frames the probability of every key, or of no new key. Slowing down is what tells a key meant from a key passed, so the samples' times matter. A finger that stops, to look for a key or at the strip, would take points away from the rest of the word, so a stay within a quarter of a key that lasts longer than a fifth of the time the finger moves is cut down to that (`geometry::without_long_rests`). 760,000 weights, 1.5 MB in half precision, 3–4 ms on one core of a server.
3. **Search** (`search.rs`, `vocabulary.rs`) — the words of the vocabulary with the highest probability under the network's output (connectionist temporal classification), less 0.8 times the word's −ln p. Words are kept in an in-memory `fst::Map` by their keys, doubled letters once, each branch with its cheapest word; depth first with that bound, so the 60 best words are exact, not a beam's guess. A path that is like no word would take its time; the work ends after 500,000 frames (`swipe::BOUNDS`), by when the words found are the likeliest or nearly so. Of several touches a word below −50 is none (`thumbs::BOUNDS`): they may be pieces of two. Neither bound costs a word of the sets measured below.
4. **Alignment** (`alignment.rs`) — for each of the 60, how close the path passes its keys in order, how straight it heads for the next one, and how far it begins and ends from the first and the last key.
5. **Rank** (`swipe.rs`) — a weighted sum of the above, the word's −ln p, and what the word before adds to its ln p. The weights come from softmax regression, so the scores are on the scale of natural logarithms and the softmax over the 60 is a probability. A word just taken back is 3 nats worse.
6. **Answer** (`swipe.rs`, `worth_showing`) — the likeliest reading, in English the second as well, the others of 1 % or more, and, however unlikely, the first one with an `h` more or less inside it (`tsi` and `tshi`, `then` and `ten`): the key lies on the way between many others, and the network can be far too sure of a finger that came past it. A second word nearly never meant would push a Hanji candidate aside in the Taigi strip.

One read takes about 4 ms on one core of a server, whether a quarter of the word is drawn or all of it, and 8 ms for the longest path the engine takes (1,200 samples).

## Both thumbs

On a keyboard in two halves both thumbs may draw one word, each the letters of its own half. They also take turns, each with a word of its own, and the clock does not tell the two apart: the other thumb follows as soon either way. So the platform sends the touches that come close upon each other (`ReadSwipe.thumbs`, 8 at most; which ones, `../architecture/ios-swipe-typing.md` § Both thumbs), and the answer says what they wrote, word by word (`SwipeReadings.words`). A touch that went nowhere is a tap. A letter of the middle may be on both halves.

1. **Each touch by itself.** The network reads a swipe as it reads any other, and of what it read (`network.rs`, `Waves`) only the keys of the thumb's half are asked for. A tap is one key for certain, the likelier the nearer it is. Touches of the same thumb are put one behind the other, and no key goes on past a lift.
2. **Search** (`search.rs`, `search_together`). The same exact search of the word tree, which keeps how far either thumb has come: every key of the word belongs to one of them, and each has drawn its own in their order and nothing else. A thumb that is still on the key it came to last may type it once more without leaving it (the second `p` of `papa`), or comes down on it again.
3. **Rank** (`thumbs.rs`). The cost of a word is that of one finger's swipe with the parts of both thumbs added up, and: what the taps cost (§ Reading key presses); 0.19 more of the word's −ln p, since two short strokes say less than a long one; up to 1.8 nats for every key that one thumb reached after the other one had reached the next (the two are loose about it within 0.06 s); and 4 nats where a whole touch was over before the one began whose letter comes first. A tap on the key where the same thumb's last touch ended may also mean a letter that the word has twice (`off`); both ways are read.
4. **How many words.** Every way to cut the touches into words is read, and the one that costs least is the answer. A touch by itself is read as one finger's swipe is. One word more costs 0.5 nats. Within a word every second in which no finger was down costs 10. Between two words every second costs 25 in which the thumb of the first was still on its way when the other one had come down: nobody draws two words at the same time. A thumb that waits on its first key counts, and one that rests on its last key does not. Tapped letters that are no word cost 7, unless they are the last ones and the next word may begin with them (3.2).

With English words among the Taigi ones (§ English among Taigi) each of the words may be of either language: one that is drawn costs what its language costs there, and tapped letters at the end cost 3.2 and that, where a word of the language begins with them.

What stands in the text already goes along as `standing`, the first so many touches, and `standing_text`. It is not cut, and the word before it is `previous_word`; in Taigi the engine finds that one itself (`composing::Engine::preceding_in_place_of`). So a word grows with every touch, and each answer is about all of it.

What comes out of words that a program has drawn with two thumbs, on words that none of the prices was set by; there are no recordings of it:

| Right first / among the first four | One word | Two words, one behind the other |
|---|---|---|
| English | 92.5 / 95.0 % | 88.7 / 97.9 % |
| TL | 87.8 / 94.7 % | 74.9 / 92.5 % |
| TL with English among it: Taigi words | 87.7 / 94.6 % | 74.6 / 92.5 % |
| TL with English among it: English words | 75.0 / 87.1 % | 68.4 / 88.9 % |

What it costs is under § Measured.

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

`FetchAtPos.pending_word` says how the pending tail was typed (`PendingWord`): `typed.typed` is the tail without the spaces at its two ends, and `keys`, `x` and `y` are the touches, one for each of its characters. With `corrects_taigi` and under TL / POJ the engine reads how else it may be spelled (`touch::taigi::spellings`) and lists those spellings as other readings of the tail (`../architecture/behavioral-invariants.md` §71); `ContinuousResponse.alternative_raws` names them, and a pick brings the one it reads as `CommitContinuous.pending_raw`. Without the field, without `corrects_taigi`, for touches of another text, and until `PrepareTouch` has loaded the words, the list is the one of the letters as typed: a fetch waits for nothing.

Costs are −ln p, and the slips of a hand cost what they do in § Reading key presses.

- **Parts** — a digit, a hyphen or a space stays where it is, and the letters on its two sides are read by themselves: no word goes across. Letters with a tone mark or another sign among them stay as they are, for nobody types those by mistake. So does a letter with no known touch (NaN), such as one a swipe has written: nothing is left out in front of it and it changes places with no other. Capitals come back as they were typed.
- **Reading** (`run.rs`) — where one word ends and the next begins is not known, so the search goes along the touches. After each of them it keeps the 200 best ways to read the touches so far that cost at most 10 nats more than the best one: where in the word tree the word begun stands, and the words before it, each at its own −ln p. A word may stop at the end of the letters for 3 nats.
- **The letters as typed** — a reading of their own. As Taigi they cost what the cheapest words cost that they are made of, 1 nat more where the last word is unfinished, 11 as the first letters of the syllables of a word (§46), and 6 and 2.5 for each letter at most: a name or an English word is not Taigi, but it was typed all the same. With English words among the Taigi ones they cost no more than they do as one of those, or as Taigi words with one typed on to them (§ English among Taigi).
- **What comes of it** — where every touch lies within 0.77 spreads of its key's middle each key was meant, and nothing comes of it. Else another spelling stands in for the letters where it costs 5 nats less, so is 150 times as likely. Whole-word spellings within 4 nats of the likeliest are offered as well, up to 24 letters: two, or one and the letters as typed where another spelling stands in. They are offered and never lead: letters that have no candidate (`john`) are the first one themselves, as where the client shows them always.

The words are those a swipe can mean (`TaigiWords`, § Words), and those of one key, which no swipe writes. At most 64 letters are read.

Simulated typing (words by how often they are used, pairs and runs of five words of sentences, no tones and no hyphens, the whole tail written before a candidate is picked; where fingers come down and the rate of slips as above). Of 100, the word, the pair or the run meant is the first candidate / among the first three / among the first ten:

| | TL, letters as typed alone | TL, with the touches | POJ, with the touches |
|---|---|---|---|
| Keys hit in the middle: words | 80 / 92 / 96 | 80 / 92 / 96 | 80 / 92 / 96 |
| … pairs, runs | 80 / 81 / 81, 72 / 72 / 72 | 80 / 81 / 81, 72 / 72 / 72 | 80 / 81 / 81, 72 / 72 / 72 |
| Ordinary typing: words | 44 / 51 / 54 | 68 / 86 / 93 | 68 / 86 / 93 |
| … pairs, runs | 27 / 28 / 28, 5 / 5 / 5 | 64 / 75 / 76, 47 / 55 / 56 | 64 / 75 / 76, 52 / 59 / 60 |
| Sloppy typing (spread × 1.3): words | 30 / 35 / 38 | 60 / 82 / 90 | 60 / 83 / 91 |
| … pairs, runs | 14 / 14 / 14, 1 / 1 / 1 | 56 / 70 / 73, 35 / 43 / 44 | 57 / 70 / 73, 40 / 48 / 48 |
| Narrow keys (24 pt across, 40 pt down): words | 19 / 22 / 24 | 52 / 78 / 86 | 52 / 79 / 87 |
| … pairs, runs | 6 / 6 / 6, 0 / 0 / 0 | 44 / 62 / 65, 25 / 30 / 31 | 45 / 63 / 67, 29 / 34 / 36 |

While a word is still being typed, its Hanji is the first candidate after 19 of 100 key presses of ordinary typing instead of 14, and among the first three after 31 instead of 21.

With every key hit in its middle nothing changes, for words, pairs, runs and their beginnings as little as for 870 abbreviations and 344 English words of chats. With ordinary typing no first candidate that was right was lost under TL, and 1 of 1,000 pairs under POJ; for 5 of the 344 English words another spelling stands in.

Reading takes 0.15 ms for a word, 0.8 ms for 20 letters and 4 ms at worst, on one core of a server. The list takes longer, for another spelling has a list too:

| Mean (95 of 100 within), ms | Words | 17–24 letters | 25–32 letters |
|---|---|---|---|
| Every key hit in its middle, as without the touches | 1.0 (1.7) | 2.7 (4.4) | 3.9 (5.9) |
| Ordinary typing | 1.1 (2.0) | 5.3 (9.0) | 6.1 (11.2) |

With a user's picks to rank by (1,000 of them) a list is made twice: 2.1, 6.5 and 9.8 ms with every key hit in its middle, and 2.9, 16.3 and 19.6 ms with ordinary typing; the longest texts, 40 letters, took up to 57 ms. The words of one key are all that is added to the memory of a swipe's words.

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

## English among Taigi

With `AppConfig.english_in_taigi` (TL / POJ, off unless the user wants it) the letters waiting in a Taigi composition may be an English word, and so may a swipe: nobody changes the language of the keyboard for one word. What holds of the outcome is [§70](../architecture/behavioral-invariants.md); here is how the two languages are weighed (`mixed.rs`).

**Letters** come with the fetch of the candidates: their touches, and the English word right before them, if one stands there (`FetchAtPos.pending_word`). A swiped word brings the readings of its swipe instead. Three readings are weighed, as −ln p:

- **Taigi** — the cheapest way to cut the letters into words of the dictionary, at the costs that swipes use (§ Words).
- **English** — what the touches cost as a listed word, spelled or nearly, or as a word in no list (§ Reading key presses), and what it costs to change the language.
- **Taigi with a slip in it**, where the letters are no Taigi — the same cut, with the slips of a hand in every word, or with an English word typed on to it.

| Price | −ln p |
|---|---|
| A word is English, where none stands right before it: one in ninety | 4.5 |
| A word is English right behind another | 2 |
| The least an English word costs in the first case: what finds its way into Taigi is `app` or `meeting`, not `the` | 5.5 |
| A Taigi word is not finished | 6 |
| Taigi has a capital behind its first letter | 8 |
| A Taigi word is typed by the first letters of its syllables (`tg`, 台語): one in twenty, on top of the word's own cost | 3 |
| The Taigi candidate is spelled in neither way (`app`, 壓迫) | 15 |
| There is a slip in the Taigi: a space writes no more of it than the words in front | 8 |

Letters that are no Taigi are English unless they cost less as Taigi with a slip. Of letters that may be Taigi only a listed word, spelled as typed, is taken for English, where it costs less. Otherwise an English word has one place among the Taigi candidates, in front of those that are less likely than itself: the second from 9 %, the third from 3.4 %, the fourth from 0.3 %, and the sixth for a listed word that the letters spell, down to one in ten thousand.

`ok` is said in Taigi as well and costs no change of language. By the numbers 惡 and 屋 come first (one word in 17,000), but the word list knows how common a word is in English, not how often it is said in Taiwan.

**A swipe** is read as the words of both languages, and the English ones cost the change on top. At most two of them that are 1 % likely or more are answered, in their places among the Taigi readings, which stay as they are.

The prices are where Taigi loses nothing that counts. What changing the language costs, in TL (POJ is within a point of it; the Taigi by how often it is used, the English words from a list of 584 that are mixed into Taigi):

| −ln p | Taigi words that lose the first place | Pairs of Taigi words in one run | English word first | Among the first five |
|---|---|---|---|---|
| 0 | 1.3 % | 0.12 % | 98.3 % | 100 % |
| 2 | 0.14 % | 0.04 % | 97.1 % | 99.5 % |
| 3 | 0.09 % | 0.04 % | 96.2 % | 99.0 % |
| 4 | 0.016 % | 0.02 % | 94.9 % | 98.6 % |
| **4.5** | 0.007 % | 0.015 % | 94.0 % | 98.5 % |
| 6 | 0.007 % | 0.01 % | 92.1 % | 97.3 % |
| 8 | 0.006 % | 0 | 89.6 % | 94.5 % |

Of the words 0.006 % are 惡 and 屋, at every price.

Right behind an English word, a price of 2 gives 1.1 % of Taigi words away, nearly all of it `in` and `to`, and has 97.7 % of the English ones first, so that `typing in English` comes out in one go; at 3 it is 0.09 % and 96.2 %. What a word by its first letters costs, with the 7,300 such letters of the words in the dictionary's corpus, by how often those are used:

| −ln p | Lose the first place, TL / POJ | English word first |
|---|---|---|
| 1 | 0.5 / 0.3 % | 93.7 % |
| **3** | 1.0 / 0.8 % | 94.0 % |
| 5 | 2.1 / 1.9 % | 94.7 % |
| Never Taigi | 12 / 12 % | 94.9 % |

What a slip in the Taigi costs, with 875 names and firms in no list, typed right, and 10,574 words and pairs of words of Taigi with a slip in them:

| −ln p | Word in no list first | The letters as typed in front of a Taigi candidate |
|---|---|---|
| 0 | 68 % | 0.1 % |
| 4 | 76 % | 0.1 % |
| **8** | 82 % | 0.3 % |
| 12 | 83 % | 1.0 % |
| Never Taigi | 84 % | 25 % |

What comes out with these prices:

| | TL | POJ |
|---|---|---|
| The 584 English words: first / among the first five | 94.0 / 98.5 % | 94.0 / 98.1 % |
| The same typed in a hurry, nearly half of them with a slip: first | 81.2 % | 80.9 % |
| English words behind another one: first | 97.9 % | 97.9 % |
| Taigi words that lose the first place, of 100 used | 0.007 (`ok`, `at`) | 0.007 (`ok`) |
| Runs of five Taigi words that do, of 1,200 | none | none |
| Swiped Taigi words, right one first: without English / with it | 88.3 / 88.3 % | 88.5 / 88.5 % |
| Swipes of the 584 words (1,801): first / among three | 69 / 89 % | 69 / 89 % |

**With slips in the Taigi put right** (§ Taigi typed key by key) every letter typed is weighed three ways: as it stands in either language, as Taigi with slips, and as English with slips. Another Taigi spelling leads where it is 150 times as likely as the letters are in either language, and the English word then has a place behind it. Where no other spelling leads, the two languages are weighed as above, but without the price of a slip that a space would have left in the text. Neither takes much from the other (TL, ordinary typing as above):

| | English words alone | Slips put right alone | Both |
|---|---|---|---|
| The 584 English words typed in a hurry: first | 81.2 % | | 81.2 % |
| 344 English words of chats: a Taigi spelling stands in | 0 | 5 | 3 |
| Taigi words: first / first three / first ten | 43.8 / 51.2 / 54.0 % | 67.5 / 86.0 / 93.0 % | 67.4 / 85.0 / 93.0 % |
| Pairs of them | 27.4 / 27.6 / 27.6 % | 63.7 / 74.8 / 76.2 % | 63.7 / 72.0 / 76.2 % |
| Runs of five | 5.0 / 5.0 / 5.0 % | 47.4 / 54.8 / 56.0 % | 47.4 / 50.6 / 56.0 % |

What the first three lose is the cell of the letters as typed. A list takes 0.5 to 1.5 ms longer than with the slips alone.

Letters typed right, scattered around the middle of their keys (standard deviation 0.2 of a key width) and with a space until nothing waits: of 700 English words typed on to a Taigi one 516 come out without the slips put right and 500 with them, on to two 488 and 447, on to three 433 and 402. Of 875 names that are in no list 0.6 % give their place to a Taigi word, and 1.2 % with a scatter of 0.3.

The ones that stay behind are Taigi as well (`ai`, `hi`, `in`, `so`, `take`), and most of them are one tap away; of swiped words those of two and three letters (of four and more 86 % come first). A fetch takes as long as without English where the letters are Taigi, 1 to 2 ms more where they are not, and up to 10 ms for a long run of words with slips in it; a swipe takes 8 ms in place of 4.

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

### Both thumbs

Nobody has recorded swipes of both thumbs. These are put together from pieces of recorded one-finger swipes: words of typed sentences with the word before them, each thumb drawing its letters in one touch, the letters of the word 0.12 to 0.20 s apart, and each thumb some 0.07 s too early or too late. Words that one thumb draws alone are not among them. Each touch is read as the platform has it read, so these numbers include words cut in two by mistake. Right word first / among the first four, of 100:

| | English, 2,339 | TL, 2,881 | POJ, 2,966 |
|---|---|---|---|
| One finger draws the same words | 97.4 / 99.6 | 93.9 / 99.5 | 93.8 / 99.6 |
| **Both thumbs** | 92.5 / 95.0 | 87.8 / 94.7 | 87.3 / 94.7 |
| …each at its own pace from its first letter on | 90.0 / 92.9 | 86.1 / 93.7 | |
| …each waiting at a key until it is time for the next one | 92.6 / 95.3 | 88.9 / 95.3 | |
| …the letters of the two in another order of time than the word has | 87.3 / 90.3 | 77.5 / 85.1 | |
| …in three touches, one thumb having lifted within the word | 69 | 80 | |
| …in four | 51 | 71 | |

Both thumbs are read less surely than one finger: two short strokes say less about a word than a long one, and words with the same letters on either half (`form` and `from`, `how` and `who`) are told apart by the order of time alone, or else the commoner one wins. That is so for 8 % of the English words and a quarter of the Taigi readings.

Two words in a row, each drawn by one thumb, the second begun between 0.1 s before the first is over and 0.3 s after it, are taken for one in 0.5 % of 2,500 English and 4.6 % of 2,500 TL pairs. As close to each other, a word of one letter that the other thumb taps and the swipe after it are taken for one in 0.9 and 3.1 %, and a swipe and the first letter of the next word, tapped by the other thumb, in 3.7 and 9.6 %. How far two words that real thumbs draw one after the other overlap is not known; where they overlap for longer, they are likelier to be taken for one.

A letter that the word has twice in a row may be tapped twice at the end of a touch: of 67 English words 66 come out right that way (65 without it), of 33 in TL 31 (25).

The question is asked again with every touch, and takes 7 to 12 ms on average on one core of a server. Where the next word begins within a quarter of a second of the last one, the touches of both are read as one word too: 23 ms (English) and 44 ms (TL with English) in the median of 60 such pairs, 50 and 120 ms at most; without the bounds of the search it was 50 and 240 ms, and up to 2 s. Four words in one question, which only a main thread that is late can ask, take half a second.
