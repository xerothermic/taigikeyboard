//! The words a swipe can write, by the keys its path stops on.

use fst::raw::CompiledAddr;
use fst::{Map, MapBuilder};

use crate::keyboard::{unit_of_letter, O_DOT};

/// The longest path a word may have, in keys.
pub const MAX_KEYS: usize = 24;
/// Bits a unit takes in [`WordPath::code`].
const UNIT_BITS: u32 = 5;

/// The keys a word's path stops on. A doubled letter is one stop of the finger, so it is one key
/// here and a mark in `doubled`: `good` and `god` have the same keys.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct WordPath {
    /// Up to [`MAX_KEYS`] units, the first highest, each stored plus one.
    code: u128,
    /// Bit `i`: the letter of key `i` is written twice.
    doubled: u32,
}

impl WordPath {
    /// The path of `letters` (a-z in either case). Apostrophes and hyphens have no key and are
    /// passed over. None for what no swipe writes: one key only, more than [`MAX_KEYS`] keys, a
    /// letter three times in a row, any other character.
    pub fn of_letters(letters: &str) -> Option<Self> {
        let mut path = PathBuilder::default();
        for letter in letters.chars() {
            match unit_of_letter(letter) {
                Some(unit) => path.push(unit)?,
                None if matches!(letter, '\'' | '\u{2019}' | '-') => {}
                None => return None,
            }
        }
        path.finish()
    }

    /// The path of `letters` (a-z) over a key of its own for POJ's `o͘`, spelled `oo`. None as
    /// for [`Self::of_letters`], and for letters without `oo`.
    pub fn of_letters_with_o_dot_key(letters: &str) -> Option<Self> {
        let mut path = PathBuilder::default();
        let mut pieces = letters.split("oo");
        for letter in pieces.next()?.chars() {
            path.push(unit_of_letter(letter)?)?;
        }
        let mut has_o_dot = false;
        for piece in pieces {
            has_o_dot = true;
            path.push(O_DOT)?;
            for letter in piece.chars() {
                path.push(unit_of_letter(letter)?)?;
            }
        }
        path.finish().filter(|_| has_o_dot)
    }

    /// The path of a word whose keys were tapped one by one; None as for [`Self::of_letters`].
    pub(crate) fn of_taps(units: &[u8]) -> Option<Self> {
        let mut path = PathBuilder::default();
        for &unit in units {
            path.push(unit)?;
        }
        path.finish()
    }

    /// The path that stops on `units`, at most [`MAX_KEYS`] of them.
    pub(crate) fn of_units(units: &[u8]) -> Self {
        let mut path = Self::default();
        for (index, &unit) in units.iter().enumerate() {
            path = path.with(index, unit);
        }
        path
    }

    /// Number of keys.
    pub fn len(&self) -> usize {
        MAX_KEYS
            - self.code.trailing_zeros().min(MAX_KEYS as u32 * UNIT_BITS) as usize
                / UNIT_BITS as usize
    }

    /// Whether it has no key: only the default path.
    pub fn is_empty(&self) -> bool {
        self.code == 0
    }

    /// The unit of key `index`, which must be below [`Self::len`].
    pub fn unit(&self, index: usize) -> u8 {
        let shift = (MAX_KEYS - 1 - index) as u32 * UNIT_BITS;
        (self.code >> shift & 0x1F) as u8 - 1
    }

    /// Whether the letter of key `index` is written twice.
    pub(crate) fn is_doubled(&self, index: usize) -> bool {
        self.doubled >> index & 1 == 1
    }

    /// The path with `unit` as key `index`, where it had none.
    pub(crate) fn with(self, index: usize, unit: u8) -> Self {
        let shift = (MAX_KEYS - 1 - index) as u32 * UNIT_BITS;
        Self {
            code: self.code | u128::from(unit + 1) << shift,
            ..self
        }
    }

    /// The path with the letter of key `index` written twice.
    pub(crate) fn with_doubled(self, index: usize) -> Self {
        Self {
            doubled: self.doubled | 1 << index,
            ..self
        }
    }

