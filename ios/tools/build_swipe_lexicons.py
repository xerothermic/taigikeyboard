#!/usr/bin/env python3
"""Generates the English word data of the iOS keyboard: what the engine reads swipes and taps
with, and the next words. (The Taigi words of a swipe are the dictionary's own.)

Deterministic: the same sources always produce byte-identical files.

Sources:
  dictionary/sources/symspell/data/raw/         the English words (`word count`) and word pairs
      (`w1 w2 count`) of SymSpell, unchanged (Wolf Garbe, MIT license,
      https://github.com/wolfgarbe/SymSpell); each must match the SHA-256 pinned below
  ios/tools/english_vocabulary.txt              what that word list lacks or counts badly for a
      phone: contractions, chat words, names and other words with a capital, everyday words
  ios/tools/english_spellings.txt               the American and the British spelling of a word
  ios/tools/english_pairs_by_hand.txt           which word of a swipe path follows a word (`of its`,
      `and it's`) where those pairs do not tell
  ios/tools/english_next_words_by_hand.txt      next words where those pairs know none or poor ones

Output (ios/Sources/TaigiKeyboard/Input/SwipeTyping/); in the text files `#` lines are comments.
  english_words.txt           every English word, `text<TAB>count`, most frequent first, equal
                              counts by spelling, for the engine (docs/engine/touch.md)
What follows an English word:
  english_bigrams.bin         how much likelier a word is after another one than on its own, for
                              the engine (`english_gains`, `told_apart`, `write_gains`)
  english_next_words.txt      `word<TAB>next next ...`, likeliest first (`EnglishNextWords`)

Every source is in the repository, so the build needs no network; `--bigrams PATH` or the
ENGLISH_BIGRAMS environment variable reads another copy of the word pairs, which must still match
BIGRAMS_SHA256. The output is not committed (ios/.gitignore): `make ios-lexicons` writes it, and
`make ios-libs` runs that first. Tests: tools/ios_swipe_lexicons_test.py.

Usage: python3 -I ios/tools/build_swipe_lexicons.py [--bigrams PATH]
"""

from __future__ import annotations

import hashlib
import math
import os
import struct
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SYMSPELL = ROOT / "dictionary/sources/symspell/data/raw"
ENGLISH = SYMSPELL / "frequency_dictionary_en_82_765.txt"
ENGLISH_SHA256 = "c604e1121e398ae7c7fbf777f11e0a0f2fa66eda932cb9fba1321466cf3acd7b"
BIGRAMS = SYMSPELL / "frequency_bigramdictionary_en_243_342.txt"
BIGRAMS_SHA256 = "fd892a160184101dd7ae807ac5a302d01fcea1c47304181a8ed7ed9c94545bcd"
VOCABULARY = Path(__file__).resolve().parent / "english_vocabulary.txt"
SPELLINGS = Path(__file__).resolve().parent / "english_spellings.txt"
PAIRS_BY_HAND = Path(__file__).resolve().parent / "english_pairs_by_hand.txt"
NEXT_WORDS_BY_HAND = Path(__file__).resolve().parent / "english_next_words_by_hand.txt"
OUT_DIR = ROOT / "ios/Sources/TaigiKeyboard/Input/SwipeTyping"

# An English count is the word's uses in a million words typed on a phone (the rates of
# english_vocabulary.txt) times this.
COUNT_PER_USE = 300_000
# What a count of the source is worth on that scale, for a word english_vocabulary.txt does not
# rate: a million there is one use in a million typed. That is half the word's share of the
# source, because the words rated there make up most of what is typed.
SOURCE_SHARE = 0.3
# The source ends with words added by hand (`they'll`, `hi`), all with this count: no count at
# all. english_vocabulary.txt rates them.
SOURCE_UNCOUNTED = 300_000
# The section of english_vocabulary.txt whose words are taken out of the word pairs. Those know
# them well (`big ...`, `hot ...`), and would put them ahead of the harmless words next to them on
# the keys.
COARSE_SECTION = "Coarse and adult words"

# The keyboard writes American English: the British spelling of a word counts as this part of the
# American one at most.
BRITISH_SHARE = 0.05

