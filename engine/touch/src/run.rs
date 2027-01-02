//! Letters typed in one run, read as Taigi: several words without a space between them, the last
//! one often unfinished, and each key maybe hit beside the one meant.
//!
//! The line is noisy as in [`taps`](crate::taps), but where one word ends and the next begins is
//! not known either, so this search goes along the touches: after each of them it keeps the ways
//! to read the touches so far that may still come out on top.

use std::collections::HashMap;

use crate::keyboard::{unit_of_letter, Keyboard, O_DOT, UNIT_COUNT};
use crate::taigi::TaigiWords;
use crate::taps::{slip, Tap};
use crate::vocabulary::{Place, WordPath, MAX_KEYS};

/// How much more than the best one a reading may cost and still be followed up.
const BEAM: f32 = 10.0;
/// The most readings followed up.
const WIDTH: usize = 200;
/// The most of them that are at the same letters of a word and differ in the words before, and
/// the most that are between two words.
const SAME_LETTERS: usize = 4;
const BETWEEN_WORDS: usize = 8;
/// What it costs to stop inside a word, on top of the likeliest word it can become.
const STOPPED: f32 = 3.0;
/// The most that are looked at of the readings that stop inside a word. Which of its letters such a
/// word writes twice takes a while to find out.
const UNFINISHED: usize = 4;
/// The most spellings answered.
const MOST_SPELLINGS: usize = 24;

/// One touch of a run, by what it says about every key.
pub(crate) struct Touch {
    costs: [f32; UNIT_COUNT],
    /// Without a place its letter is the one meant.
    is_placed: bool,
}

impl Touch {
    /// What is known of `tap`, which typed a letter of `keyboard`.
    pub fn new(tap: &Tap, keyboard: &Keyboard) -> Self {
        let is_placed = tap.at.is_some();
        let costs = if is_placed {
            tap.key_costs(keyboard).0
        } else {
            let mut costs = [f32::INFINITY; UNIT_COUNT];
            if let Some(unit) = tap.unit {
                costs[usize::from(unit)] = 0.0;
            }
            costs
        };
        Self { costs, is_placed }
    }

    /// Whether it is known where it was.
    pub fn is_placed(&self) -> bool {
        self.is_placed
    }

    /// What it costs when the key of `unit` was meant.
    pub fn cost_as(&self, unit: u8) -> f32 {
        self.costs[usize::from(unit)]
    }
}

/// What the touches of a run may have been meant to write.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Spelling {
    /// The letters, `oo` for `o͘`.
    pub letters: String,
    /// As −ln p, up to what all readings of the run have in common.
    pub cost: f32,
    /// Whether the last word is all there.
    pub is_finished: bool,
}

/// A reading of the touches so far.
#[derive(Clone, Copy)]
struct Reading {
    /// Where the letters of the word begun lead to, and the least a word costs that is there or
    /// further on.
    place: Place,
    lowest: f32,
    /// These letters; one touched twice is written twice.
    path: WordPath,
    keys: usize,
    /// Those of them, a bit for each, that are known to be meant, and so how often.
    known: u32,
    /// Whether the last one was left out. Then nothing else went wrong in the same place.
    is_behind_gap: bool,
    cost: f32,
    /// The words before, by their place in [`Reader::said`]; 0 for none.
    before: usize,
}

impl Reading {
    /// The least a reading costs that goes on from here.
    fn bound(&self) -> f32 {
        self.cost + self.lowest
    }

    /// Whether the last letter may have been touched once more.
    fn may_be_doubled(&self) -> bool {
        self.keys > 0 && !self.is_behind_gap && !self.path.is_doubled(self.keys - 1)
    }
}

/// Readings that may still come out on top.
struct Beam {
    readings: Vec<Reading>,
    /// What a reading costs at least that may not.
    limit: f32,
    /// What the word costs at least that follows a finished one.
    next_word: f32,
}

impl Beam {
    fn new(next_word: f32) -> Self {
        Self {
            readings: Vec::new(),
            limit: f32::INFINITY,
            next_word,
        }
    }

    fn add(&mut self, reading: Reading) {
        let bound = reading.bound();
        if bound < self.limit {
            self.limit = self.limit.min(bound + BEAM);
            self.readings.push(reading);
        }
    }

    fn prune(&mut self) {
        let limit = self.limit;
        self.readings.retain(|reading| reading.bound() < limit);
    }
}

/// A word that was read, and the ones before it.
struct Said {
    before: usize,
    word: Word,
    /// Tells all their letters from others, however they are cut into words.
    letters: u64,
}