    /// The letters written twice here and once in `other`, which has the same keys: a bit for
    /// each key.
    pub(crate) fn doubled_beyond(&self, other: &Self) -> u32 {
        self.doubled & !other.doubled
    }

    /// The units in order.
    pub fn units(&self) -> impl ExactSizeIterator<Item = u8> + '_ {
        (0..self.len()).map(|index| self.unit(index))
    }

    /// The letters it spells, lower case.
    pub fn letters(&self) -> String {
        let mut letters = String::with_capacity(2 * self.len());
        for (index, unit) in self.units().enumerate() {
            let letter = if unit == O_DOT {
                'o'
            } else {
                char::from(b'a' + unit)
            };
            letters.push(letter);
            if unit == O_DOT || self.is_doubled(index) {
                letters.push(letter);
            }
        }
        letters
    }
}

#[derive(Default)]
struct PathBuilder {
    path: WordPath,
    len: usize,
    last: Option<u8>,
}

impl PathBuilder {
    fn push(&mut self, unit: u8) -> Option<()> {
        if self.last == Some(unit) {
            let mark = 1 << (self.len - 1);
            if self.path.doubled & mark != 0 || unit == O_DOT {
                return None;
            }
            self.path.doubled |= mark;
            return Some(());
        }
        if self.len == MAX_KEYS {
            return None;
        }
        self.path = self.path.with(self.len, unit);
        self.len += 1;
        self.last = Some(unit);
        Some(())
    }

    fn finish(self) -> Option<WordPath> {
        (self.len > 1).then_some(self.path)
    }
}

/// One word of a vocabulary.
#[derive(Clone, Debug)]
pub struct Entry {
    /// The keys it stops on.
    pub path: WordPath,
    /// Negative natural logarithm of its probability.
    pub cost: f32,
    /// What it writes, where that is not simply its letters in lower case (`don't`, `Monday`).
    pub written: Option<Box<str>>,
}

/// A word as it is stored: 8 bytes.
#[derive(Clone, Copy)]
struct Stored {
    /// [`WordPath::doubled`], and [`LAST`] on the last word of a path.
    doubled: u32,
    cost: u16,
    /// Its place in `written` plus one; 0 for none.
    written: u16,
}

const LAST: u32 = 1 << 31;
/// Steps of a stored cost.
const COST_STEP: f32 = 1.0 / 2048.0;
/// A value of the map: the lowest cost of a path's words, then where they begin.
const PLACE_BITS: u32 = 32;

/// A word that can be written, by its place in a vocabulary.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct WordId(u32);

/// A set of words, found by the keys their paths stop on.
///
/// The paths are the keys of a finite-state map, which shares their beginnings and ends: about a
/// fifth of the size of a plain trie. Its values begin with the lowest cost of a path's words,
/// and the map moves the lowest value below a node up to the way into it, so a search knows on
/// its way down what the best word below costs.
pub struct Vocabulary {
    paths: Map<Vec<u8>>,
    words: Vec<Stored>,
    written: Vec<Box<str>>,
}

/// An entry on its way into a vocabulary: 24 bytes. All of them are in memory together, and a
/// phone's keyboard may take only so much. Sorted, the words of a path stand together, the
/// likeliest first.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Row {
    /// The halves of [`WordPath::code`], the upper one first.
    code: (u64, u64),
    cost: u16,
    doubled: u32,
    /// As in [`Stored`].
    written: u16,
}

/// Gathers the words of a [`Vocabulary`], in any order.
#[derive(Default)]
pub struct Builder {
    rows: Vec<Row>,
    written: Vec<Box<str>>,
}

impl Builder {
    /// A builder with room for `words` of them.
    pub fn with_capacity(words: usize) -> Self {
        Self {
            rows: Vec::with_capacity(words),
            written: Vec::new(),
        }
    }