# Words the word pairs lack, each with the word whose neighbours it shares: the long form, or the
# same person. (A British spelling shares those of the American one.)
PAIR_TWINS = dict(
    twin.split(":")
    for twin in """
    mom:mother moms:mothers mama:mother grandpa:grandfather auntie:aunt aunty:aunt
    bc:because bday:birthday bf:boyfriend comin:coming cuz:because doin:doing fav:favorite
    gf:girlfriend goin:going lookin:looking mins:minutes mornin:morning msg:message
    nothin:nothing ok:okay pls:please plz:please ppl:people somethin:something sorta:kinda
    sry:sorry talkin:talking thx:thanks tmrw:tomorrow tryin:trying tv:television ur:your
    workin:working xmas:christmas ya:you yep:yeah yup:yeah
    """.split()
)

# The pairs hold only what was written in small letters, so `I` just where somebody wrote it small:
# behind another word 1.6 times a use, where `you`, `he` and `they` are 25 to 34 times.
PAIRS_MISSING_OF_I = 15

# P(word | previous) is the word's share of the pairs there smoothed with P(word), which weighs at
# least GAIN_FLOOR and the more the fewer pairs were seen: GAIN_COUNT of them halve the rest.
GAIN_FLOOR = 0.3
GAIN_COUNT = 2e7
GAIN_RANGE = (-3.0, 9.0)

# A swipe spells `its` and `it's` alike, and so do taps, so their rates and gains alone decide.
# What ln of the rate weighs there for what a gain does, in a swipe (COST and GAIN in
# engine/touch/src/swipe.rs) and in taps, which tell `of` from `off`.
RATE_IN_GAIN = (0.7, 1.0)
# How far before the others on its path, in gain, `told_apart` puts a word, or behind one of them.
PATH_LEAD = 1.2
# After these `sister's` is as likely as `sisters`. After any other word that leads to `sister`
# (`older`, `both`) a word in s is taken for the plural.
BEFORE_ONE = frozenset(
    """
    a an another each every her his its last my next no one our that the their this ur which your
    """.split()
)
# The contractions that hide the word they begin with, and the first words of those that begin a
# clause.
CONTRACTED = {"won't": "will", "can't": "can", "shan't": "shall", "ain't": "is"}
OF_A_CLAUSE = frozenset("i you he she it we there here let".split())

# Words typed this often in a million have next words, this many at most; the strip shows three.
NEXT_WORDS_USES = 1
NEXT_WORDS_PER_WORD = 4
# What follows every word of a section of english_vocabulary.txt. After a person the word pairs
# know singers and actors (`Kate Bush`), after a place the next one of a list (`Athens Austria`).
PERSON_SECTION = "Given names and surnames"
SECTION_NEXT_WORDS = {
    PERSON_SECTION: ["and", "is", "said", "was"],
    "Places": ["and", "is", "to", "in"],
}
# Harmless words that the word pairs know mainly from adult pages (`asian girls`, `kissing teen`):
# they are no next words, and have none but those given by hand.
ADULT_PAGE_WORDS = frozenset(
    """
    amateur asian asians babe babes bikini bisexual blond blonde blondes booties booty brazilian
    breasts brunette butts cam cams celeb chicks chubby ebony exploited facial facials fingering
    fishnet fist galleries gay gays granny hairy housewives humiliation hunk hunks indian insertion
    insertions jacking japanese jerking kinky kissing latex latina latino lesbian lesbians licking
    lingerie mature midget milky naughty nipple nipples nylon oral pantie panties peeing petite
    playboy plump puffy redhead rumps russian shaved soma spank spanking squirting sublime suck
    sucking swallow taboo teen teenage teens thai thong tickling titans topless uncut underwear
    valium virgin webcam webcams xxx
    """.split()
)

