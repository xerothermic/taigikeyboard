#!/usr/bin/env python3
"""Unit tests for ios/tools/build_emoji_search.py (the words of the iOS keyboard's emoji search)."""

from __future__ import annotations

import importlib.util
import json
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = ROOT / "ios" / "tools" / "build_emoji_search.py"
EMOJI_DATA = ROOT / "ios/Sources/TaigiKeyboard/Emojis/TaigiEmojiData.swift"

_SPEC = importlib.util.spec_from_file_location("build_emoji_search", SCRIPT_PATH)
assert _SPEC is not None and _SPEC.loader is not None
search = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = search
_SPEC.loader.exec_module(search)


def build(directory: Path) -> bytes:
    out = directory / "emoji_search.txt"
    with (
        mock.patch.object(search, "OUT", out),
        mock.patch.object(search, "ROOT", directory),
        mock.patch("builtins.print"),
    ):
        search.main()
    return out.read_bytes()


class WordTests(unittest.TestCase):
    def test_english_has_neither_capitals_nor_accents_nor_marks(self) -> None:
        for text, words in (
            ("Côte d’Ivoire", "cote d ivoire"),
            ("keycap: 1", "keycap 1"),
            ("T-Rex", "t rex"),
            ("São Tomé", "sao tome"),
        ):
            self.assertEqual(search.plain(text), words)

    def test_the_english_words_are_those_that_are_not_in_the_name(self) -> None:
        self.assertEqual(
            search.english_field("dog face", ["dog", "pet", "puppy dog", "Pet"]),
            "dog face|pet puppy",
        )

    def test_the_hanji_words_are_the_name_the_keywords_and_the_taigi_words_of_them(self) -> None:
        taigi = {"狗": ["狗仔"], "臉": ["面", "面模仔"], "貓": ["貓仔"]}
        self.assertEqual(
            search.hanji_field("狗臉", ["狗", "臉", "寵物", "狗"], taigi),
            "狗臉||狗|臉|寵物||狗仔|面|面模仔",
        )
        self.assertEqual(search.hanji_field("貓", ["貓", "臉"], taigi), "貓|貓仔||臉||面|面模仔")
        # `旗子：日本` is a flag of Japan: its name is the land, and the kind is a word of it.
        self.assertEqual(search.hanji_field("旗子：日本", ["旗子"], {}), "日本||旗子")
        self.assertEqual(
            search.hanji_field("鞋", ["鞋子，運動鞋、球鞋"], {}), "鞋||鞋子|運動鞋|球鞋"
        )

    def test_a_taigi_word_is_one_that_is_all_hanji(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            paths = [Path(directory) / name for name in ("first.csv", "second.csv")]
            paths[0].write_text(
                "\ufeffHanLoTaibunKip,HoaBun\n貓仔,貓\nniau咪,貓\n狗仔,狗\n", encoding="utf-8"
            )
            paths[1].write_text("\ufeffHanLoTaibunKip,HoaBun\n貓咪,貓\n貓仔,貓\n", encoding="utf-8")
            self.assertEqual(
                search.read_taigi_words(paths), {"貓": ["貓仔", "貓咪"], "狗": ["狗仔"]}
            )

    def test_a_word_that_insults_somebody_is_left_out(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "words.csv"
            path.write_text(
                "\ufeffHanLoTaibunKip,HoaBun\n賊頭,警察\n警察,警察\n支那,中國\n番仔餅,餅乾\n",
                encoding="utf-8",
            )
            self.assertEqual(search.read_taigi_words([path]), {"警察": ["警察"]})

    def test_a_flag_has_the_two_letters_of_its_land(self) -> None:
        for emoji, letters in (("🇹🇼", ["tw"]), ("🇬🇧", ["gb"]), ("🏳️‍🌈", []), ("🏴󠁧󠁢󠁥󠁮󠁧󠁿", []), ("🐕", [])):
            self.assertEqual(search.land_of(emoji), letters)


class FirstTests(unittest.TestCase):
    """emoji/src/search_first.tsv, the list of what a word means first."""

    def read(self, text: str) -> dict[str, dict[str, int]]:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "first.tsv"
            path.write_text(text, encoding="utf-8")
            return search.read_first(
                path, {"🚗", "🚙", "🎉"}, {("車", "tshia"), ("新年", "sin-nî")}
            )

    def test_each_emoji_has_its_words_and_its_place_among_those_of_each(self) -> None:
        self.assertEqual(
            self.read(
                "# a comment\n\ncar|auto\t🚗 🚙\nsuv\t🚙\n車 tshia\t🚗\nnew year|新年 sin-nî\t🎉\n"
            ),
            {
                "🚗": {"car": 0, "auto": 0, "車": 0},
                "🚙": {"car": 1, "auto": 1, "suv": 0},
                "🎉": {"new year": 0, "新年": 0},
            },
        )

    def test_what_does_not_exist_or_is_there_twice_stops_the_build(self) -> None:
        for line, reason in (
            ("車 ki\t🚗", "lexicon"),
            ("汽車 khì-tshia\t🚗", "lexicon"),
            ("dog\t🐕", "no emoji"),
            ("Car\t🚗", "compares"),
            ("car\t🚗\ncar\t🚙", "two rows"),
        ):
            with self.subTest(line), self.assertRaisesRegex(AssertionError, reason):
                self.read(line)


class FileTests(unittest.TestCase):
    """The file the app is built with."""

    @classmethod
    def setUpClass(cls) -> None:
        with tempfile.TemporaryDirectory() as directory:
            cls.data = build(Path(directory))
        text = cls.data.decode("utf-8")
        assert text.endswith("\n")
        cls.rows = [line.split("\t") for line in text.splitlines() if not line.startswith("# ")]

    def test_the_order_is_that_of_the_emoji_keyboard(self) -> None:
        layout = (
            EMOJI_DATA.read_text(encoding="utf-8").split("categoryLayout:")[1].split("\n    ]\n")[0]
        )
        ids = re.findall(r'"(\w+)"', layout)
        self.assertEqual(ids, search.CATEGORIES)
        emoji = {
            category["id"]: [(entry["base"], *entry["variations"]) for entry in category["emoji"]]
            for category in json.loads(search.EMOJI.read_text(encoding="utf-8"))["categories"]
        }
        self.assertEqual(
            [tuple(row[0].split(" ")) for row in self.rows],
            [entry for id in ids for entry in emoji[id]],
        )

    def test_every_emoji_has_a_name_in_both_languages_and_no_word_is_empty_or_there_twice(
        self,
    ) -> None:
        for row in self.rows:
            _, english, hanji = row[:3]
            name, words = english.split("|")
            self.assertRegex(name, "^[a-z0-9]+( [a-z0-9]+)*$")
            self.assertRegex(words, "^([a-z0-9]+( [a-z0-9]+)*)?$")
            names, words = name.split(), words.split()
            self.assertEqual(
                (len(words), set(words) & set(names)), (len(set(words)), set()), row[0]
            )
            groups = hanji.split("||")
            self.assertLessEqual(len(groups), 3, row[0])
            hanji = [word for group in groups if group for word in group.split("|")]
            self.assertTrue(all(word and word == word.strip() for word in hanji), row[0])
            self.assertEqual(len(hanji), len(set(hanji)), row[0])

    def test_an_animal_is_found_by_its_names(self) -> None:
        rows = {row[0]: row[1:] for row in self.rows}
        english, hanji = rows["🐕"][:2]
        self.assertEqual(english.split("|")[0], "dog")
        self.assertEqual(hanji.split("|")[0], "狗")
        # 台華線頂對照典 has these Taigi words for 貓.
        self.assertLess({"貓", "貓仔", "貓公"}, set(rows["🐈"][1].split("|")))

    def test_a_word_means_the_emoji_of_its_row_first(self) -> None:
        first = {row[0].split(" ")[0]: row[3].split("|") for row in self.rows if len(row) == 4}
        for emoji, word in (
            ("❤️", "0heart"),
            ("🚗", "0car"),
            ("🚗", "0車"),
            ("🎉", "0新年"),
            ("🙏", "0thank you"),
            ("🇬🇧", "0uk"),
            ("🇰🇷", "0韓國"),
        ):
            self.assertIn(word, first[emoji])
        for words in first.values():
            for word in words:
                self.assertRegex(word, "^[0-8]([a-z0-9]+( [a-z0-9]+)*|[^ a-z0-9|]+)$")

    def test_no_word_insults_somebody(self) -> None:
        for row in self.rows:
            words = set(row[2].split("|"))
            self.assertEqual(words & {"賊頭", "支那", "老猴", "臭聾"}, set(), row[0])
            self.assertFalse(any("番仔" in word for word in words), row[0])

    def test_the_file_names_its_sources_and_stays_small(self) -> None:
        header = self.data.decode("utf-8").split("😀")[0]
        for words in (
            "Unicode License v3",
            "台華線頂對照典 (CC BY-SA 4.0)",
            "iTaigi 華台對照典 (CC0)",
        ):
            self.assertIn(words, header)
        # The keyboard has it in memory while a search is open.
        self.assertLess(len(self.data), 300_000)

    def test_the_build_is_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(self.data, build(Path(directory)))


if __name__ == "__main__":
    unittest.main()
