//! The dictionary by its toneless readings, for typing that writes a whole
//! word at once (`engine/touch`): which readings there are to write, how
//! likely each is, and how the word before changes that.
//!
//! A reading is what the fused, toneless key of a word spells in the letters
//! a-z (`taiuan` for 臺灣 / Tâi-uân); it stands for every word with that key.
//! Its probability is theirs together, on the sentence walk's scale: the
//! corpus unigram (`walker_cost`) and, after a known word, the walker's bigram
//! with absolute discounting (`docs/architecture/bigram-lm-roadmap.md` D6).

use phonetics::{InputMode, KeyFamily, HANJI_KEY_PREFIX};

use crate::continuous::sentence_filter;
use crate::dictionary_reader::{BigramContinuations, DictionaryReader, Filter};
use crate::error::LexiconError;
use crate::handle::EngineHandle;
use crate::prefix_index::PrefixIndex;
use crate::syllable_inventory::SyllableInventory;

/// The word a reading follows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PreviousWord {
    /// A word the user settled on.
    Written {
        /// Its Hanji.
        hanji: String,
        /// Its canonical TL reading.
        tl: String,
    },
    /// Letters a-z still open: any word they may be. Where several words were
    /// typed in one run, the last one counts (`guabeh` → `beh`).
    Open(String),
}

/// Words of an open previous reading that count; the rest are too unlikely to
/// matter.
const OPEN_WORDS: usize = 8;
/// Letters a word of an open run has at most.
const LONGEST_WORD: usize = 24;
/// Bounds of a gain, in nats: the bigram sharpens the order of the readings,
/// it does not overrule what was typed.
const GAIN: std::ops::RangeInclusive<f64> = -3.0..=9.0;

/// Shows `visit` every reading of `mode` with its cost (−ln p), in no
/// particular order: the words the sentence walk may use under
/// `enabled_sources_bitmask`, then every syllable of the inventory, at the
/// price of a word the corpus never saw. A syllable that is a word comes
/// twice; the lower cost counts. One reading at a time, because a list of all
/// hundred thousand weighs on a phone's keyboard.
pub fn for_each_reading(
    mode: InputMode,
    enabled_sources_bitmask: u32,
    visit: impl FnMut(&str, f32),
) -> Result<(), LexiconError> {
    with_source(mode, enabled_sources_bitmask, |source| {
        source.for_each_reading(visit);
    })
}

/// How much likelier each of `readings` is after `previous` than anywhere:
/// ln p(reading | previous) − ln p(reading), 0 where nothing is known.
pub fn gains_after(
    previous: &PreviousWord,
    readings: &[String],
    mode: InputMode,
    enabled_sources_bitmask: u32,
) -> Result<Vec<f32>, LexiconError> {
    with_source(mode, enabled_sources_bitmask, |source| {
        source.gains_after(previous, readings)
    })
}

fn with_source<R>(
    mode: InputMode,
    enabled_sources_bitmask: u32,
    answer: impl FnOnce(&Source<'_>) -> R,
) -> Result<R, LexiconError> {
    EngineHandle::with_state(|state| match (&state.prefix_index, &state.dictionary) {
        (Some(index), Some(dictionary)) => Ok(answer(&Source::new(
            index,
            dictionary,
            state.syllable_inventory.as_ref(),
            mode,
            enabled_sources_bitmask,
        ))),
        _ => Err(LexiconError::NotInitialized),
    })
}

/// The dictionary as one input mode sees it under the user's switches.
struct Source<'a> {
    index: &'a PrefixIndex,
    dictionary: &'a DictionaryReader,
    syllables: Option<&'a SyllableInventory>,
    family: KeyFamily,
    filter: Filter,
}

impl<'a> Source<'a> {
    fn new(
        index: &'a PrefixIndex,
        dictionary: &'a DictionaryReader,
        syllables: Option<&'a SyllableInventory>,
        mode: InputMode,
        enabled_sources_bitmask: u32,
    ) -> Self {
        Self {
            index,
            dictionary,
            syllables,
            family: KeyFamily::for_input_mode(mode),
            filter: sentence_filter(Filter::from_enabled_bitmask(enabled_sources_bitmask)),
        }
    }