#[derive(Clone, Copy)]
enum Word {
    OfKeys(WordPath),
    /// One of [`TaigiWords::of_one_key`].
    OfOneKey(usize),
}

/// What `touches` may have been meant to write, likeliest first. The letters as typed are not
/// always among it.
pub(crate) fn read(touches: &[Touch], words: &TaigiWords) -> Vec<Spelling> {
    let mut reader = Reader::new(words);
    let mut last = None;
    for (index, touch) in touches.iter().enumerate() {
        reader.take(touch, last, index + 1 == touches.len());
        last = Some(touch);
    }
    reader.spellings()
}

struct Reader<'a> {
    words: &'a TaigiWords,
    /// The least a word costs.
    lowest: f32,
    said: Vec<Said>,
    /// The readings of the touches so far, and those of the touches before the last one.
    now: Vec<Reading>,
    earlier: Vec<Reading>,
}

impl<'a> Reader<'a> {
    fn new(words: &'a TaigiWords) -> Self {
        let of_keys = words.words.steps(words.words.root());
        let of_keys = of_keys.map(|step| step.lowest_cost);
        let of_one_key = words.of_one_key.iter().map(|(_, cost)| *cost);
        let mut reader = Self {
            words,
            lowest: of_keys.chain(of_one_key).fold(f32::INFINITY, f32::min),
            said: vec![Said {
                before: 0,
                word: Word::OfKeys(WordPath::default()),
                letters: 0,
            }],
            now: Vec::new(),
            earlier: Vec::new(),
        };
        reader.now.push(reader.between_words(0, 0.0, reader.lowest));
        reader
    }

    /// The reading that has just come to the end of the word `before`, when the next one costs
    /// `lowest` at least.
    fn between_words(&self, before: usize, cost: f32, lowest: f32) -> Reading {
        Reading {
            place: self.words.words.root(),
            lowest,
            path: WordPath::default(),
            keys: 0,
            known: 0,
            is_behind_gap: false,
            cost,
            before,
        }
    }

    /// Goes on over one touch; `last` is the one before it. No word follows one that is finished
    /// at the end.
    fn take(&mut self, touch: &Touch, last: Option<&Touch>, is_end: bool) {
        let mut next = Beam::new(if is_end { 0.0 } else { self.lowest });
        for reading in self.with_gaps(touch) {
            self.hit(&reading, touch, &mut next);
            self.hit_one_key(&reading, touch, &mut next);
            if touch.is_placed && !reading.is_behind_gap {
                next.add(Reading {
                    cost: reading.cost + slip::STRAY,
                    ..reading
                });
            }
        }
        if let Some(last) = last {
            for reading in std::mem::take(&mut self.earlier) {
                self.hit_one_key_twice(&reading, [last, touch], &mut next);
                self.hit_in_wrong_order(&reading, [last, touch], &mut next);
            }
        }
        next.prune();
        for index in 0..next.readings.len() {
            let reading = next.readings[index];
            self.finish_word(&reading, &mut next);
        }
        next.prune();
        let next = self.best_of(next.readings);
        self.earlier = std::mem::replace(&mut self.now, next);
    }

    /// The readings so far, and those with a letter left out before `touch`.
    fn with_gaps(&mut self, touch: &Touch) -> Vec<Reading> {
        let mut readings = Beam::new(self.lowest);
        for reading in &self.now {
            readings.add(*reading);
        }
        if !touch.is_placed {
            return readings.readings;
        }
        for index in 0..readings.readings.len() {
            let reading = readings.readings[index];
            let cost = reading.cost + slip::LEFT_OUT;
            if reading.keys == MAX_KEYS || cost + reading.lowest >= readings.limit {
                continue;
            }
            for step in self.words.words.steps(reading.place) {
                let behind = Reading {
                    place: step.to,
                    lowest: step.lowest_cost,
                    path: reading.path.with(reading.keys, step.unit),
                    keys: reading.keys + 1,
                    is_behind_gap: true,
                    cost,
                    ..reading
                };
                if behind.bound() < readings.limit {
                    readings.add(behind);
                    self.finish_word(&behind, &mut readings);
                }
            }
        }
        readings.readings
    }