    /// Takes a word in. One without a path or a cost is left out.
    pub fn add(&mut self, entry: Entry) {
        if entry.path.is_empty() || !entry.cost.is_finite() {
            return;
        }
        let written = match entry.written {
            // A word more than the table holds is written in its letters.
            Some(text) if self.written.len() < usize::from(u16::MAX) => {
                self.written.push(text);
                self.written.len() as u16
            }
            _ => 0,
        };
        self.rows.push(Row {
            code: ((entry.path.code >> 64) as u64, entry.path.code as u64),
            cost: stored_cost(entry.cost),
            doubled: entry.path.doubled,
            written,
        });
    }

    /// The vocabulary of the words taken in. Of words that write the same, the likeliest one
    /// stays.
    pub fn finish(self) -> Vocabulary {
        let Self { mut rows, written } = self;
        rows.sort_unstable();
        let text = |row: &Row| {
            usize::from(row.written)
                .checked_sub(1)
                .map(|index| &written[index])
        };
        let mut paths = MapBuilder::memory();
        let mut words: Vec<Stored> = Vec::with_capacity(rows.len());
        let mut keys = Vec::with_capacity(MAX_KEYS);
        for group in rows.chunk_by(|a, b| a.code == b.code) {
            let place = words.len();
            for (index, row) in group.iter().enumerate() {
                let is_repeat = group[..index]
                    .iter()
                    .any(|other| other.doubled == row.doubled && text(other) == text(row));
                if !is_repeat {
                    words.push(Stored {
                        doubled: row.doubled,
                        cost: row.cost,
                        written: row.written,
                    });
                }
            }
            if let Some(last) = words.last_mut() {
                last.doubled |= LAST;
            }
            let (upper, lower) = group[0].code;
            let path = WordPath {
                code: u128::from(upper) << 64 | u128::from(lower),
                doubled: 0,
            };
            keys.clear();
            keys.extend(path.units().map(|unit| unit + 1));
            let value = u64::from(words[place].cost) << PLACE_BITS | place as u64;
            // JUSTIFICATION: the paths come sorted and once each, and memory takes every write.
            paths.insert(&keys, value).expect("sorted, distinct paths");
        }
        words.shrink_to_fit();
        Vocabulary {
            paths: paths.into_map(),
            words,
            written,
        }
    }
}

impl FromIterator<Entry> for Vocabulary {
    fn from_iter<Entries: IntoIterator<Item = Entry>>(entries: Entries) -> Self {
        let entries = entries.into_iter();
        let mut words = Builder::with_capacity(entries.size_hint().0);
        entries.for_each(|entry| words.add(entry));
        words.finish()
    }
}

impl Default for Vocabulary {
    fn default() -> Self {
        Builder::default().finish()
    }
}

impl Vocabulary {
    /// Number of words.
    pub fn len(&self) -> usize {
        self.words.len()
    }

    /// Whether it holds no word.
    pub fn is_empty(&self) -> bool {
        self.words.is_empty()
    }

    /// Bytes it takes in memory, about.
    pub fn size(&self) -> usize {
        self.paths.as_fst().size()
            + self.words.len() * std::mem::size_of::<Stored>()
            + self
                .written
                .iter()
                .map(|text| text.len() + std::mem::size_of::<Box<str>>())
                .sum::<usize>()
    }

    /// What `word` writes; `path` is the path it was found under.
    pub fn text(&self, word: WordId, path: &WordPath) -> String {
        let stored = self.words[word.0 as usize];
        match usize::from(stored.written)
            .checked_sub(1)
            .and_then(|index| self.written.get(index))
        {
            Some(text) => text.to_string(),
            None => self.path(word, path).letters(),
        }
    }

    /// The path of `word` with its doubled letters; `path` is the one it was found under.
    pub(crate) fn path(&self, word: WordId, path: &WordPath) -> WordPath {
        WordPath {
            code: path.code,
            doubled: self.doubled(word),
        }
    }