    fn for_each_reading(&self, mut visit: impl FnMut(&str, f32)) {
        let unseen = f64::from(self.dictionary.walker_model().cost_of_count(0)) / 1000.0;
        let mut add = |reading: &str, words: &Words<'_>| {
            if !words.0.is_empty() {
                // A word without Hanji has no price of its own.
                let cost = (-words.probability().ln()).min(unseen);
                visit(reading, cost as f32);
            }
        };
        let mut current = String::new();
        let mut words = Words::default();
        self.index
            .for_each_fused_reading(self.family, |reading, rowid| {
                if reading != current {
                    add(&current, &words);
                    words.0.clear();
                    current.clear();
                    current.push_str(reading);
                }
                words.add(rowid, self);
            });
        add(&current, &words);
        if let Some(syllables) = self.syllables {
            syllables.for_each_toneless(self.family, |syllable| visit(syllable, unseen as f32));
        }
    }

    fn gains_after(&self, previous: &PreviousWord, readings: &[String]) -> Vec<f32> {
        let previous = self.previous_words(previous);
        if previous
            .iter()
            .all(|(_, continuations)| continuations.is_none())
        {
            return vec![0.0; readings.len()];
        }
        let gain = |reading: &String| {
            let words = self.words_of(reading);
            if words.0.is_empty() {
                return 0.0;
            }
            let after: f64 = previous
                .iter()
                .map(|(share, continuations)| {
                    share * words.probability_after(continuations.as_ref(), self.dictionary)
                })
                .sum();
            let gain = (after / words.probability()).ln();
            gain.clamp(*GAIN.start(), *GAIN.end()) as f32
        };
        readings.iter().map(gain).collect()
    }

    /// The words of one reading that the switches let through.
    fn words_of(&self, reading: &str) -> Words<'a> {
        let mut words = Words::default();
        for rowid in self
            .index
            .lookup_exact(&format!("{}{reading}", self.family.prefix()))
        {
            words.add(rowid, self);
        }
        words
    }

    /// The words at the end of `letters`, cut into words the likeliest way.
    fn last_words(&self, letters: &str) -> Words<'a> {
        if !letters.is_ascii() {
            return Words::default();
        }
        // By end: the lowest cost of cutting the letters up to there, and the
        // words of its last piece.
        let mut cuts: Vec<Option<(f64, Words<'a>)>> = vec![Some((0.0, Words::default()))];
        for end in 1..=letters.len() {
            let pieces = (end.saturating_sub(LONGEST_WORD)..end).filter_map(|start| {
                let (before, _) = cuts[start].as_ref()?;
                let words = self.words_of(&letters[start..end]);
                (!words.0.is_empty()).then(|| (before - words.probability().ln(), words))
            });
            let best = pieces.min_by(|a, b| a.0.total_cmp(&b.0));
            cuts.push(best);
        }
        cuts.pop()
            .flatten()
            .map_or_else(Words::default, |cut| cut.1)
    }

    /// The words `previous` may be: each one's share and continuations.
    fn previous_words(&self, previous: &PreviousWord) -> Vec<(f64, Option<BigramContinuations>)> {
        match previous {
            PreviousWord::Written { hanji, tl } => self
                .index
                .lookup_exact(&format!("{HANJI_KEY_PREFIX}{hanji}"))
                .into_iter()
                .find(|&rowid| {
                    self.dictionary
                        .record_ref(rowid)
                        .is_some_and(|record| record.tl == tl)
                })
                .map(|rowid| (1.0, self.dictionary.bigram_continuations(rowid)))
                .into_iter()
                .collect(),
            PreviousWord::Open(letters) => {
                let mut words = self.last_words(letters);
                words.0.sort_by_key(|word| word.cost);
                words.0.truncate(OPEN_WORDS);
                let total = words.probability();
                words
                    .0
                    .iter()
                    .map(|word| {
                        let share = word.probability() / total;
                        (share, self.dictionary.bigram_continuations(word.rowid))
                    })
                    .collect()
            }
        }
    }
}