    /// The next letter of the word, or its last one again.
    fn hit(&self, reading: &Reading, touch: &Touch, next: &mut Beam) {
        if reading.keys < MAX_KEYS {
            for step in self.words.words.steps(reading.place) {
                next.add(Reading {
                    place: step.to,
                    lowest: step.lowest_cost,
                    path: reading.path.with(reading.keys, step.unit),
                    keys: reading.keys + 1,
                    known: reading.known | u32::from(!touch.is_placed) << reading.keys,
                    is_behind_gap: false,
                    cost: reading.cost + touch.cost_as(step.unit),
                    ..*reading
                });
            }
        }
        if reading.may_be_doubled() {
            let last = reading.keys - 1;
            next.add(Reading {
                path: reading.path.with_doubled(last),
                known: reading.known | u32::from(!touch.is_placed) << last,
                cost: reading.cost + touch.cost_as(reading.path.unit(last)),
                ..*reading
            });
        }
    }

    /// A word of one key. `oo` has a key of its own on some layouts; else its second touch is
    /// missing.
    fn hit_one_key(&mut self, reading: &Reading, touch: &Touch, next: &mut Beam) {
        if reading.keys > 0 {
            return;
        }
        let words = self.words;
        for (index, (word, cost)) in words.of_one_key.iter().enumerate() {
            let touched = match key_of(word) {
                Some((unit, false)) => touch.cost_as(unit),
                Some((unit, true)) if touch.is_placed => {
                    let once = touch.cost_as(unit) + slip::ONCE_FOR_TWICE;
                    once.min(touch.cost_as(O_DOT))
                }
                Some((_, true)) => touch.cost_as(O_DOT),
                None => continue,
            };
            let cost = reading.cost + cost + touched;
            self.say(reading, Word::OfOneKey(index), cost, next);
        }
    }

    /// A word of one key written with two letters, by two touches.
    fn hit_one_key_twice(&mut self, reading: &Reading, touches: [&Touch; 2], next: &mut Beam) {
        if reading.keys > 0 {
            return;
        }
        let words = self.words;
        for (index, (word, cost)) in words.of_one_key.iter().enumerate() {
            if let Some((unit, true)) = key_of(word) {
                let touched = touches[0].cost_as(unit) + touches[1].cost_as(unit);
                let cost = reading.cost + cost + touched;
                self.say(reading, Word::OfOneKey(index), cost, next);
            }
        }
    }

    /// The next two letters of the word, touched in the wrong order. Two letters that are known
    /// are in the right one.
    fn hit_in_wrong_order(&self, reading: &Reading, touches: [&Touch; 2], next: &mut Beam) {
        let cost = reading.cost + slip::SWAPPED;
        let is_known = touches.iter().any(|touch| !touch.is_placed);
        if is_known || reading.keys + 2 > MAX_KEYS || cost + reading.lowest >= next.limit {
            return;
        }
        for first in self.words.words.steps(reading.place) {
            let cost = cost + touches[1].cost_as(first.unit);
            if cost + first.lowest_cost >= next.limit {
                continue;
            }
            let path = reading.path.with(reading.keys, first.unit);
            for second in self.words.words.steps(first.to) {
                next.add(Reading {
                    place: second.to,
                    lowest: second.lowest_cost,
                    path: path.with(reading.keys + 1, second.unit),
                    keys: reading.keys + 2,
                    is_behind_gap: false,
                    cost: cost + touches[0].cost_as(second.unit),
                    ..*reading
                });
            }
        }
    }

    /// Adds to `readings` the ones in which the word `reading` has begun ends where it is.
    fn finish_word(&mut self, reading: &Reading, readings: &mut Beam) {
        if reading.keys == 0 {
            return;
        }
        let words = &self.words.words;
        for (word, cost) in words.words_at(reading.place) {
            let path = words.path(word, &reading.path);
            let once = path.doubled_beyond(&reading.path);
            let twice = reading.path.doubled_beyond(&path);
            if (once | twice) & reading.known != 0 {
                continue;
            }
            let cost = reading.cost
                + cost
                + once.count_ones() as f32 * slip::ONCE_FOR_TWICE
                + twice.count_ones() as f32 * slip::TWICE_FOR_ONCE;
            self.say(reading, Word::OfKeys(path), cost, readings);
        }
    }

    /// Adds `reading` to `readings` with `word` behind its words, in place of the word begun.
    fn say(&mut self, reading: &Reading, word: Word, cost: f32, readings: &mut Beam) {
        if cost + readings.next_word >= readings.limit {
            return;
        }
        let before = self.said[reading.before].letters;
        let letters = self.letters(word).bytes().fold(before, |hash, letter| {
            // FNV-1a.
            (hash ^ u64::from(letter)).wrapping_mul(0x0100_0000_01b3)
        });
        self.said.push(Said {
            before: reading.before,
            word,
            letters,
        });
        readings.add(Reading {
            is_behind_gap: reading.is_behind_gap,
            ..self.between_words(self.said.len() - 1, cost, readings.next_word)
        });
    }

