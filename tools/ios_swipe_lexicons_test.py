#!/usr/bin/env python3
"""Unit tests for ios/tools/build_swipe_lexicons.py (the iOS keyboard's English word data)."""

from __future__ import annotations

import importlib.util
import math
import re
import struct
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = ROOT / "ios" / "tools" / "build_swipe_lexicons.py"

_SPEC = importlib.util.spec_from_file_location("build_swipe_lexicons", SCRIPT_PATH)
assert _SPEC is not None and _SPEC.loader is not None
lexicons = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = lexicons
_SPEC.loader.exec_module(lexicons)

# The sections of english_vocabulary.txt whose words may hold a capital, and why: a contraction of
# `I` or a name with an apostrophe (`I'm`, `McDonald's`), or a word that is always a name.
APOSTROPHE_SECTION = "Contractions, possessives and names with an apostrophe"
CAPITAL_SECTIONS = (
    "Days and months",
    "Peoples, languages, faiths and their feasts",
    "Places",
    "Companies, products, works and clubs",
    "Planets, stars and myths",
    "Given names and surnames",
    "Rarer names",
    "I, titles, abbreviations and initials",
)


def build(directory: Path) -> dict[str, bytes]:
    with (
        mock.patch.object(lexicons, "OUT_DIR", directory),
        mock.patch.object(lexicons, "ROOT", directory),
        mock.patch.object(sys, "argv", ["build_swipe_lexicons.py"]),
        mock.patch("builtins.print"),
    ):
        assert lexicons.main() == 0
    return {path.name: path.read_bytes() for path in sorted(directory.iterdir())}


def rows(data: bytes) -> list[list[str]]:
    lines = data.decode("utf-8").splitlines()
    return [line.split("\t") for line in lines if not line.startswith("#")]


def read_gains(data: bytes) -> dict[int, int]:
    """The gains by hash, read as the engine reads them (engine/touch/src/english.rs)."""
    magic, version, count = struct.unpack_from("<4sII", data)
    assert (magic, version, len(data)) == (b"TKBG", 1, 12 + 6 * count)
    keys = struct.unpack_from(f"<{count}I", data, 12)
    assert all(a < b for a, b in zip(keys, keys[1:]))
    return dict(zip(keys, struct.unpack_from(f"<{count}h", data, 12 + 4 * count)))