HEADER = "# Generated by ios/tools/build_swipe_lexicons.py; do not edit by hand.\n"
SYMSPELL_NOTICE = (
    "# Copyright (c) Wolf Garbe, MIT license, https://github.com/wolfgarbe/SymSpell\n"
    "# https://raw.githubusercontent.com/wolfgarbe/SymSpell/master/SymSpell/"
)
ENGLISH_HEADER = (
    HEADER
    + "# Source: SymSpell English frequency dictionary\n"
    + f"{SYMSPELL_NOTICE}{ENGLISH.name}\n"
    + f"# sha256 {ENGLISH_SHA256}\n"
    + "# Contractions, chat words, capitals and the counts of many words are estimates:\n"
    + "# ios/tools/english_vocabulary.txt\n"
)
NEXT_WORDS_HEADER = (
    HEADER
    + "# Source: SymSpell English bigram dictionary\n"
    + f"{SYMSPELL_NOTICE}{BIGRAMS.name}\n"
    + f"# sha256 {BIGRAMS_SHA256}\n"
    + "# What follows a contraction, a very common word or a name is an estimate:\n"
    + "# ios/tools/english_next_words_by_hand.txt\n"
    + f"# `word<TAB>next next ...`, at most {NEXT_WORDS_PER_WORD} next words, likeliest first\n"
)


def letters(text: str) -> str:
    """The letter keys a word is typed on."""
    return "".join(ch for ch in text.lower() if ch.isalpha())


def swipe_path(text: str) -> str:
    """The keys a swipe for `text` stops on: its letters, a doubled one once."""
    keys = letters(text)
    return "".join(ch for i, ch in enumerate(keys) if i == 0 or ch != keys[i - 1])


def write_list(path: Path, header: str, entries: list[tuple[str, int]]) -> None:
    body = "".join(f"{text}\t{count}\n" for text, count in entries)
    path.write_text(header + body, encoding="utf-8")
    print(f"Wrote {path.relative_to(ROOT)}: {len(entries)} words, {path.stat().st_size} bytes")


def pinned_text(path: Path, sha256: str) -> str:
    """The text of a source file, which must be the very one the repository documents."""
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if digest != sha256:
        raise ValueError(f"{path}: sha256 {digest}, expected {sha256}")
    return data.decode("utf-8-sig")


def source_counts() -> dict[str, int]:
    """The words the English source counted, all lower case, and their counts."""
    rows = (line.split() for line in pinned_text(ENGLISH, ENGLISH_SHA256).splitlines())
    return {word: int(count) for word, count in rows if int(count) != SOURCE_UNCOUNTED}


def vocabulary() -> dict[str, dict[str, float | None]]:
    """english_vocabulary.txt by section: each word as the keyboard writes it, and its rate, or
    None where that is as the source counts it (`=`)."""
    sections: dict[str, dict[str, float | None]] = {}
    title = ""
    listed: set[str] = set()
    for line in VOCABULARY.read_text(encoding="utf-8").splitlines():
        if line.startswith("## "):
            title = line[3:]
        elif line and not line.startswith("#"):
            rate, *words = line.split()
            for word in words:
                if word.lower() in listed:
                    raise ValueError(f"{VOCABULARY.name} has {word!r} twice")
                listed.add(word.lower())
                sections.setdefault(title, {})[word] = None if rate == "=" else float(rate)
    return sections


def spellings() -> dict[str, str]:
    """english_spellings.txt: the American spelling of each British one."""
    lines = SPELLINGS.read_text(encoding="utf-8").splitlines()
    pairs = [pair.split(":") for line in lines if not line.startswith("#") for pair in line.split()]
    american = {british: spelled for spelled, british in pairs}
    if len(american) != len(pairs):
        raise ValueError(f"{SPELLINGS.name} has a British spelling twice")
    return american


def english_words(
    source: dict[str, int],
    sections: dict[str, dict[str, float | None]],
    american: dict[str, str],
) -> list[tuple[str, int]]:
    """Every English word with its count, most frequent first, equal counts by spelling."""
    counts = {word: round(SOURCE_SHARE * count) for word, count in source.items()}
    for words in sections.values():
        for word, rate in words.items():
            if rate is None:
                counts[word] = counts.pop(word.lower())
            else:
                counts.pop(word.lower(), None)
                counts[word] = round(COUNT_PER_USE * rate)
    for british, spelled in american.items():
        counts[spelled] = max(counts.get(spelled, 0), counts[british])
        counts[british] = min(counts[british], round(BRITISH_SHARE * counts[spelled]))
    return sorted(counts.items(), key=lambda entry: (-entry[1], entry[0]))