    fn letters(&self, word: Word) -> String {
        match word {
            Word::OfKeys(path) => path.letters(),
            Word::OfOneKey(index) => self.words.of_one_key[index].0.to_string(),
        }
    }

    /// The likeliest of `readings`, each once.
    fn best_of(&self, mut readings: Vec<Reading>) -> Vec<Reading> {
        readings.sort_unstable_by(|a, b| a.bound().total_cmp(&b.bound()));
        let mut at_same_letters: HashMap<WordPath, Vec<u64>> = HashMap::new();
        readings.retain(|reading| {
            let most = if reading.keys == 0 {
                BETWEEN_WORDS
            } else {
                SAME_LETTERS
            };
            let before = at_same_letters.entry(reading.path).or_default();
            let words = self.said[reading.before].letters;
            let is_new = before.len() < most && !before.contains(&words);
            if is_new {
                before.push(words);
            }
            is_new
        });
        readings.truncate(WIDTH);
        readings
    }

    /// What all the touches may write.
    fn spellings(&self) -> Vec<Spelling> {
        let mut spellings: Vec<Spelling> = Vec::new();
        let mut unfinished = 0;
        for reading in &self.now {
            let is_finished = reading.keys == 0;
            unfinished += usize::from(!is_finished);
            let cost = if is_finished {
                reading.cost
            } else if unfinished > UNFINISHED {
                continue;
            } else {
                // A word that goes on with the keys of these letters may write one of them twice.
                let longer = self.words.words.along(&reading.path.letters()).longer;
                reading.cost + longer + STOPPED
            };
            if cost.is_infinite() {
                continue;
            }
            let spelling = Spelling {
                letters: self.all_letters(reading),
                cost,
                is_finished,
            };
            let twin = spellings.iter_mut().find(|other| {
                other.letters == spelling.letters && other.is_finished == is_finished
            });
            match twin {
                Some(twin) if twin.cost <= spelling.cost => {}
                Some(twin) => *twin = spelling,
                None => spellings.push(spelling),
            }
        }
        spellings.retain(|spelling| !spelling.letters.is_empty());
        spellings.sort_by(|a, b| a.cost.total_cmp(&b.cost));
        spellings.truncate(MOST_SPELLINGS);
        spellings
    }

    fn all_letters(&self, reading: &Reading) -> String {
        let mut pieces = vec![reading.path.letters()];
        let mut at = reading.before;
        while at > 0 {
            pieces.push(self.letters(self.said[at].word));
            at = self.said[at].before;
        }
        pieces.reverse();
        pieces.concat()
    }
}