/// The words one reading stands for, each once: spellings of one word
/// (`tshut--lâi`, `tshut-lâi`) have its Hanji and its cost.
#[derive(Default)]
struct Words<'a>(Vec<Word<'a>>);

struct Word<'a> {
    rowid: u32,
    hanji: Option<&'a str>,
    /// −ln p in milli-nats.
    cost: u16,
}

impl Word<'_> {
    fn probability(&self) -> f64 {
        (-f64::from(self.cost) / 1000.0).exp()
    }
}

impl<'a> Words<'a> {
    /// Takes the record in when the switches let it through.
    fn add(&mut self, rowid: u32, source: &Source<'a>) {
        let Some(record) = source.dictionary.record_ref(rowid) else {
            return;
        };
        let (hanji, cost) = (record.hanji, record.walker_cost);
        if DictionaryReader::passes_filter(record.bitmask, record.kautian_subtag, &source.filter)
            && !self
                .0
                .iter()
                .any(|word| word.cost == cost && word.hanji == hanji)
        {
            self.0.push(Word { rowid, hanji, cost });
        }
    }

    fn probability(&self) -> f64 {
        self.0.iter().map(Word::probability).sum()
    }

    /// Their probability after the word `continuations` belong to. Without
    /// any, the words keep their own price.
    fn probability_after(
        &self,
        continuations: Option<&BigramContinuations>,
        dictionary: &DictionaryReader,
    ) -> f64 {
        let Some(continuations) = continuations else {
            return self.probability();
        };
        let discount = dictionary.walker_model().bigram_discount();
        let total = f64::from(continuations.total);
        let held_back = discount * f64::from(continuations.distinct) / total;
        self.0
            .iter()
            .map(|word| {
                let count = dictionary.bigram_pair_count(continuations, word.rowid);
                let seen = (f64::from(count) - discount).max(0.0) / total;
                seen + held_back * word.probability()
            })
            .sum()
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;

    use test_support::{
        build_tkdb_with_bigrams, fst_entry, production_artifact, write_fst_set, write_temp,
        TkdbBigrams, TkdbModel, TkdbRow, TKDB_VERSION,
    };

    use super::*;
    use crate::dictionary_reader::TAIHOA_BIT;

    const TAIGITV: u16 = 1 << 1;
    /// A dictionary whose words a sentence uses only when it is switched on.
    const STTI: u16 = 1 << 7;
    const EVERYTHING: u32 = u32::MAX;

    struct Fixture {
        index: PrefixIndex,
        dictionary: DictionaryReader,
        syllables: SyllableInventory,
    }

    impl Fixture {
        fn source(&self, mode: InputMode, sources: u32) -> Source<'_> {
            Source::new(
                &self.index,
                &self.dictionary,
                Some(&self.syllables),
                mode,
                sources,
            )
        }

        fn readings(&self, mode: InputMode, sources: u32) -> HashMap<String, f32> {
            let mut lowest = HashMap::new();
            self.source(mode, sources)
                .for_each_reading(|reading, cost| {
                    let slot = lowest.entry(reading.to_owned()).or_insert(cost);
                    *slot = slot.min(cost);
                });
            lowest
        }

        fn gains(&self, previous: &PreviousWord, readings: &[&str]) -> Vec<f32> {
            let readings: Vec<String> = readings.iter().map(|&reading| reading.into()).collect();
            self.source(InputMode::Tl, EVERYTHING)
                .gains_after(previous, &readings)
        }
    }

