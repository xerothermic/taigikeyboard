//! English words: which there are, how common each is, and which follow which.

use std::path::Path;

use mmap_host::MmapHandle;

use crate::error::TouchError;
use crate::keyboard::{plain_letter, unit_of_letter};
use crate::vocabulary::{Builder, Entry, Vocabulary, WordPath};

/// The English words a swipe can write and what is known of their order.
pub struct English {
    /// The words.
    pub words: Vocabulary,
    /// How English words are spelled.
    pub spelling: Spelling,
    pairs: Pairs,
}

impl English {
    /// Opens the word list and the word pairs
    /// (`ios/tools/build_swipe_lexicons.py` writes both).
    pub fn open(words: &Path, pairs: &Path) -> Result<Self, TouchError> {
        let list = MmapHandle::open_readonly(words)?;
        let list = std::str::from_utf8(list.as_slice())
            .map_err(|_| TouchError::MalformedEnglish("words are no text"))?;
        Ok(Self {
            words: read_words(list)?,
            spelling: Spelling::of(lines(list).flatten().map(|(word, _)| word)),
            pairs: Pairs::open(MmapHandle::open_readonly(pairs)?)?,
        })
    }

    /// How much likelier `word` is after `previous` than anywhere:
    /// ln p(word | previous) − ln p(word), 0 after a word nothing is known of.
    pub fn gain(&self, previous: &str, word: &str) -> f32 {
        let previous = tail(&previous.to_lowercase().replace('\u{2019}', "'")).to_owned();
        if previous.is_empty() {
            return 0.0;
        }
        self.pairs.gain(&previous, head(&word.to_lowercase()))
    }
}

/// A vocabulary of the user's own words, such as the names of their contacts: one word in a
/// hundred typed is one of them, none likelier than another. An accented letter is typed on its
/// plain key (`José`); a word with any other letter is left out.
pub fn own_words<'a>(texts: impl Iterator<Item = &'a str>) -> Vocabulary {
    /// More than any address book needs.
    const MOST: usize = 20_000;
    let mut words: Vec<&str> = texts.flat_map(str::split_whitespace).collect();
    words.sort_unstable();
    words.dedup();
    words.truncate(MOST);
    let cost = (100.0 * words.len().max(1) as f32).ln();
    words
        .into_iter()
        .filter_map(|word| entry(word, cost))
        .collect()
}

/// A word the keyboard has learned from the one who types on it.
#[derive(Clone, Copy, Debug)]
pub struct Learned<'a> {
    /// The word the way they write it.
    pub written: &'a str,
    /// How often they used it.
    pub uses: u32,
    /// Whole days since they last did.
    pub days_unused: u32,
}

/// A vocabulary of learned words: each as likely as its uses make it among the words typed
/// lately, less so the longer ago the last one was.
pub fn learned_words<'a>(words: impl Iterator<Item = Learned<'a>>) -> Vocabulary {
    /// The words typed while the uses came together: some months of messages.
    const TYPED_MEANWHILE: f32 = 100_000.0;
    /// Days without a use that halve what the uses say.
    const HALVED_AFTER: f32 = 30.0;
    /// The least such a word costs, however often it is used: about what `people` does.
    const LEAST: f32 = 7.0;
    words
        .filter_map(|word| {
            let seldom = TYPED_MEANWHILE / word.uses.max(1) as f32;
            let faded = 1.0 + word.days_unused as f32 / HALVED_AFTER;
            entry(word.written, (seldom * faded).ln().max(LEAST))
        })
        .collect()
}

/// A word of the user's, typed on the plain keys of its letters. None where it has others.
fn entry(word: &str, cost: f32) -> Option<Entry> {
    let letters: String = word.chars().filter_map(plain_letter).collect();
    Some(Entry {
        path: WordPath::of_letters(&letters)?,
        cost,
        written: Some(word.into()),
    })
}

/// The word a contraction ends with, as the pair list spells it: `don't`
/// leads on like `not`.
fn tail(word: &str) -> &str {
    const ENDINGS: [(&str, &str); 7] = [
        ("n't", "not"),
        ("'m", "am"),
        ("'re", "are"),
        ("'s", "is"),
        ("'ll", "will"),
        ("'ve", "have"),
        ("'d", "would"),
    ];
    ENDINGS
        .iter()
        .find(|(ending, _)| word.ends_with(ending))
        .map_or(word, |(_, full)| full)
}

/// The word that follows what a contraction follows: `don't` stands where `do` does. One that
/// begins a clause stands where `they` does, not where its own first word does: `it` and `there`
/// stand elsewhere as well (`of it`, `over there`).
fn head(word: &str) -> &str {
    let verb = match word {
        "won't" => Some("will"),
        "can't" => Some("can"),
        "shan't" => Some("shall"),
        "ain't" => Some("is"),
        _ => word.strip_suffix("n't"),
    };
    verb.unwrap_or_else(|| match word.split_once('\'') {
        Some(("i" | "you" | "he" | "she" | "it" | "we" | "there" | "here" | "let", _)) => "they",
        Some((first, _)) => first,
        None => word,
    })
}