    /// The words that `letters` (a-z) spell (`its` and `it's`), as they are written, with their
    /// costs, likeliest first.
    pub(crate) fn spelled(&self, letters: &str) -> impl Iterator<Item = (String, f32)> + '_ {
        let path = WordPath::of_letters(letters);
        path.into_iter().flat_map(|path| self.words_of(path))
    }

    /// The same for the keys they stop on.
    pub(crate) fn words_of(&self, path: WordPath) -> impl Iterator<Item = (String, f32)> + '_ {
        let mut place = Some(self.root());
        for unit in path.units() {
            place = place
                .and_then(|place| self.steps(place).find(|step| step.unit == unit))
                .map(|step| step.to);
        }
        place.into_iter().flat_map(move |place| {
            self.words_at(place)
                .filter(move |&(word, _)| self.path(word, &path) == path)
                .map(move |(word, cost)| (self.text(word, &path), cost))
        })
    }

    /// The words that stand at the beginning of `letters` (a-z), and those that go on from all
    /// of them.
    pub(crate) fn along(&self, letters: &str) -> Along {
        let mut along = Along {
            words: Vec::new(),
            longer: f32::INFINITY,
        };
        let (mut place, mut keys, mut doubled) = (self.root(), 0, 0);
        let mut last = None;
        for (index, letter) in letters.chars().enumerate() {
            let unit = unit_of_letter(letter);
            if unit.is_some() && unit == last {
                let mark = 1 << (keys - 1);
                if doubled & mark != 0 {
                    return along;
                }
                doubled |= mark;
            } else {
                let step = self.steps(place).find(|step| Some(step.unit) == unit);
                let Some(step) = step else {
                    return along;
                };
                (place, last, keys) = (step.to, unit, keys + 1);
            }
            let word = self
                .words_at(place)
                .find(|&(word, _)| self.doubled(word) == doubled);
            if let Some((_, cost)) = word {
                along.words.push((index + 1, cost));
            }
        }
        if keys > 0 {
            self.find_longer(place, doubled, keys, &mut along.longer);
        }
        along
    }

    /// Lowers `least` to the cost of a word at or below `place` that is longer than the `keys`
    /// keys on the way there with `doubled` of them written twice, if one costs less.
    fn find_longer(&self, place: Place, doubled: u32, keys: usize, least: &mut f32) {
        // The last letter may still come a second time.
        let last = 1 << (keys - 1);
        let goes_on = |word: u32, is_below: bool| {
            (word ^ doubled) & (last - 1) == 0
                && (word & last >= doubled & last)
                && (is_below || word & last != doubled & last)
        };
        let mut visit = vec![(place, 0.0, false)];
        while let Some((place, lowest, is_below)) = visit.pop() {
            if lowest >= *least {
                continue;
            }
            let word = self
                .words_at(place)
                .find(|&(word, _)| goes_on(self.doubled(word), is_below));
            if let Some((_, cost)) = word {
                *least = least.min(cost);
            }
            let from = visit.len();
            visit.extend(
                self.steps(place)
                    .map(|step| (step.to, step.lowest_cost, true)),
            );
            // The best one last: it is the next one visited.
            visit[from..].sort_unstable_by(|a, b| b.1.total_cmp(&a.1));
        }
    }

    fn doubled(&self, word: WordId) -> u32 {
        self.words[word.0 as usize].doubled & !LAST
    }

    pub(crate) fn root(&self) -> Place {
        Place {
            node: self.paths.as_fst().root().addr(),
            before: 0,
        }
    }

    /// The keys that go on from `place`.
    pub(crate) fn steps(&self, place: Place) -> impl Iterator<Item = Step> + '_ {
        let node = self.paths.as_fst().node(place.node);
        (0..node.len()).map(move |index| {
            let transition = node.transition(index);
            let before = place.before + transition.out.value();
            Step {
                unit: transition.inp - 1,
                lowest_cost: read_cost((before >> PLACE_BITS) as u16),
                to: Place {
                    node: transition.addr,
                    before,
                },
            }
        })
    }

    /// The words whose path ends at `place`, with their costs, likeliest first.
    pub(crate) fn words_at(&self, place: Place) -> impl Iterator<Item = (WordId, f32)> + '_ {
        let node = self.paths.as_fst().node(place.node);
        let start = node
            .is_final()
            .then(|| (place.before + node.final_output().value()) as u32);
        let mut next = start;
        std::iter::from_fn(move || {
            let index = next?;
            let word = self.words[index as usize];
            next = (word.doubled & LAST == 0).then_some(index + 1);
            Some((WordId(index), read_cost(word.cost)))
        })
    }
}