    fn fixture() -> Fixture {
        let row = |bitmask, walker_cost, hanji, tl| TkdbRow {
            bitmask,
            frequency: 1,
            syllable_count: Some(1),
            kautian_subtag: Some(0),
            walker_cost: Some(walker_cost),
            hanji,
            tl,
        };
        let rows = [
            row(TAIGITV, 3_000, "有", "ū"),
            row(TAIGITV, 2_000, "的", "ê"),
            row(TAIHOA_BIT, 3_500, "鞋", "ê"),
            row(TAIGITV, 4_000, "出來", "tshut--lâi"),
            row(TAIGITV, 4_000, "出來", "tshut-lâi"),
            row(STTI, 5_000, "八", "pueh"),
            row(TAIGITV, 65_534, "", "a--a"),
        ];
        // 有 → {的 411, 鞋 2, 出來 7}.
        let bigrams = TkdbBigrams {
            discount: 0.75,
            word_of_row: vec![Some(0), Some(1), Some(2), Some(3), Some(3), None, None],
            pairs: vec![(0, 3, 7), (0, 1, 411), (0, 2, 2)],
        };
        let entries = [
            ("tl:u", 1),
            ("tl:u7", 1),
            ("hanzi:有", 1),
            ("tl:e", 2),
            ("tl:e5", 2),
            ("tl:e", 3),
            ("tl:tshutlai", 4),
            ("tl:tshut4lai5", 4),
            ("tl:tshutlai", 5),
            ("poj:chhutlai", 4),
            ("poj:chhutlai", 5),
            ("tl:pueh", 6),
            ("tl:aa", 7),
            ("tlabbrev:tl", 4),
            ("tps:ㄨ", 1),
        ];
        let syllables = ["tl:lai", "tl:lai5", "tl:tshut", "tl:u", "poj:chhut"];
        let open_index = |entries: &[(&str, u32)]| {
            let entries = entries.iter().map(|(key, row)| fst_entry(b"", key, *row));
            PrefixIndex::open(&write_fst_set("readings.fst", entries.collect())).unwrap()
        };
        let dictionary =
            build_tkdb_with_bigrams(b"TKDB", TKDB_VERSION, &rows, TkdbModel::default(), &bigrams);
        Fixture {
            index: open_index(&entries),
            dictionary: DictionaryReader::open(&write_temp("readings.bin", &dictionary)).unwrap(),
            syllables: SyllableInventory::open(&write_fst_set(
                "readings-syllables.fst",
                syllables.map(|key| key.as_bytes().to_vec()).to_vec(),
            ))
            .unwrap(),
        }
    }

    /// −ln((0 + 10) / (3,627,713 + 10 × 167,922)), the fixture's model.
    const UNSEEN: f32 = 13.183;

    #[track_caller]
    fn assert_close(found: f32, expected: f64) {
        assert!(
            (f64::from(found) - expected).abs() < 2e-3,
            "{found} {expected}"
        );
    }

    #[test]
    fn a_reading_costs_what_its_words_cost_together() {
        let readings = fixture().readings(InputMode::Tl, EVERYTHING);
        assert_close(readings["u"], 3.0);
        assert_close(readings["e"], -((-2f64).exp() + (-3.5f64).exp()).ln());
        assert_close(readings["tshutlai"], 4.0);
        assert_close(readings["pueh"], 5.0);
    }

    #[test]
    fn what_the_corpus_never_saw_has_the_price_of_that() {
        let readings = fixture().readings(InputMode::Tl, EVERYTHING);
        for unseen in ["aa", "lai", "tshut"] {
            assert_close(readings[unseen], f64::from(UNSEEN));
        }
        assert_eq!(readings.len(), 7, "{readings:?}");
    }

    #[test]
    fn a_mode_has_the_readings_of_its_own_spelling() {
        let readings = fixture().readings(InputMode::Poj, EVERYTHING);
        assert_eq!(readings.len(), 2, "{readings:?}");
        assert_close(readings["chhutlai"], 4.0);
        assert_close(readings["chhut"], f64::from(UNSEEN));
    }

    #[test]
    fn a_dictionary_switched_off_gives_no_words_but_those_sentences_may_use() {
        let fixture = fixture();
        let readings = fixture.readings(InputMode::Tl, u32::from(TAIGITV));
        assert!(!readings.contains_key("pueh"));
        assert_close(readings["e"], -((-2f64).exp() + (-3.5f64).exp()).ln());
        let none = fixture.readings(InputMode::Tl, 0);
        assert!(!none.contains_key("e"), "{none:?}");
    }