/// The word list: a word and its count on each line, lines with `#` aside.
fn lines(list: &str) -> impl Iterator<Item = Option<(&str, u64)>> {
    list.lines()
        .filter(|line| !line.starts_with('#') && !line.is_empty())
        .map(|line| {
            let (word, count) = line.split_once('\t')?;
            Some((word, count.parse().ok()?))
        })
}

fn read_words(list: &str) -> Result<Vocabulary, TouchError> {
    let (mut total, mut count_of_words) = (0u64, 0);
    for word in lines(list) {
        let (_, count) = word.ok_or(TouchError::MalformedEnglish("a line is no word and count"))?;
        total += count;
        count_of_words += 1;
    }
    let mut vocabulary = Builder::with_capacity(count_of_words);
    for (word, count) in lines(list).flatten() {
        let Some(path) = WordPath::of_letters(word) else {
            continue;
        };
        let is_plain = word.bytes().all(|byte| byte.is_ascii_lowercase());
        vocabulary.add(Entry {
            path,
            cost: -((count.max(1) as f64 / total as f64).ln()) as f32,
            written: (!is_plain).then(|| word.into()),
        });
    }
    Ok(vocabulary.finish())
}

/// How English words are spelled: how often each letter follows the two before it in the words of
/// a list, each word counted once. Tells `wug`, which may be a name, from `wgu`, a slip.
pub struct Spelling {
    /// −ln p of each letter after each two, by [`Self::place`].
    costs: Vec<f32>,
}

/// The letters a-z and the edge of a word.
const SYMBOLS: usize = 27;
const EDGE: usize = 26;

impl Spelling {
    /// The spelling of `words`; what is no letter a-z is passed over.
    pub fn of<'a>(words: impl Iterator<Item = &'a str>) -> Self {
        let mut counts = vec![0u32; SYMBOLS * SYMBOLS * SYMBOLS];
        for word in words {
            let letters = word.chars().filter_map(unit_of_letter).map(usize::from);
            let (mut first, mut second) = (EDGE, EDGE);
            for letter in letters.chain([EDGE]) {
                counts[Self::place(first, second, letter)] += 1;
                (first, second) = (second, letter);
            }
        }
        // A letter that was never seen after the two falls back on how it follows the one.
        let after_one = |second: usize, letter: usize| -> u32 {
            (0..SYMBOLS)
                .map(|first| counts[Self::place(first, second, letter)])
                .sum()
        };
        let mut costs = vec![0.0; counts.len()];
        for second in 0..SYMBOLS {
            let pairs: Vec<u32> = (0..SYMBOLS)
                .map(|letter| after_one(second, letter))
                .collect();
            let of_pairs = pairs.iter().sum::<u32>() as f32;
            for first in 0..SYMBOLS {
                let at = Self::place(first, second, 0);
                let after = &counts[at..at + SYMBOLS];
                let of_after = after.iter().sum::<u32>() as f32;
                for letter in 0..SYMBOLS {
                    let pair = (pairs[letter] as f32 + 1.0) / (of_pairs + SYMBOLS as f32);
                    let share =
                        (after[letter] as f32 + Self::BACKOFF * pair) / (of_after + Self::BACKOFF);
                    costs[at + letter] = -share.ln();
                }
            }
        }
        Self { costs }
    }

    /// How many sightings the pairs of letters count for among those after two letters.
    const BACKOFF: f32 = 5.0;

    fn place(first: usize, second: usize, letter: usize) -> usize {
        (first * SYMBOLS + second) * SYMBOLS + letter
    }

    /// −ln p of `letters` (a-z) as a word, or, without `whole`, as the beginning of one.
    pub fn cost(&self, letters: &str, whole: bool) -> f32 {
        let letters = letters.chars().filter_map(unit_of_letter).map(usize::from);
        let (mut first, mut second, mut cost) = (EDGE, EDGE, 0.0);
        for letter in letters.chain(whole.then_some(EDGE)) {
            cost += self.costs[Self::place(first, second, letter)];
            (first, second) = (second, letter);
        }
        cost
    }
}

/// What one word adds to or takes from the next: a hash table on disk, looked
/// up by binary search. Little-endian: `TKBG`, version u32, count u32, `count`
/// ascending u32 keys, `count` i16 gains in thousandths of a nat. A pair's key
/// is the hash of `previous next`, both lower case; the key of `previous `
/// alone holds the gain of every word never seen after it.
struct Pairs {
    file: MmapHandle,
    count: usize,
}