/// The words of a vocabulary along some letters.
pub(crate) struct Along {
    /// Those the first letters spell: how many letters, and what the likeliest of them costs.
    pub words: Vec<(usize, f32)>,
    /// What the likeliest word costs that all the letters begin and do not finish; infinite
    /// where none goes on from them.
    pub longer: f32,
}

/// Where a search stands: the keys so far, as a node of the map.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Place {
    node: CompiledAddr,
    /// The sum of the values on the way here.
    before: u64,
}

/// One more key.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Step {
    pub unit: u8,
    /// The lowest cost of a word at or below `to`.
    pub lowest_cost: f32,
    pub to: Place,
}

fn stored_cost(cost: f32) -> u16 {
    (cost / COST_STEP).clamp(0.0, f32::from(u16::MAX)) as u16
}

fn read_cost(stored: u16) -> f32 {
    f32::from(stored) * COST_STEP
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// The words of `list` at their costs.
    pub(crate) fn vocabulary(list: &[(&str, f32)]) -> Vocabulary {
        list.iter().map(|&(word, cost)| entry(word, cost)).collect()
    }

    fn entry(word: &str, cost: f32) -> Entry {
        let written = word.bytes().any(|byte| !byte.is_ascii_lowercase());
        Entry {
            path: WordPath::of_letters(word).expect("a word with a path"),
            cost,
            written: written.then(|| word.into()),
        }
    }

    /// Every word, with its path and cost, by walking the whole map.
    fn all(vocabulary: &Vocabulary) -> Vec<(String, f32)> {
        fn visit(
            vocabulary: &Vocabulary,
            place: Place,
            path: WordPath,
            depth: usize,
            all: &mut Vec<(String, f32)>,
        ) {
            for (word, cost) in vocabulary.words_at(place) {
                all.push((vocabulary.text(word, &path), cost));
            }
            for step in vocabulary.steps(place) {
                let before = all.len();
                visit(
                    vocabulary,
                    step.to,
                    path.with(depth, step.unit),
                    depth + 1,
                    all,
                );
                let lowest = all[before..]
                    .iter()
                    .map(|(_, cost)| *cost)
                    .fold(f32::INFINITY, f32::min);
                assert_eq!(step.lowest_cost, lowest, "the bound is the best word below");
            }
        }
        let mut words = Vec::new();
        visit(
            vocabulary,
            vocabulary.root(),
            WordPath::default(),
            0,
            &mut words,
        );
        words
    }

    #[test]
    fn a_path_has_each_stop_once() {
        let path = |word| WordPath::of_letters(word).unwrap();
        assert_eq!(path("good").units().collect::<Vec<_>>(), [6, 14, 3]);
        assert_eq!(path("good").letters(), "good");
        assert_eq!(path("god").letters(), "god");
        assert_ne!(path("good"), path("god"));
        assert_eq!(path("Don't").letters(), "dont");
        assert_eq!(path("e-mail").len(), 5);
    }

    #[test]
    fn what_no_swipe_writes_has_no_path() {
        for word in ["", "a", "aa", "'", "xxx", "caf\u{e9}", "a1", "a b"] {
            assert_eq!(WordPath::of_letters(word), None, "{word}");
        }
        let longest = "ab".repeat(MAX_KEYS / 2);
        assert_eq!(WordPath::of_letters(&longest).unwrap().len(), MAX_KEYS);
        assert_eq!(WordPath::of_letters(&longest).unwrap().letters(), longest);
        assert_eq!(WordPath::of_letters(&format!("{longest}a")), None);
    }

    #[test]
    fn letters_are_written_twice_one_by_one() {
        let path = |word| WordPath::of_letters(word).unwrap();
        assert_eq!(path("hoki").with_doubled(1), path("hooki"));
        assert_eq!(path("hookki").doubled_beyond(&path("hooki")), 1 << 2);
        assert_eq!(path("hooki").doubled_beyond(&path("hokki")), 1 << 1);
        assert_eq!(path("hooki").doubled_beyond(&path("hookki")), 0);
    }

    #[test]
    fn the_o_dot_key_writes_oo() {
        let path = |word| WordPath::of_letters_with_o_dot_key(word);
        assert_eq!(path("hoo").unwrap().units().collect::<Vec<_>>(), [7, O_DOT]);
        assert_eq!(path("hoo").unwrap().letters(), "hoo");
        assert_eq!(path("thookha").unwrap().letters(), "thookha");
        assert_eq!(path("ho"), None, "no oo in it");
        assert_eq!(path("oo"), None, "one key is a tap");
    }

    #[test]
    fn words_on_the_same_keys_are_found_together_the_likeliest_first() {
        let words = vocabulary(&[("well", 6.0), ("we'll", 7.5), ("wel", 9.0), ("its", 4.0)]);
        let spelled = |letters| words.spelled(letters).collect::<Vec<_>>();
        let both = [("well".to_owned(), 6.0), ("we'll".to_owned(), 7.5)];
        assert_eq!(spelled("well"), both);
        assert_eq!(spelled("wel"), [("wel".to_owned(), 9.0)]);
        for letters in ["", "we", "wells", "welll"] {
            assert_eq!(spelled(letters), [], "{letters}");
        }
    }

    #[test]
    fn words_come_back_as_they_went_in() {
        let list = [
            ("good", 2.0),
            ("god", 5.0),
            ("gods", 7.0),
            ("don't", 1.0),
            ("dont", 9.0),
            ("Monday", 3.5),
        ];
        let words = vocabulary(&list);
        assert_eq!(words.len(), list.len());
        let mut found = all(&words);
        found.sort_by(|a, b| a.0.cmp(&b.0));
        let mut expected = list.map(|(word, cost)| (word.to_owned(), cost)).to_vec();
        expected.sort_by(|a, b| a.0.cmp(&b.0));
        assert_eq!(found, expected);
    }

    #[test]
    fn of_words_on_one_path_the_likeliest_comes_first_and_repeats_go() {
        let words = vocabulary(&[("hoo", 6.0), ("ho", 4.0), ("hoo", 5.0), ("ho", 8.0)]);
        assert_eq!(
            all(&words),
            [("ho".to_owned(), 4.0), ("hoo".to_owned(), 5.0)]
        );
    }

    #[test]
    fn costs_beyond_the_scale_stay_in_order_of_arrival_at_its_end() {
        let words = vocabulary(&[("ab", 1_000.0), ("cd", -1.0)]);
        let found = all(&words);
        assert!(found[0].1 > 31.0 && found[0].1 <= 32.0);
        assert_eq!(found[1].1, 0.0);
    }

    #[test]
    fn words_are_found_along_letters_that_go_on() {
        let words = vocabulary(&[
            ("ta", 3.0),
            ("tai", 5.0),
            ("taigi", 8.0),
            ("ho", 4.0),
            ("hoo", 6.0),
            ("hook", 7.0),
        ]);
        let along = |letters| {
            let along = words.along(letters);
            (along.words, along.longer)
        };
        let none = f32::INFINITY;
        assert_eq!(along("taik"), (vec![(2, 3.0), (3, 5.0)], none));
        assert_eq!(along("tai"), (vec![(2, 3.0), (3, 5.0)], 8.0));
        assert_eq!(along("t"), (vec![], 3.0));
        // A letter typed twice is another word than the letter typed once, and goes on from it.
        assert_eq!(along("ho"), (vec![(2, 4.0)], 6.0));
        assert_eq!(along("hoo"), (vec![(2, 4.0), (3, 6.0)], 7.0));
        assert_eq!(along("hok"), (vec![(2, 4.0)], none));
        for letters in ["", "x", "taa", "hooo", "ta1"] {
            assert_eq!(along(letters).1, none, "{letters}");
        }
    }

    #[test]
    fn nothing_is_a_vocabulary_too() {
        assert!(Vocabulary::default().is_empty());
        assert!(all(&Vocabulary::default()).is_empty());
    }
}