class WordTests(unittest.TestCase):
    def test_a_swipe_passes_over_a_doubled_letter_and_an_apostrophe(self) -> None:
        for text, path in (("oo", "o"), ("Hello", "helo"), ("I'll", "il"), ("T-shirt", "tshirt")):
            self.assertEqual(lexicons.swipe_path(text), path)

    def test_rated_words_take_their_rate_and_the_others_their_source_count(self) -> None:
        source = {"monday": 9_000_000, "the": 50, "zig": 1_000, "zag": 1_000, "ohioan": 900}
        sections = {"Names": {"Monday": 2, "Ohioan": None}, "Words": {"the": 30_000, "ok": 0.5}}
        self.assertEqual(
            lexicons.english_words(source, sections, {}),
            [
                ("the", 9_000_000_000),
                ("Monday", 600_000),
                ("ok", 150_000),
                ("zag", 300),
                ("zig", 300),
                ("Ohioan", 270),
            ],
        )
        # Only a word of the source can have the source's count.
        with self.assertRaisesRegex(KeyError, "utahn"):
            lexicons.english_words(source, {"Names": {"Utahn": None}}, {})

    def test_the_american_spelling_of_a_word_comes_first(self) -> None:
        source = {"analyser": 2_000_000, "colour": 1_000, "color": 1_000, "grey": 10, "gray": 900}
        american = {"analyser": "analyzer", "colour": "color", "grey": "gray"}
        self.assertEqual(
            lexicons.english_words(source, {"Words": {"color": 1}}, american),
            [
                # The source has no `analyzer`.
                ("analyzer", 600_000),
                ("color", 300_000),
                ("analyser", 30_000),
                ("colour", 300),
                ("gray", 270),
                # Rarer than a twentieth of the American one as it is.
                ("grey", 3),
            ],
        )

    def test_spellings_hold_a_british_word_once(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spellings.txt"
            with mock.patch.object(lexicons, "SPELLINGS", path):
                path.write_text("# note\nanalyze:analyse gray:grey\ncenter:centre\n")
                self.assertEqual(
                    lexicons.spellings(),
                    {"analyse": "analyze", "grey": "gray", "centre": "center"},
                )
                path.write_text("gray:grey\ngrey:grey\n")
                with self.assertRaisesRegex(ValueError, "twice"):
                    lexicons.spellings()

    def test_vocabulary_holds_a_word_once_whatever_its_case(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "vocabulary.txt"
            with mock.patch.object(lexicons, "VOCABULARY", path):
                path.write_text("# note\n\n## Names\n20 Ann\n0.5 Bo\n= Cy\n\n## Words\n900 will\n")
                self.assertEqual(
                    lexicons.vocabulary(),
                    {"Names": {"Ann": 20, "Bo": 0.5, "Cy": None}, "Words": {"will": 900}},
                )
                path.write_text("## Names\n20 Ann Will\n\n## Words\n900 will\n")
                with self.assertRaisesRegex(ValueError, "'will' twice"):
                    lexicons.vocabulary()

    def test_a_source_must_match_its_hash(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "source.txt"
            path.write_text("of the 1\n")
            with self.assertRaisesRegex(ValueError, lexicons.BIGRAMS_SHA256):
                lexicons.english_pairs(path)
            with (
                mock.patch.object(lexicons, "ENGLISH", path),
                self.assertRaisesRegex(ValueError, lexicons.ENGLISH_SHA256),
            ):
                lexicons.source_counts()


class PairTests(unittest.TestCase):
    def test_gains_weigh_a_word_by_the_one_before_it(self) -> None:
        words = [("of", 50), ("course", 10), ("the", 40)]
        pairs = [("of", "course", 30_000_000), ("of", "the", 10_000_000), ("of", "nowhere", 9)]
        gains = lexicons.english_gains(pairs, words)
        self.assertEqual(sorted(gains), ["of ", "of course", "of the"])
        # 40 million pairs after `of`: the overall share weighs .3 + .7 * 2e7 / 6e7 = .5333.
        self.assertEqual(gains["of "], -629)
        course = (0.466667 * 0.75 + 0.533333 * 0.1) / 0.1
        the = (0.466667 * 0.25 + 0.533333 * 0.4) / 0.4
        self.assertEqual(gains["of course"], round(1000 * math.log(course)))
        self.assertEqual(gains["of the"], round(1000 * math.log(the)))

    def test_the_missing_pairs_of_i_count_for_i_alone(self) -> None:
        words = [("think", 24), ("I", 26), ("you", 50)]
        pairs = [("think", "i", 2_000_000), ("think", "you", 38_000_000)]
        gains = lexicons.english_gains(pairs, words)
        # Fifteen times 2 million beside 38 million, and `you` as if they were not there.
        i = (0.466667 * 30 / 68 + 0.533333 * 0.26) / 0.26
        you = (0.466667 * 38 / 40 + 0.533333 * 0.5) / 0.5
        self.assertEqual(gains["think i"], round(1000 * math.log(i)))
        self.assertEqual(gains["think you"], round(1000 * math.log(you)))
        self.assertEqual(self.next_words("", pairs, words)["think"], ["you", "I"])
        pairs[0] = ("think", "i", 3_000_000)
        self.assertEqual(self.next_words("", pairs, words)["think"], ["I", "you"])

    def test_gains_stay_in_range(self) -> None:
        words = [("merry", 10**9), ("Christmas", 1)]
        gains = lexicons.english_gains([("merry", "christmas", 10**12)], words)
        self.assertEqual(gains["merry christmas"], 9000)

    def test_typed_pairs_follow_the_counts_of_their_words(self) -> None:
        # The web has `site` ten times as often as a phone, so also after `this`.
        source = {"this": 1_000, "site": 1_000, "one": 1_000}
        words = [("this", 300), ("one", 300), ("site", 30)]
        pairs = [("this", "site", 500), ("this", "one", 100), ("this", "nowhere", 9)]
        scaled = lexicons.typed_pairs(pairs, source, words)
        self.assertEqual([pair[:2] for pair in scaled], [("this", "site"), ("this", "one")])
        self.assertAlmostEqual(scaled[0][2], 50)
        self.assertAlmostEqual(scaled[1][2], 100)

    def test_twins_share_their_pairs(self) -> None:
        words = [("the", 90), ("of", 90), ("color", 40), ("colour", 10)]
        pairs = [("the", "colour", 100), ("colour", "of", 50), ("of", "the", 7)]
        self.assertEqual(
            sorted(lexicons.twin_pairs(pairs, words, {"color": "colour"})),
            [
                ("color", "of", 200),
                ("colour", "of", 50),
                ("of", "the", 7),
                ("the", "color", 400),
                ("the", "colour", 100),
            ],
        )

    def test_the_pairs_know_one_spelling_of_a_word(self) -> None:
        source = {"the": 90, "color": 40, "colour": 40, "gray": 30, "grey": 20, "dark": 8}
        pairs = [("the", "colour", 100), ("dark", "gray", 50), ("dark", "grey", 20)]
        pairs += [("grey", "colour", 3), ("dark", "nowhere", 1)]
        american = {"colour": "color", "grey": "gray"}
        self.assertEqual(
            lexicons.american_pairs(pairs, source, american),
            (
                [
                    ("the", "color", 100),
                    ("dark", "gray", 70),
                    ("gray", "color", 3),
                    ("dark", "nowhere", 1),
                ],
                # The pairs hold no `color`: their count goes with that of `colour`.
                {"the": 90, "color": 40, "colour": 40, "gray": 50, "grey": 20, "dark": 8},
            ),
        )

    def test_a_contraction_follows_what_its_verb_or_a_clause_follows(self) -> None:
        heads = (
            "don't>do can't>can won't>will shan't>shall ain't>is it's>they I'll>they let's>they "
            "there's>they that's>that what's>what girl's>girl y'all>y its>its"
        )
        for pair in heads.lower().split():
            word, head = pair.split(">")
            self.assertEqual(lexicons.head(word), head)

    def test_the_engine_has_the_same_rule_for_contractions(self) -> None:
        source = (ROOT / "engine/touch/src/english.rs").read_text(encoding="utf-8")
        rule = source.split("\nfn head(")[1].split("\n}\n")[0]
        verbs = dict(re.findall(r'"(\w+\'t)" => Some\("(\w+)"\)', rule))
        self.assertEqual(verbs, lexicons.CONTRACTED)
        (firsts,) = re.findall(r'Some\(\((.*), _\)\) => "they"', rule)
        self.assertEqual(set(re.findall(r'"(\w+)"', firsts)), lexicons.OF_A_CLAUSE)

    def test_words_on_one_swipe_path_are_told_apart(self) -> None:
        words = [("it's", 8000), ("its", 350), ("girls", 132), ("girl's", 3)]
        gains = {"of ": -100, "of they": 500, "and ": -900, "and they": 1000, "and its": 4000}
        gains |= {"good ": -200, "good girl": 5000, "my ": -300, "my girl": 4000, "by its": 9000}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "by_hand.txt"
            path.write_text("# note\n\nits < of by\nits - and or\n", encoding="utf-8")
            with mock.patch.object(lexicons, "PAIRS_BY_HAND", path):
                moved = lexicons.told_apart(gains, words)
        # The word is to lead by either weight of the rate, and the other not by any.
        low, high = (1000 * rate for rate in lexicons.RATE_IN_GAIN)
        lead = 1000 * lexicons.PATH_LEAD
        commoner = math.log(8000 / 350)
        self.assertEqual(
            {key: gain for key, gain in moved.items() if gains.get(key) != gain},
            {
                "of its": round(500 + high * commoner + lead),
                "and its": round(1000 + low * commoner - lead),
                "good girls": round(5000 - low * math.log(132 / 3) + lead),
            },
        )

    def test_a_word_by_hand_leads_taps_only_over_words_on_the_same_keys(self) -> None:
        with (
            tempfile.TemporaryDirectory() as tmp,
            mock.patch.object(lexicons, "PAIRS_BY_HAND", Path(tmp) / "by_hand.txt"),
        ):
            lexicons.PAIRS_BY_HAND.write_text("off < turn\n", encoding="utf-8")
            moved = lexicons.told_apart({"turn ": 0}, [("of", 10_000), ("off", 900)])
        ahead = lexicons.RATE_IN_GAIN[0] * math.log(10_000 / 900) + lexicons.PATH_LEAD
        self.assertEqual(moved, {"turn ": 0, "turn off": round(1000 * ahead)})

    def test_fnv1a_vectors(self) -> None:
        # From the reference at http://www.isthe.com/chongo/tech/comp/fnv/; the Rust reader
        # (engine/touch/src/english.rs) tests the same.
        self.assertEqual(lexicons.fnv1a(""), 0x811C9DC5)
        self.assertEqual(lexicons.fnv1a("a"), 0xE40C292C)
        self.assertEqual(lexicons.fnv1a("foobar"), 0xBF9CF968)

    def test_gains_are_written_by_ascending_hash(self) -> None:
        gains = {"of ": -629, "of course": 1398, "of the": -108}
        with (
            tempfile.TemporaryDirectory() as tmp,
            mock.patch.object(lexicons, "ROOT", Path(tmp)),
            mock.patch("builtins.print"),
        ):
            path = Path(tmp) / "gains.bin"
            lexicons.write_gains(path, gains)
            hashed = {lexicons.fnv1a(key): gain for key, gain in gains.items()}
            self.assertEqual(read_gains(path.read_bytes()), hashed)
            # Of two keys with one hash the gain further from 0 stays.
            with mock.patch.object(lexicons, "fnv1a", len):
                lexicons.write_gains(path, {"of ": -629, "the": 20, "a": 1, "I": -2})
            self.assertEqual(read_gains(path.read_bytes()), {3: -629, 1: -2})

    def next_words(
        self,
        by_hand: str,
        pairs: list[tuple[str, str, float]],
        words: list[tuple[str, int]],
        sections: dict[str, dict[str, float]] | None = None,
        twins: dict[str, str] | None = None,
    ) -> dict[str, list[str]]:
        """The next words where every count of 5 or more is common."""
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "by_hand.txt"
            path.write_text(by_hand, encoding="utf-8")
            with (
                mock.patch.object(lexicons, "NEXT_WORDS_BY_HAND", path),
                mock.patch.object(lexicons, "COUNT_PER_USE", 5),
                mock.patch.object(lexicons, "NEXT_WORDS_USES", 1),
            ):
                return dict(
                    lexicons.english_next_words(pairs, words, sections or {}, twins or {})
                )

    def test_next_words_are_the_likeliest_in_the_spelling_of_the_list(self) -> None:
        words = [("I", 9), ("am", 8), ("the", 6), ("color", 7), ("colour", 5), ("rare", 1)]
        pairs = [("i", "the", 5), ("i", "am", 5), ("i", "rare", 7), ("i", "nowhere", 99)]
        pairs += [("i", "colour", 30), ("i", "color", 20), ("the", "i", 1), ("rare", "i", 9)]
        nexts = self.next_words("", pairs, words, twins={"color": "colour"})
        self.assertEqual(nexts, {"I": ["color", "rare", "am", "the"], "the": ["I"]})

    def test_next_words_by_hand_replace_or_refuse_those_of_the_pairs(self) -> None:
        words = [(word, 9) for word in ("I", "am", "the", "blow", "job", "up", "breaking", "teen")]
        pairs = [("i", "the", 5), ("am", "the", 5), ("am", "breaking", 9), ("am", "teen", 9)]
        pairs += [("blow", "job", 9), ("blow", "up", 2), ("teen", "up", 1)]
        by_hand = "# note\n\n## Title\nI'm so not\nI am\nBlow - job\n* - breaking\n"
        self.assertEqual(
            self.next_words(by_hand, pairs, words),
            {"I": ["am"], "I'm": ["so", "not"], "am": ["the"], "blow": ["up"]},
        )

    def test_next_words_after_a_name_are_not_those_of_the_famous(self) -> None:
        words = [("Kate", 9), ("Bush", 9), ("Athens", 9), ("Austria", 1), ("the", 9), ("aunt", 9)]
        pairs = [("kate", "bush", 9), ("athens", "austria", 9)]
        pairs += [("aunt", "kate", 9), ("aunt", "the", 1)]
        sections = {"Given names and surnames": {"Kate": 1}, "Places": {"Athens": 1, "Austria": 1}}
        self.assertEqual(
            self.next_words("", pairs, words, sections),
            {
                "Athens": lexicons.SECTION_NEXT_WORDS["Places"],
                "Kate": lexicons.SECTION_NEXT_WORDS["Given names and surnames"],
                "aunt": ["the"],
            },
        )


class RepositoryListTests(unittest.TestCase):
    """The files as built from the sources in the repository."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.sections = lexicons.vocabulary()
        cls.source = lexicons.source_counts()
        cls.american = lexicons.spellings()
        with tempfile.TemporaryDirectory() as directory:
            cls.built = build(Path(directory))
        cls.words = [(text, int(count)) for text, count in rows(cls.built["english_words.txt"])]
        cls.counts = dict(cls.words)
        cls.listed = {text.lower() for text in cls.counts}
        cls.by_path: dict[str, list[str]] = {}
        for text in cls.counts:
            cls.by_path.setdefault(lexicons.swipe_path(text), []).append(text)
        cls.gains = read_gains(cls.built["english_bigrams.bin"])
        cls.next_words = {
            first: nexts.split(" ") for first, nexts in rows(cls.built["english_next_words.txt"])
        }

    def test_the_word_list_is_sorted_and_holds_a_word_once(self) -> None:
        self.assertEqual(self.words, sorted(self.words, key=lambda entry: (-entry[1], entry[0])))
        self.assertGreater(self.words[-1][1], 0)
        spellings = Counter(text.lower() for text, _ in self.words)
        self.assertEqual([text for text, times in spellings.items() if times > 1], [])
        word = re.compile(r"'?[A-Za-z]+(['-][A-Za-z]+)*'?")
        self.assertEqual([text for text in self.counts if not word.fullmatch(text)], [])

    def test_the_source_is_complete(self) -> None:
        text = lexicons.pinned_text(lexicons.ENGLISH, lexicons.ENGLISH_SHA256)
        words = {line.split()[0] for line in text.splitlines()}
        self.assertEqual(len(words), 82_834)
        # `you'v` is a typing error of the source.
        self.assertEqual(words - self.listed, {"you'v"})
        # Web tokens are counted down, not left out: typed in full they are still words.
        for word in ("com", "org", "vol", "var", "de", "al"):
            counted = lexicons.SOURCE_SHARE * self.source[word]
            self.assertLess(self.counts[word], counted / 20, word)

    def test_a_capital_has_a_reason(self) -> None:
        for title, words in self.sections.items():
            for word in words:
                if title in CAPITAL_SECTIONS:
                    self.assertNotEqual(word, word.lower(), title)
                elif title != APOSTROPHE_SECTION:
                    self.assertEqual(word, word.lower(), title)
        reasons = (*CAPITAL_SECTIONS, APOSTROPHE_SECTION)
        justified = {word for title in reasons for word in self.sections[title]}
        capitalized = {word for word in self.counts if word != word.lower()}
        self.assertEqual(capitalized - justified, set())
        names = (
            "I Monday January English Taiwanese Taipei Hokkien London John iPhone YouTube "
            "Mon Tue Tues Weds Thu Thur Thurs Fri Las Los Barack Austrians Hungarians Cossacks "
            "Methodist Martian Leningrad Yangtze Weimar Assad Debian URLs"
        )
        self.assertEqual(set(names.split()) - capitalized, set())

    def test_a_name_that_is_an_everyday_word_stays_lower_case(self) -> None:
        words = (
            "a may march august china polish turkey apple windows jersey mark jack bill brown rose "
            "will grace hunter amber angel art ash bath buffalo chase cliff dawn dean drew faith "
            "frank gene grant holly hope jade joy lily mobile nice olive pat penny ray reading rob "
            "robin ruby sandy stone sue summer wade young gobi moro neva rona"
        )
        self.assertEqual([word for word in words.split() if word not in self.counts], [])

    def test_of_two_words_on_the_same_keys_the_one_typed_more_counts_more(self) -> None:
        pairs = (
            "it's>its let's>lets I'll>ill I'd>id can't>cant won't>wont we'd>wed she'd>shed "
            "were>we're well>we'll hell>he'll she'll>shell of>if or>our to>too is>us in>on me>my "
            "good>god see>set think>thing for>four you>tou God's>goods goods>gods Mike's>mikes "
            "nature's>natures bachelor's>bachelors cuter>cutter smoother>smother eerie>Erie "
            "MIT>mitt brass>bras scraping>scrapping fillings>filings enroll>enrol "
            "retires>retirees rly>rlly com>comm slop>sloop Hillary>Hilary Greenville>Grenville "
            "Kwanzaa>kwanza rapping>raping"
        )
        for pair in pairs.split():
            more, less = pair.split(">")
            self.assertGreater(self.counts[more], self.counts.get(less, 0), pair)

    def test_a_contraction_typed_alone_needs_no_apostrophe(self) -> None:
        """Space writes it for the plain word on its keys where no word before tells them apart
        (OVER_A_TWIN in engine/touch/src/taps.rs). `wed` is Wednesday there and stays."""
        for pair in "it's>its let's>lets I'll>ill I'd>id".split():
            contraction, plain = pair.split(">")
            self.assertGreater(self.counts[contraction], 9 * self.counts[plain], pair)

    def test_a_slip_to_correct_is_no_word(self) -> None:
        slips = "dont im ive youre yall aint cmon alot everytime noone teh"
        self.assertEqual(self.listed.intersection(slips.split()), set())

    def test_coarse_words_stand_in_their_section_behind_the_others_on_their_path(self) -> None:
        coarse = {word.lower() for word in self.sections[lexicons.COARSE_SECTION]}
        stem = re.compile("fuck|cunt|bullshit|shithead|asshole|masturbat|wanker|^nigg(a|er)s?$")
        self.assertEqual({word for word in self.listed if stem.search(word)} - coarse, set())
        for path in map(lexicons.swipe_path, coarse):
            words = [
                text.lower()
                for text in self.by_path[path]
                if text.lower() in coarse or self.counts[text] >= lexicons.COUNT_PER_USE
            ]
            self.assertEqual(words, sorted(words, key=lambda word: word in coarse))

    def test_a_listed_misspelling_is_corrected(self) -> None:
        slips = (
            "calender>calendar dinning>dining florescent>fluorescent hight>height "
            "massachusets>Massachusetts therefor>therefore wether>whether wether>weather"
        )
        for pair in slips.split():
            slip, meant = pair.split(">")
            self.assertGreater(self.counts[meant], 20_000 * self.counts[slip], pair)

    def test_the_commonest_words_are_common(self) -> None:
        words = "the Monday English don't it's I'm ok gonna mom favorite favourite covid emoji wifi"
        enough = 2 * lexicons.COUNT_PER_USE
        self.assertEqual([word for word in words.split() if self.counts.get(word, 0) < enough], [])

    def test_everyday_words_are_not_left_out_or_at_the_count_of_the_web(self) -> None:
        new = (
            "onwards ish cyber grande dev okok byebye nonbinary stepmum doula starship congee acai "
            "KTV GPT NHS HD OG UFO UV SPF Brexit Steph Izzy Geoff Aidan Conor Zac Liv Wes Dani "
            "convo wym collab urself audiobook carb pre FDA USD BTS ETF OTP TOEIC Kirsty Maeve"
        )
        self.assertEqual([word for word in new.split() if word not in self.counts], [])
        # The source has `cannot` as often as `halyard`.
        self.assertGreater(self.counts["cannot"], self.counts["can't"] / 30)
        # Each is a key away from the other. Much rarer than that, the first would be corrected to
        # it although typed right (OVER_A_WORD in engine/touch/src/taps.rs); `to` and `for` make
        # `me` likelier still, and `on` and `from` `the`.
        for word, other, times in (("GPT", "got", 900), ("Mr", "me", 36), ("Tue", "the", 3500)):
            self.assertGreater(self.counts[word], self.counts[other] / times, word)
        for word in "terrified tiring distract ruining bailed disrespectful ungrateful".split():
            self.assertGreaterEqual(self.counts[word], lexicons.COUNT_PER_USE, word)

    def test_a_twin_lends_its_pairs_to_a_word_without_any(self) -> None:
        pairs = lexicons.english_pairs(lexicons.BIGRAMS)
        self.assertEqual(len(pairs), 242_342)
        pairs, _ = lexicons.american_pairs(pairs, self.source, self.american)
        paired = {word for pair in pairs for word in pair[:2]}
        self.assertEqual(paired.intersection(lexicons.PAIR_TWINS), set())
        self.assertEqual(set(lexicons.PAIR_TWINS.values()) - paired, set())
        self.assertEqual(lexicons.PAIR_TWINS.keys() - self.listed, set())

    def test_american_spellings_come_first(self) -> None:
        """Whatever the word before: only their rates tell the two apart, so the decoder never has
        the British one lead on a path they share."""
        offered = {word.lower() for nexts in self.next_words.values() for word in nexts}
        self.assertEqual(offered & self.american.keys(), set())
        for british, american in self.american.items():
            self.assertLessEqual(20 * self.counts[british], self.counts[american] + 20, british)
        for word in ("color", "gray", "canceled", "traveling", "analyzer", "favorite"):
            self.assertEqual(self.first_of_path("the", word), word)
        for previous in ("the", "my", "a", "of"):
            for american, british in (("favorite", "favourite"), ("program", "programme")):
                self.assertEqual(
                    self.gains.get(lexicons.fnv1a(f"{previous} {american}")),
                    self.gains.get(lexicons.fnv1a(f"{previous} {british}")),
                )

    def test_gains_hold_the_pairs_and_a_default_for_the_rest(self) -> None:
        self.assertTrue(all(-3000 <= gain <= 9000 for gain in self.gains.values()))
        for key in ("thank you", "of course", "my mom", "go to"):
            self.assertGreater(self.gains[lexicons.fnv1a(key)], 1000, key)
        self.assertLess(self.gains[lexicons.fnv1a("thank ")], 0)
        self.assertNotIn(lexicons.fnv1a("thank thank"), self.gains)

    def score(self, previous: str, text: str, rate: float, gain: float) -> float:
        """What speaks for `text` after `previous` besides the touches, with these weights."""
        anywhere = self.gains.get(lexicons.fnv1a(f"{previous} "), 0)
        key = lexicons.fnv1a(f"{previous} {lexicons.head(text.lower())}")
        return rate * math.log(self.counts[text]) + gain * self.gains.get(key, anywhere) / 1000

    def first_of_path(self, previous: str, word: str) -> str:
        """The word that a swipe for `word` writes after `previous`: the shape tells nothing of
        the words on one path, so what the decoder weighs is their rate and their gain
        (engine/touch/src/swipe.rs)."""
        source = (ROOT / "engine/touch/src/swipe.rs").read_text(encoding="utf-8")
        weights = dict(re.findall(r"pub const (COST|GAIN): f32 = -?([\d.]+);", source))
        rate, gain = float(weights["COST"]), float(weights["GAIN"])
        on_path = self.by_path[lexicons.swipe_path(word)]
        return max(on_path, key=lambda text: self.score(previous, text, rate, gain))

    def shares_of_keys(self, previous: str, word: str) -> dict[str, float]:
        """The words that taps on the letters of `word` may stand for after `previous`, and how
        likely each is: there the rate and the gain weigh the same (engine/touch/src/taps.rs)."""
        on_path = self.by_path[lexicons.swipe_path(word)]
        on_keys = [text for text in on_path if lexicons.letters(text) == lexicons.letters(word)]
        odds = {text: math.exp(self.score(previous, text, 1, 1)) for text in on_keys}
        return {text: each / sum(odds.values()) for text, each in odds.items()}

    def first_of_keys(self, previous: str, word: str) -> str | None:
        """The likeliest of these words; None if `word` is the only one."""
        shares = self.shares_of_keys(previous, word)
        return max(shares, key=lambda text: shares[text]) if len(shares) > 1 else None

    def test_the_word_before_decides_between_words_on_one_path_or_the_same_keys(self) -> None:
        for (previous, word), leads in lexicons.pairs_by_hand().items():
            for first in (self.first_of_path(previous, word), self.first_of_keys(previous, word)):
                if first:
                    self.assertEqual(first.lower() == word, leads, f"{previous} {word}: {first}")
        phrases = (
            "of its, and it's, and I'll, am ill, oh my, my god, a good, is off, lots of, is too, "
            "too loose, to lose, good girls, big dogs, two weeks, my sister's, this year's, "
            "all moms, my mom's, there were, where were, what were, you were, and we're, the shell, "
            "and she'll, is its, than its, with id, if I'd, any ill, before wed, if we'd, my weed"
        )
        for phrase in phrases.split(", "):
            previous, word = phrase.split(" ")
            self.assertEqual(self.first_of_path(previous, word), word, phrase)
            self.assertIn(self.first_of_keys(previous, word), (word, None), phrase)

    def test_a_word_is_not_taken_for_the_contraction_on_its_keys_without_a_reason(self) -> None:
        source = (ROOT / "engine/touch/src/taps.rs").read_text(encoding="utf-8")
        (needed,) = re.findall(r"const OVER_A_TWIN: f32 = ([\d.]+);", source)
        for word in "wed well were hell shed shell".split():
            self.assertLess(max(self.shares_of_keys("", word).values()), float(needed), word)

    def test_pairs_by_hand_name_a_pair_once_and_only_words_of_the_list(self) -> None:
        lines = lexicons.PAIRS_BY_HAND.read_text(encoding="utf-8").splitlines()
        entries = [line.split() for line in lines if line and not line.startswith("#")]
        pairs = [(previous, word) for word, _, *firsts in entries for previous in firsts]
        self.assertEqual([pair for pair, times in Counter(pairs).items() if times > 1], [])
        self.assertEqual({sign for _, sign, *_ in entries}, {"<", "-"})
        self.assertEqual({previous for previous, _ in pairs} - self.listed, set())
        for word in {word for _, word in pairs}:
            self.assertIn(word, self.counts)
            self.assertNotIn("'", word)
            self.assertGreater(len(self.by_path[lexicons.swipe_path(word)]), 1, word)

    def test_next_words_are_listed_and_harmless(self) -> None:
        coarse = {word.lower() for word in self.sections[lexicons.COARSE_SECTION]}
        unwanted = coarse | lexicons.ADULT_PAGE_WORDS
        self.assertEqual(lexicons.ADULT_PAGE_WORDS - self.listed, set())
        given, _ = lexicons.next_words_by_hand()
        spellings = set(self.counts)
        for first, nexts in self.next_words.items():
            self.assertEqual({first, *nexts} - spellings, set())
            self.assertEqual(unwanted.intersection(word.lower() for word in nexts), set(), first)
            self.assertTrue(first in given or first.lower() not in unwanted, first)
            self.assertEqual(len(nexts), len(set(nexts)), first)
            self.assertLessEqual(len(nexts), lexicons.NEXT_WORDS_PER_WORD, first)
        self.assertEqual(self.next_words["thank"][0], "you")
        self.assertEqual(self.next_words["happy"][0], "birthday")
        self.assertIn("want", self.next_words["don't"])
        self.assertIn("is", self.next_words["Taipei"])

    def test_i_is_offered_after_what_begins_a_clause(self) -> None:
        for first in "whenever until since while maybe though although before thought".split():
            self.assertIn("I", self.next_words[first], first)
        for first in "a an the each per of in".split():
            self.assertNotIn("I", self.next_words[first], first)

    def test_next_words_are_not_those_of_shops_and_adult_pages(self) -> None:
        pages = {
            "girls young hot horse blow": "hunter pee ghetto fat spy flashing oops",
            "butt black huge": "bubble massive huge oops",
            "poker": "paradise empire tilt clay",
            "pharmacy pharmacies Viagra": "Mexican Canadian generic",
            "com org layouts archive free": "sandy MySpace gnome cats parked thumb",
            "attack attacks bomb bombing bombings": "suicide",
        }
        for unwanted, firsts in pages.items():
            for first in firsts.split():
                nexts = set(self.next_words.get(first, ()))
                self.assertEqual(nexts.intersection(unwanted.split()), set(), first)

    def test_next_words_by_hand_name_a_word_once_and_only_words_of_the_list(self) -> None:
        lines = lexicons.NEXT_WORDS_BY_HAND.read_text(encoding="utf-8").splitlines()
        entries = [line.split() for line in lines if line and not line.startswith("#")]
        given, refused = lexicons.next_words_by_hand()
        self.assertEqual(len(given) + len(refused), len(entries), "a word is there twice")
        named = {word for entry in entries for word in entry}
        self.assertEqual(named - self.counts.keys(), {"*", "-"})

    def test_sizes(self) -> None:
        # The app carries the files.
        sizes = {name: len(data) for name, data in self.built.items()}
        self.assertLess(sizes["english_words.txt"], 1_500_000)
        self.assertLess(sizes["english_bigrams.bin"], 1_700_000)
        self.assertLess(sizes["english_next_words.txt"], 300_000)

    def test_main_is_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(self.built, build(Path(directory)))
        self.assertEqual(
            sorted(self.built),
            [
                "english_bigrams.bin",
                "english_next_words.txt",
                "english_words.txt",
            ],
        )
        for name, data in self.built.items():
            generated = b"# Generated by ios/tools/build_swipe_lexicons.py"
            self.assertTrue(data.startswith(b"TKBG" if name.endswith(".bin") else generated), name)


if __name__ == "__main__":
    unittest.main()