def english_pairs(bigrams: Path) -> list[tuple[str, str, int]]:
    """The word pairs and their counts, in lower case. The source split its text at apostrophes,
    so they hold no contraction."""
    rows = (line.split() for line in pinned_text(bigrams, BIGRAMS_SHA256).splitlines())
    return [(previous, word, int(count)) for previous, word, count in rows]


def american_pairs(
    pairs: list[tuple[str, str, int]], source: dict[str, int], american: dict[str, str]
) -> tuple[list[tuple[str, str, int]], dict[str, int]]:
    """The pairs in American spelling, and the source counts that go with them: a word's is that of
    all its spellings in the pairs."""
    spelled: Counter[tuple[str, str]] = Counter()
    for previous, word, count in pairs:
        spelled[american.get(previous, previous), american.get(word, word)] += count
    counted: Counter[str] = Counter()
    for word in {word for pair in pairs for word in pair[:2]} & source.keys():
        counted[american.get(word, word)] += source[word]
    return [(*pair, count) for pair, count in spelled.items()], source | counted


def typed_pairs(
    pairs: list[tuple[str, str, int]], source: dict[str, int], words: list[tuple[str, int]]
) -> list[tuple[str, str, float]]:
    """The pairs as often as they are typed, as far as a word's own count tells: one the web has
    ten times too often (`site`) is ten times too often after every word (`this site`)."""
    counts = {text.lower(): count for text, count in words}
    return [
        (previous, word, count * counts[word] / (SOURCE_SHARE * source[word]))
        for previous, word, count in pairs
        if previous in counts and word in counts
    ]


def in_full(word: str, count: float) -> float:
    """The count of a pair that ends with `word`, with those that the source lacks."""
    return count * PAIRS_MISSING_OF_I if word == "i" else count


def twin_pairs(
    pairs: list[tuple[str, str, float]], words: list[tuple[str, int]], twins: dict[str, str]
) -> list[tuple[str, str, float]]:
    """The pairs, and for each word of `twins` the pairs of its twin, as many times as often as
    the word is typed for the twin."""
    counts = {text.lower(): count for text, count in words}
    spelled: dict[str, list[tuple[str, float]]] = {}
    for word, twin in twins.items():
        spelled.setdefault(twin, [(twin, 1.0)]).append((word, counts[word] / counts[twin]))
    return [
        (first, second, count * first_share * second_share)
        for previous, word, count in pairs
        for first, first_share in spelled.get(previous, [(previous, 1.0)])
        for second, second_share in spelled.get(word, [(word, 1.0)])
    ]


def english_gains(
    pairs: list[tuple[str, str, float]], words: list[tuple[str, int]]
) -> dict[str, int]:
    """ln P(word | previous) - ln P(word) in thousandths, by `previous word`; by `previous ` the
    gain of every word never seen after it. The missing pairs of `I` count for `I` alone: it is
    one key, and takes nothing from longer words."""
    total = sum(count for _, count in words)
    shares = {text.lower(): count / total for text, count in words}
    pairs = [pair for pair in pairs if pair[0] in shares and pair[1] in shares]
    after: Counter[str] = Counter()
    for previous, _, count in pairs:
        after[previous] += count

    def thousandths(ratio: float) -> int:
        return round(1000 * min(max(math.log(ratio), GAIN_RANGE[0]), GAIN_RANGE[1]))

    smoothing = {
        previous: GAIN_FLOOR + (1 - GAIN_FLOOR) * GAIN_COUNT / (count + GAIN_COUNT)
        for previous, count in after.items()
    }
    gains = {f"{previous} ": thousandths(weight) for previous, weight in smoothing.items()}
    for previous, word, count in pairs:
        weight, share = smoothing[previous], shares[word]
        full = in_full(word, count)
        seen = (1 - weight) * full / (after[previous] + full - count) + weight * share
        gains[f"{previous} {word}"] = thousandths(seen / share)
    return gains