const PAIRS_MAGIC: &[u8] = b"TKBG";
const PAIRS_VERSION: u32 = 1;
const PAIRS_HEAD: usize = 12;

impl Pairs {
    fn open(file: MmapHandle) -> Result<Self, TouchError> {
        let bytes = file.as_slice();
        let head = bytes
            .get(..PAIRS_HEAD)
            .ok_or(TouchError::MalformedEnglish("pairs cut short"))?;
        if &head[..4] != PAIRS_MAGIC || number(head, 4) != PAIRS_VERSION {
            return Err(TouchError::MalformedEnglish("pairs of an unknown format"));
        }
        let count = number(head, 8) as usize;
        if count
            .checked_mul(6)
            .and_then(|size| size.checked_add(PAIRS_HEAD))
            != Some(bytes.len())
        {
            return Err(TouchError::MalformedEnglish(
                "pairs of another length than they say",
            ));
        }
        Ok(Self { file, count })
    }

    fn gain(&self, previous: &str, word: &str) -> f32 {
        let after = hash(HASH_START, previous.as_bytes());
        let after = hash(after, b" ");
        self.find(hash(after, word.as_bytes()))
            .or_else(|| self.find(after))
            .unwrap_or(0.0)
    }

    fn find(&self, key: u32) -> Option<f32> {
        let bytes = self.file.as_slice();
        let (mut low, mut high) = (0, self.count);
        while low < high {
            let middle = (low + high) / 2;
            match number(bytes, PAIRS_HEAD + 4 * middle).cmp(&key) {
                std::cmp::Ordering::Less => low = middle + 1,
                std::cmp::Ordering::Greater => high = middle,
                std::cmp::Ordering::Equal => {
                    let at = PAIRS_HEAD + 4 * self.count + 2 * middle;
                    return Some(
                        f32::from(i16::from_le_bytes([bytes[at], bytes[at + 1]])) / 1000.0,
                    );
                }
            }
        }
        None
    }
}

/// The little-endian u32 at `at`, which must lie within `bytes`.
fn number(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]])
}

const HASH_START: u32 = 0x811C_9DC5;