/// The key of a word of one key, and whether the word is written with its letter twice.
fn key_of(word: &str) -> Option<(u8, bool)> {
    let unit = unit_of_letter(word.chars().next()?)?;
    Some((unit, word.len() > 1))
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::geometry::Point;
    use crate::vocabulary::tests::vocabulary;

    /// The words of `list`, those of one key among them.
    pub(crate) fn words(list: &[(&str, f32)]) -> TaigiWords {
        let has_keys = |(word, _): &&(&str, f32)| WordPath::of_letters(word).is_some();
        let (of_keys, of_one_key): (Vec<_>, Vec<_>) = list.iter().partition(has_keys);
        TaigiWords {
            words: vocabulary(&of_keys),
            of_one_key: of_one_key
                .into_iter()
                .map(|(word, cost)| (word.into(), cost))
                .collect(),
        }
    }

    /// Where the finger came down that hit `letter`, this far on the way to the middle of the key
    /// of `towards`.
    pub(crate) fn between(letter: char, towards: char, share: f32) -> Point {
        let keyboard = Keyboard::of_a_phone();
        let centre = |letter| {
            let unit = unit_of_letter(letter).expect("a letter");
            keyboard.centre(unit).expect("its key")
        };
        let (from, to) = (centre(letter), centre(towards));
        Point {
            x: from.x + share * (to.x - from.x),
            y: from.y + share * (to.y - from.y),
        }
    }

    /// What `typed` reads as, each key hit in its middle.
    fn read_as_typed(typed: &str, words: &TaigiWords) -> Vec<Spelling> {
        let keyboard = Keyboard::of_a_phone();
        let touches: Vec<Touch> = typed
            .chars()
            .map(|letter| {
                let tap = Tap {
                    unit: unit_of_letter(letter),
                    at: Some(between(letter, letter, 0.0)),
                };
                Touch::new(&tap, &keyboard)
            })
            .collect();
        read(&touches, words)
    }

    fn assert_read(spelling: &Spelling, letters: &str, cost: f32, is_finished: bool) {
        assert_eq!(
            (&*spelling.letters, spelling.is_finished),
            (letters, is_finished)
        );
        // The odds of a hand gone astray take a little off every touch.
        assert!((spelling.cost - cost).abs() < 0.1, "{spelling:?}: {cost}");
    }

    // A neighbour's middle is a key width away: (1 / 0.38)² / 2 = 3.46.
    #[test]
    fn a_reading_costs_its_words_and_what_went_wrong() {
        let words = words(&[("taigi", 9.0), ("hooki", 7.0), ("gua", 4.0)]);
        for (typed, letters, cost) in [
            ("taigi", "taigi", 9.0),
            ("raigi", "taigi", 9.0 + 3.46),
            ("tagi", "taigi", 9.0 + slip::LEFT_OUT),
            ("tiagi", "taigi", 9.0 + slip::SWAPPED),
            ("taipgi", "taigi", 9.0 + slip::STRAY),
            ("taiigi", "taigi", 9.0 + slip::TWICE_FOR_ONCE),
            ("hoki", "hooki", 7.0 + slip::ONCE_FOR_TWICE),
            ("guataigi", "guataigi", 4.0 + 9.0),
            ("guaraigigua", "guataigigua", 4.0 + 9.0 + 3.46 + 4.0),
        ] {
            assert_read(&read_as_typed(typed, &words)[0], letters, cost, true);
        }
    }

    #[test]
    fn the_last_word_may_be_unfinished() {
        let words = words(&[("taigi", 9.0), ("gua", 4.0)]);
        let spellings = read_as_typed("guatai", &words);
        assert_read(&spellings[0], "guatai", 4.0 + 9.0 + STOPPED, false);
    }

    // `taiig` is on the way to `taigi` by its keys, but begins no word.
    #[test]
    fn an_unfinished_word_goes_on_with_its_letters() {
        let words = words(&[("taigi", 9.0), ("gua", 4.0)]);
        let spellings = read_as_typed("taiig", &words);
        assert!(!spellings.is_empty());
        let begins = |spelling: &Spelling| "taigigua".starts_with(&spelling.letters);
        assert!(spellings.iter().all(begins), "{spellings:?}");
    }

    #[test]
    fn a_word_of_one_key_is_read_between_others() {
        let words = words(&[("kau", 6.0), ("i", 8.0), ("oo", 5.0)]);
        let first = |typed| read_as_typed(typed, &words).swap_remove(0);
        assert_read(&first("kaui"), "kaui", 6.0 + 8.0, true);
        assert_read(&first("kauoo"), "kauoo", 6.0 + 5.0, true);
        let once = 6.0 + 5.0 + slip::ONCE_FOR_TWICE;
        assert_read(&first("kauo"), "kauoo", once, true);
    }

    // The search keeps the right reading however many words follow each other.
    #[test]
    fn a_long_run_is_read_to_its_end() {
        let words = words(&[("taigi", 9.0), ("tai", 6.0), ("gi", 6.5), ("gua", 4.0)]);
        let typed = "guaraigi".repeat(8);
        let spellings = read_as_typed(&typed, &words);
        let cost = 8.0 * (4.0 + 9.0 + 3.46);
        assert_read(&spellings[0], &"guataigi".repeat(8), cost, true);
    }

    // The letters are known to have been meant: no reading takes one for its neighbour, leaves
    // one out before it, or takes it for a stray hand's, one too many or one too early.
    #[test]
    fn a_touch_without_a_place_is_its_letter() {
        let wrong = ["rooi", "atooi", "toi", "toio", "ooi", "to"].map(|word| (word, 2.0));
        let list: Vec<_> = wrong.into_iter().chain([("tooi", 9.0)]).collect();
        let keyboard = Keyboard::of_a_phone();
        let touches = ['t', 'o', 'o', 'i'].map(|letter| {
            let unit = unit_of_letter(letter);
            Touch::new(&Tap { unit, at: None }, &keyboard)
        });
        let spellings = read(&touches, &words(&list));
        assert_eq!(spellings.len(), 1, "{spellings:?}");
        assert_read(&spellings[0], "tooi", 9.0, true);
    }
}
