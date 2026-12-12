#!/usr/bin/env python3
"""Unit tests for ios/tools/build_swipe_lexicons.py (the iOS word lists)."""

from __future__ import annotations

import importlib.util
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


class TaigiKeyStringTests(unittest.TestCase):
    def test_tl_syllables_strip_tones_and_split_at_hyphens(self) -> None:
        self.assertEqual(lexicons.tl_syllables("Tâi-gí"), ["tai", "gi"])
        self.assertEqual(lexicons.tl_syllables("tsia̍h-pn̄g"), ["tsiah", "png"])
        self.assertEqual(lexicons.tl_syllables("a--bô"), ["a", "bo"])

    def test_tl_syllables_spell_nasal_and_o_dot_as_typed(self) -> None:
        self.assertEqual(lexicons.tl_syllables("saⁿ"), ["sann"])
        self.assertEqual(lexicons.tl_syllables("o͘"), ["oo"])

    def test_tl_syllables_reject_non_letters(self) -> None:
        self.assertIsNone(lexicons.tl_syllables("3C"))
        self.assertIsNone(lexicons.tl_syllables(""))

    def test_poj_syllable_respells_what_poj_types_differently(self) -> None:
        self.assertEqual(lexicons.poj_syllable("tsiah"), "chiah")
        self.assertEqual(lexicons.poj_syllable("tshua"), "chhoa")
        self.assertEqual(lexicons.poj_syllable("kue"), "koe")
        self.assertEqual(lexicons.poj_syllable("ting"), "teng")
        self.assertEqual(lexicons.poj_syllable("sik"), "sek")
        self.assertEqual(lexicons.poj_syllable("gi"), "gi")

    def test_stops_count_a_doubled_letter_once(self) -> None:
        self.assertEqual(lexicons.stops("oo"), 1)
        self.assertEqual(lexicons.stops("sann"), 3)
        self.assertEqual(lexicons.stops("a"), 1)

    def test_top_drops_one_stop_entries_and_orders_by_count_then_spelling(self) -> None:
        counts = Counter({"oo": 99, "gi": 4, "tai": 4, "bo": 7})
        self.assertEqual(lexicons.top(counts, 10), [("bo", 7), ("gi", 4), ("tai", 4)])
        self.assertEqual(lexicons.top(counts, 1), [("bo", 7)])

    def test_taigi_counts_add_readings_and_weigh_syllables_at_half(self) -> None:
        tsv = "hanji\ttl\tcount\n" "台語\tTâi-gí\t10\n" "呆\ttai\t3\n" "壞\t3C\t5\n" "無\tbô\tx\n"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "word_unigrams.tsv"
            path.write_text(tsv, encoding="utf-8")
            with mock.patch.object(lexicons, "UNIGRAMS", path):
                tl_counts, poj_counts = lexicons.taigi_counts()
        # Counts are doubled so that a syllable's half weight stays a whole number.
        self.assertEqual(tl_counts, Counter({"taigi": 20, "tai": 16, "gi": 10}))
        self.assertEqual(poj_counts, tl_counts)


class RepositoryListTests(unittest.TestCase):
    """The lists as built from the sources in the repository."""

    def test_english_entries_hold_capitals_contractions_and_chat_words(self) -> None:
        entries = lexicons.english_entries()
        words = [text for text, _ in entries]
        self.assertEqual(len(words), len(set(words)))
        counts = [count for _, count in entries]
        self.assertEqual(counts, sorted(counts, reverse=True))
        expected = (
            lexicons.ENGLISH_TOP_N
            + len(lexicons.ENGLISH_CONTRACTIONS_MILLIONS)
            + len(lexicons.ENGLISH_CHAT_WORDS_MILLIONS)
        )
        self.assertEqual(len(words), expected)
        listed = set(words)
        for word in ("the", "Monday", "English", "don't", "it's", "ok"):
            self.assertIn(word, listed)
        self.assertNotIn("monday", listed)
        # A swipe needs two keys: one-stop words are left to taps.
        self.assertFalse([word for word in words if lexicons.stops(word.replace("'", "").lower()) < 2])

    def test_taigi_lists_are_toneless_letter_strings(self) -> None:
        tl_counts, poj_counts = lexicons.taigi_counts()
        for counts in (tl_counts, poj_counts):
            entries = lexicons.top(counts, lexicons.TAIGI_TOP_N)
            self.assertEqual(len(entries), lexicons.TAIGI_TOP_N)
            self.assertTrue(all(lexicons.SYLLABLE_RE.match(text) for text, _ in entries))
        self.assertIn("taigi", tl_counts)
        self.assertIn("tsiah", tl_counts)
        self.assertIn("chiah", poj_counts)
        self.assertNotIn("tsiah", poj_counts)

    def test_english_next_words_hold_listed_words_likeliest_first(self) -> None:
        nexts = dict(lexicons.english_next_words(lexicons.BIGRAMS, ["of", "the", "course", "I", "am"]))
        self.assertEqual(nexts["of"][:2], ["the", "course"])
        self.assertIn("am", nexts["I"], "`i` is written as the list spells it")
        for followers in nexts.values():
            self.assertLessEqual(len(followers), lexicons.NEXT_WORDS_PER_WORD)

    def test_english_next_words_reject_another_dictionary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "bigrams.txt"
            path.write_text("of the 1\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                lexicons.english_next_words(path, ["of", "the"])

    def test_main_is_deterministic(self) -> None:
        def build(directory: str) -> dict[str, bytes]:
            with mock.patch.object(lexicons, "OUT_DIR", Path(directory)), mock.patch.object(
                lexicons, "ROOT", Path(directory)
            ), mock.patch.object(sys, "argv", ["build_swipe_lexicons.py"]), mock.patch("builtins.print"):
                self.assertEqual(lexicons.main(), 0)
            return {path.name: path.read_bytes() for path in sorted(Path(directory).iterdir())}

        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            built = build(first)
            self.assertEqual(built, build(second))
        self.assertEqual(
            sorted(built),
            [
                "english_next_words.txt",
                "swipe_words_english.txt",
                "swipe_words_taigi_poj.txt",
                "swipe_words_taigi_tl.txt",
            ],
        )
        for data in built.values():
            self.assertTrue(data.startswith(b"# Generated by ios/tools/build_swipe_lexicons.py"))


if __name__ == "__main__":
    unittest.main()