/// FNV-1a, going on from `state`.
fn hash(state: u32, bytes: &[u8]) -> u32 {
    bytes.iter().fold(state, |state, &byte| {
        (state ^ u32::from(byte)).wrapping_mul(0x0100_0193)
    })
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A pair file as the build tool writes it: gains of pairs, and of every
    /// other word after the first one of a pair (`("do", "", ...)`).
    pub(crate) fn pair_file(pairs: &[(&str, &str, i16)]) -> Vec<u8> {
        let mut rows: Vec<(u32, i16)> = pairs
            .iter()
            .map(|(previous, word, gain)| {
                (
                    hash(HASH_START, format!("{previous} {word}").as_bytes()),
                    *gain,
                )
            })
            .collect();
        rows.sort_unstable();
        let mut file = PAIRS_MAGIC.to_vec();
        file.extend(PAIRS_VERSION.to_le_bytes());
        file.extend((rows.len() as u32).to_le_bytes());
        file.extend(rows.iter().flat_map(|(key, _)| key.to_le_bytes()));
        file.extend(rows.iter().flat_map(|(_, gain)| gain.to_le_bytes()));
        file
    }

    pub(crate) fn open(words: &str, pairs: &[u8]) -> Result<English, TouchError> {
        let folder = tempfile::tempdir().unwrap();
        let (word_path, pair_path) = (folder.path().join("words"), folder.path().join("pairs"));
        std::fs::write(&word_path, words).unwrap();
        std::fs::write(&pair_path, pairs).unwrap();
        English::open(&word_path, &pair_path)
    }

    #[test]
    fn own_words_are_typed_on_their_plain_keys_and_written_as_they_are() {
        let own =
            own_words(["Jos\u{e9} Garc\u{ed}a", "Anna", "Anna", "\u{5c0f}\u{660e}"].into_iter());
        assert_eq!(own.len(), 3);
        for (letters, text) in [
            ("jose", "Jos\u{e9}"),
            ("garcia", "Garc\u{ed}a"),
            ("anna", "Anna"),
        ] {
            let (found, cost) = own.spelled(letters).next().unwrap();
            assert_eq!(found, text);
            assert!((cost - 400f32.ln()).abs() < 1e-2, "{cost}");
        }
        assert!(own_words(std::iter::empty()).is_empty());
    }

    #[test]
    fn a_learned_word_is_as_likely_as_its_uses_make_it() {
        let cost = |uses, days_unused| {
            let word = Learned {
                written: "Zo\u{eb}",
                uses,
                days_unused,
            };
            let learned = learned_words([word].into_iter());
            let (text, cost) = learned.spelled("zoe").next().unwrap();
            assert_eq!(text, "Zo\u{eb}");
            cost
        };
        for (uses, days_unused, share) in [
            (1, 0, 1e-5),
            (10, 0, 1e-4),
            // A month without a use halves it, three months leave a quarter.
            (1, 30, 0.5e-5),
            (10, 90, 0.25e-4),
        ] {
            let likely = (-cost(uses, days_unused)).exp();
            assert!((likely / share - 1.0).abs() < 1e-2, "{uses}: {likely}");
        }
        // However often it is used, the commonest words of the language stay ahead of it.
        assert_eq!(cost(100_000, 0), cost(1_000_000, 0));
        assert!(cost(1_000_000, 0) > 6.9);
        assert!(learned_words(std::iter::empty()).is_empty());
    }

    #[test]
    fn a_word_is_spelled_as_likely_as_its_letters_follow_each_other() {
        let words = ["banana", "bandana", "cabana", "band", "don't"];
        let spelling = Spelling::of(words.into_iter());
        for (likely, unlikely) in [("bana", "bnaa"), ("cana", "canb"), ("dont", "dotn")] {
            assert!(spelling.cost(likely, true) < spelling.cost(unlikely, true));
        }
        // Words end in `a`, not in `n`; what begins one may go on.
        assert!(spelling.cost("bana", true) < spelling.cost("banan", true));
        assert!(spelling.cost("banan", false) < spelling.cost("banan", true));
        // After any two letters the next one, or the end, is one of 27.
        let total: f32 = ('a'..='z')
            .map(|letter| (-spelling.cost(&format!("ba{letter}"), false)).exp())
            .sum::<f32>()
            + (-spelling.cost("ba", true)).exp();
        assert!((total - (-spelling.cost("ba", false)).exp()).abs() < 1e-5);
    }

    /// The vectors the build tool's own test has: both sides must agree.
    #[test]
    fn the_hash_is_fnv_1a() {
        assert_eq!(hash(HASH_START, b""), 0x811C_9DC5);
        assert_eq!(hash(HASH_START, b"a"), 0xE40C_292C);
        assert_eq!(hash(HASH_START, b"foobar"), 0xBF9C_F968);
    }

    #[test]
    fn words_come_with_their_share_of_all_counts() {
        let english = open(
            "# head\nthe\t600\ndon't\t300\nMonday\t100\n",
            &pair_file(&[]),
        )
        .unwrap();
        assert_eq!(english.words.len(), 3);
        assert!(english.words.size() > 0);
    }

    #[test]
    fn a_pair_gains_what_the_file_says_and_any_other_word_the_rest() {
        let pairs = [
            ("going", "to", 2_500),
            ("going", "", -700),
            ("want", "to", 1_000),
        ];
        let english = open("to\t1\n", &pair_file(&pairs)).unwrap();
        for (previous, word, gain) in [
            ("going", "to", 2.5),
            ("Going", "To", 2.5),
            ("going", "home", -0.7),
            ("want", "to", 1.0),
            ("want", "home", 0.0),
            ("unknown", "to", 0.0),
            ("", "to", 0.0),
        ] {
            assert_eq!(english.gain(previous, word), gain, "{previous} {word}");
        }
    }

    #[test]
    fn a_contraction_counts_as_the_words_it_is_made_of() {
        let pairs = [
            ("not", "know", 1_000),
            ("am", "going", 2_000),
            ("i", "do", 3_000),
            ("i", "can", 4_000),
            ("i", "will", 5_000),
            ("yes", "they", 6_000),
            ("of", "it", 7_000),
            ("what", "that", 8_000),
        ];
        let english = open("to\t1\n", &pair_file(&pairs)).unwrap();
        for (previous, word, gain) in [
            ("don't", "know", 1.0),
            ("don\u{2019}t", "know", 1.0),
            ("I'm", "going", 2.0),
            ("I", "don't", 3.0),
            ("I", "can't", 4.0),
            ("I", "won't", 5.0),
            ("yes", "it's", 6.0),
            ("yes", "there's", 6.0),
            ("of", "it", 7.0),
            ("of", "it's", 0.0),
            ("what", "that's", 8.0),
        ] {
            assert_eq!(english.gain(previous, word), gain, "{previous} {word}");
        }
    }

    #[test]
    fn damaged_data_is_refused() {
        let pairs = pair_file(&[("a", "b", 1)]);
        assert!(open("no count\n", &pairs).is_err());
        assert!(open("word\tmany\n", &pairs).is_err());
        for bytes in [
            &pairs[..3],
            &pairs[..11],
            &pairs[..pairs.len() - 1],
            &b"TKDB\x01\0\0\0\0\0\0\0"[..],
        ] {
            assert!(open("word\t1\n", bytes).is_err());
        }
        let mut huge = pairs.clone();
        huge[8..12].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(open("word\t1\n", &huge).is_err());
    }
}