    #[test]
    fn a_word_makes_what_followed_it_in_the_corpus_likelier() {
        let fixture = fixture();
        let after = PreviousWord::Written {
            hanji: "有".to_owned(),
            tl: "ū".to_owned(),
        };
        // C = 420 tokens after 有, of 3 words; 0.75 of each word's count is
        // held back and shared out by the words' own probabilities.
        let held_back = 0.75 * 3.0 / 420.0;
        let (e, shoe, out) = ((-2f64).exp(), (-3.5f64).exp(), (-4f64).exp());
        let e_after = (411.0 - 0.75) / 420.0 + (2.0 - 0.75) / 420.0 + held_back * (e + shoe);
        let out_after = (7.0 - 0.75) / 420.0 + held_back * out;
        let gains = fixture.gains(&after, &["e", "tshutlai", "pueh", "nothing"]);
        assert_close(gains[0], (e_after / (e + shoe)).ln());
        assert_close(gains[1], (out_after / out).ln());
        assert_eq!(gains[2..], [-3.0, 0.0], "never after it, and no word");
    }

    #[test]
    fn an_open_reading_counts_as_the_words_it_may_be() {
        let fixture = fixture();
        let after = |reading: &str| PreviousWord::Open(reading.to_owned());
        let written = PreviousWord::Written {
            hanji: "有".to_owned(),
            tl: "ū".to_owned(),
        };
        let readings = ["e", "tshutlai"];
        assert_eq!(
            fixture.gains(&after("u"), &readings),
            fixture.gains(&written, &readings),
            "有 is the one word of this reading"
        );
        assert_eq!(
            fixture.gains(&after("tshutlaieu"), &readings),
            fixture.gains(&written, &readings),
            "the last word of the run"
        );
        // Nothing is known of what follows these.
        for reading in ["e", "xyz", "xu", "", "ū"] {
            assert_eq!(fixture.gains(&after(reading), &readings), [0.0, 0.0]);
        }
    }

    #[test]
    fn a_word_is_its_hanji_and_its_reading() {
        let other = PreviousWord::Written {
            hanji: "有".to_owned(),
            tl: "iú".to_owned(),
        };
        assert_eq!(fixture().gains(&other, &["e"]), [0.0]);
    }

    /// The shipped dictionary: 食 is often followed by 飯.
    #[test]
    fn the_shipped_dictionary_has_readings_and_gains() {
        let open = |name| production_artifact(name);
        let (index, dictionary, syllables) = (
            PrefixIndex::open(&open("dictionary.fst")).unwrap(),
            DictionaryReader::open(&open("dictionary.bin")).unwrap(),
            SyllableInventory::open(&open("syllables.fst")).unwrap(),
        );
        for (mode, i, word, rice) in [
            (InputMode::Tl, "gua", "tsiah", "png"),
            (InputMode::Poj, "goa", "chiah", "png"),
        ] {
            let source = Source::new(&index, &dictionary, Some(&syllables), mode, EVERYTHING);
            let mut count = 0;
            source.for_each_reading(|reading, cost| {
                count += 1;
                assert!(!reading.is_empty(), "{cost}");
                assert!(reading.bytes().all(|byte| byte.is_ascii_lowercase()));
                assert!(cost.is_finite() && cost > 0.0, "{reading} {cost}");
            });
            assert!(count > 100_000, "{count}");
            let after = PreviousWord::Open(word.to_owned());
            let next = [rice.to_owned(), "hue".to_owned()];
            let gains = source.gains_after(&after, &next);
            assert!(gains[0] > 1.0 && gains[0] > gains[1], "{gains:?}");
            // `atsiah` is a word as well, but `gua tsiah` is the likelier cut.
            let run = PreviousWord::Open(format!("{i}{word}"));
            assert_eq!(source.gains_after(&run, &next), gains);
        }
    }
}