def pairs_by_hand() -> dict[tuple[str, str], bool]:
    """english_pairs_by_hand.txt: by previous word and word, both in lower case, whether the word
    is the likeliest one on its swipe path there (`<`) or is not (`-`)."""
    pairs: dict[tuple[str, str], bool] = {}
    for line in PAIRS_BY_HAND.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            word, sign, *previous = line.lower().split()
            pairs |= {(first, word): sign == "<" for first in previous}
    return pairs


def head(word: str) -> str:
    """The word whose pairs the engine reads for a contraction (`head` in
    engine/touch/src/english.rs): the verb of one with `not`, `they` for one that begins a clause,
    and the first word of the others."""
    if word.endswith("n't"):
        return CONTRACTED.get(word, word.removesuffix("n't"))
    first, mark, _ = word.partition("'")
    return "they" if mark and first in OF_A_CLAUSE else first


def told_apart(gains: dict[str, int], words: list[tuple[str, int]]) -> dict[str, int]:
    """The gains, moved where a word would lose to another on its swipe path and should not, or
    wins and should not: after the words that english_pairs_by_hand.txt names, and for a plural
    after every word that leads to its noun, because the engine reads the pairs of the noun for
    the possessive (`good girl's`)."""
    counts = {text.lower(): count for text, count in words}
    on_path: dict[str, list[str]] = {}
    for word in counts:
        on_path.setdefault(swipe_path(word), []).append(word)
    plurals = {
        word[:-2]: f"{word[:-2]}s"
        for word in counts
        if word.endswith("'s") and counts.get(f"{word[:-2]}s", 0) > counts[word]
    }
    pairs = (key.split(" ") for key in gains)
    likeliest = {
        (previous, plurals[word]): True
        for previous, word in pairs
        if word in plurals and previous not in BEFORE_ONE
    }
    moved = dict(gains)
    for (previous, word), leads in (likeliest | pairs_by_hand()).items():
        anywhere = gains.get(f"{previous} ", 0)
        gain = gains.get(f"{previous} {word}", anywhere)
        others = [other for other in on_path[swipe_path(word)] if other != word]
        twins = [other for other in others if letters(other) == letters(word)]
        # The gain at which the word is as likely as the likeliest of the others, swiped and typed.
        levels = [
            max(
                gains.get(f"{previous} {head(other)}", anywhere)
                + 1000 * rate * math.log(counts[other] / counts[word])
                for other in rivals
            )
            for rate, rivals in zip(RATE_IN_GAIN, (others, twins))
            if rivals
        ]
        level = max(levels) if leads else min(levels)
        if leads and gain < level + 1000 * PATH_LEAD:
            moved[f"{previous} {word}"] = round(min(level + 1000 * PATH_LEAD, 1000 * GAIN_RANGE[1]))
        elif not leads and gain > level - 1000 * PATH_LEAD:
            moved[f"{previous} {word}"] = round(max(level - 1000 * PATH_LEAD, 1000 * GAIN_RANGE[0]))
    return moved


def fnv1a(text: str) -> int:
    """The 32-bit FNV-1a hash of the UTF-8 bytes."""
    value = 0x811C9DC5
    for byte in text.encode("utf-8"):
        value = (value ^ byte) * 0x01000193 & 0xFFFFFFFF
    return value


def write_gains(path: Path, gains: dict[str, int]) -> None:
    """`TKBG`, the version and the number of keys (u32), the FNV-1a hashes of the keys in
    ascending order (u32), their gains (i16); little-endian. Of two keys with one hash the gain
    further from 0 stays."""
    hashed: dict[int, int] = {}
    for key, gain in gains.items():
        slot = fnv1a(key)
        if slot not in hashed or abs(gain) > abs(hashed[slot]):
            hashed[slot] = gain
    keys = sorted(hashed)
    path.write_bytes(
        b"TKBG"
        + struct.pack(f"<II{len(keys)}I", 1, len(keys), *keys)
        + struct.pack(f"<{len(keys)}h", *(hashed[key] for key in keys))
    )
    print(
        f"Wrote {path.relative_to(ROOT)}: {len(keys)} gains, "
        f"{len(gains) - len(keys)} hash collisions, {path.stat().st_size} bytes"
    )


