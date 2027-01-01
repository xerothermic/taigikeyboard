//! English words: which there are, how common each is, and which follow which.

use std::path::Path;

use mmap_host::MmapHandle;

use crate::error::TouchError;
use crate::vocabulary::{Builder, Entry, Vocabulary, WordPath};

/// The English words a swipe can write and what is known of their order.
pub struct English {
    /// The words.
    pub words: Vocabulary,
    pairs: Pairs,
}

impl English {
    /// Opens the word list and the word pairs
    /// (`ios/tools/build_swipe_lexicons.py` writes both).
    pub fn open(words: &Path, pairs: &Path) -> Result<Self, TouchError> {
        Ok(Self {
            words: read_words(MmapHandle::open_readonly(words)?.as_slice())?,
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

/// The word a contraction begins with: `don't` follows what `do` follows.
fn head(word: &str) -> &str {
    match word {
        "won't" => "will",
        "can't" => "can",
        "shan't" => "shall",
        "ain't" => "is",
        _ => match word.strip_suffix("n't") {
            Some(verb) => verb,
            None => word.split('\'').next().unwrap_or(word),
        },
    }
}

/// The word list: a word and its count on each line, lines with `#` aside.
fn read_words(list: &[u8]) -> Result<Vocabulary, TouchError> {
    let list =
        std::str::from_utf8(list).map_err(|_| TouchError::MalformedEnglish("words are no text"))?;
    let words = || {
        list.lines()
            .filter(|line| !line.starts_with('#') && !line.is_empty())
            .map(|line| {
                let (word, count) = line.split_once('\t')?;
                Some((word, count.parse::<u64>().ok()?))
            })
    };
    let (mut total, mut count_of_words) = (0u64, 0);
    for word in words() {
        let (_, count) = word.ok_or(TouchError::MalformedEnglish("a line is no word and count"))?;
        total += count;
        count_of_words += 1;
    }
    let mut vocabulary = Builder::with_capacity(count_of_words);
    for (word, count) in words().flatten() {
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

    fn open(words: &str, pairs: &[u8]) -> Result<English, TouchError> {
        let folder = tempfile::tempdir().unwrap();
        let (word_path, pair_path) = (folder.path().join("words"), folder.path().join("pairs"));
        std::fs::write(&word_path, words).unwrap();
        std::fs::write(&pair_path, pairs).unwrap();
        English::open(&word_path, &pair_path)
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
            ("yes", "it", 6_000),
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