def next_words_by_hand() -> tuple[dict[str, list[str]], dict[str, set[str]]]:
    """english_next_words_by_hand.txt: the next words it gives, by word, and those that are not
    offered after a word (lower case) or after any (`*`)."""
    given: dict[str, list[str]] = {}
    refused: dict[str, set[str]] = {"*": set()}
    for line in NEXT_WORDS_BY_HAND.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            first, *nexts = line.split()
            if nexts[0] == "-":
                refused.setdefault(first.lower(), set()).update(word.lower() for word in nexts[1:])
            else:
                given[first] = nexts
    return given, refused


def english_next_words(
    pairs: list[tuple[str, str, float]],
    words: list[tuple[str, int]],
    sections: dict[str, dict[str, float | None]],
    twins: dict[str, str],
) -> list[tuple[str, list[str]]]:
    """The likeliest next words of each common word, all written as in `words` (`i` -> `I`);
    equally likely ones by spelling. Of a word and its twin only the commoner one is offered, and
    no person's name."""
    counts = {text.lower(): count for text, count in words}
    spelling = {text.lower(): text for text, _ in words}
    given, refused = next_words_by_hand()
    leaders = {word for word, count in counts.items() if count >= NEXT_WORDS_USES * COUNT_PER_USE}
    leaders -= ADULT_PAGE_WORDS
    rarer = {
        twin if counts.get(word, 0) >= counts.get(twin, 0) else word
        for word, twin in twins.items()
    }
    people = {word.lower() for word in sections.get(PERSON_SECTION, ())}
    followers = spelling.keys() - ADULT_PAGE_WORDS - rarer - people - refused["*"]
    following: dict[str, list[tuple[float, str]]] = {}
    for previous, word, count in pairs:
        if previous in leaders and word in followers and word not in refused.get(previous, ()):
            ranked = following.setdefault(spelling[previous], [])
            ranked.append((-in_full(word, count), spelling[word]))
    entries = {
        first: [word for _, word in sorted(ranked)[:NEXT_WORDS_PER_WORD]]
        for first, ranked in following.items()
    }
    for title, nexts in SECTION_NEXT_WORDS.items():
        entries |= {word: nexts for word in sections.get(title, ()) if word.lower() in leaders}
    return sorted((entries | given).items())


def write_next_words(path: Path, entries: list[tuple[str, list[str]]]) -> None:
    body = "".join(f"{word}\t{' '.join(nexts)}\n" for word, nexts in entries)
    path.write_text(NEXT_WORDS_HEADER + body, encoding="utf-8")
    print(f"Wrote {path.relative_to(ROOT)}: {len(entries)} words, {path.stat().st_size} bytes")


def bigrams_path(argv: list[str]) -> Path:
    if len(argv) == 2 and argv[0] == "--bigrams":
        return Path(argv[1])
    if argv:
        raise SystemExit("usage: build_swipe_lexicons.py [--bigrams PATH]")
    value = os.environ.get("ENGLISH_BIGRAMS")
    return Path(value) if value else BIGRAMS


def main() -> int:
    bigrams = bigrams_path(sys.argv[1:])
    # A fresh checkout may have no folder yet: it can hold only these generated lists.
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    source, sections, american = source_counts(), vocabulary(), spellings()
    words = english_words(source, sections, american)
    write_list(OUT_DIR / "english_words.txt", ENGLISH_HEADER, words)

    coarse = sections[COARSE_SECTION].keys()
    counted = [pair for pair in english_pairs(bigrams) if coarse.isdisjoint(pair[:2])]
    twins = PAIR_TWINS | american
    pairs = typed_pairs(*american_pairs(counted, source, american), words)
    pairs = twin_pairs(pairs, words, twins)
    gains = told_apart(english_gains(pairs, words), words)
    write_gains(OUT_DIR / "english_bigrams.bin", gains)
    nexts = english_next_words(pairs, words, sections, twins)
    write_next_words(OUT_DIR / "english_next_words.txt", nexts)
    return 0


if __name__ == "__main__":
    sys.exit(main())
