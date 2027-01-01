//! From letter keys pressed one by one to the word they were meant for.
//!
//! A key press says more than its letter: where the finger came down tells a key hit squarely
//! from one hit at its edge, where the key beside it was meant as likely as not. What is typed
//! is read as a word sent over a noisy line: how likely the word is there, times how likely it
//! comes out as these touches. The letters as typed are one of the readings, so a word no list
//! has stays as it is unless a listed one explains the touches much better.

use std::ops::Range;

use crate::english::English;
use crate::geometry::Point;
use crate::keyboard::{unit_of_letter, Keyboard, UNIT_COUNT};
use crate::reading::{ranked, Reading};
use crate::vocabulary::{Place, Vocabulary, WordPath, MAX_KEYS};

/// Words the search hands on to be ranked with the word before.
const SHORTLIST: usize = 80;
/// How much more than the best word, or the letters as typed, a word may cost and still be handed
/// on: more than the word before can make up for.
const FARTHEST: f32 = 14.0;
/// The most touches read as one word.
pub const MOST_TAPS: usize = MAX_KEYS;

/// What goes wrong on the way from a word to its touches, as −ln p. A touch costs nothing where
/// the key meant is hit in the middle.
mod slip {
    /// Spread of the touches around the middle of a key, as shares of its width and height:
    /// that of the first touches of recorded swipes (`docs/engine/touch.md`), widened for fast
    /// thumbs.
    pub const SPREAD: (f32, f32) = (0.38, 0.24);
    /// Another letter was in mind: the touch may be on any key.
    pub const WRONG: f32 = 8.4;
    /// A letter left out.
    pub const LEFT_OUT: f32 = 5.3;
    /// A letter typed once that stands twice in the word.
    pub const ONCE_FOR_TWICE: f32 = 3.9;
    /// A letter typed twice that stands once in the word.
    pub const TWICE_FOR_ONCE: f32 = 6.0;
    /// A touch that belongs to no letter.
    pub const STRAY: f32 = 9.5;
    /// Two letters in the wrong order. Not below [`LEFT_OUT`], or `Search` would give up
    /// branches it must not.
    pub const SWAPPED: f32 = 5.3;
    /// A space left out between two words.
    pub const NO_SPACE: f32 = 6.5;
}

/// What a word no list has costs, as −ln p, on top of its letters
/// ([`Spelling`](crate::english::Spelling)).
const UNLISTED: f32 = 1.5;
/// A digit of such a word.
const DIGIT: f32 = 5.0;
/// The most a word costs that the platform's spelling checker knows and the list does not.
const KNOWN_ELSEWHERE: f32 = 12.0;
/// How much less a word no list has costs when the user gave it a capital: it is a name.
const CAPITAL: f32 = 3.0;
/// A word with `'s` after it, on top of the word, and the least the word itself costs then.
const POSSESSIVE: f32 = 4.5;
const COMMONEST_OWNER: f32 = 7.0;
/// How likely another word must be to be written in place of letters that are no word, and in
/// place of a word.
const LIKELY_ENOUGH: f32 = 0.7;
const OVER_A_WORD: f32 = 0.95;
/// The words of one letter, which no vocabulary has: how they are typed, how they are written,
/// and their costs.
const ONE_LETTER_WORDS: [(char, &str, f32); 2] = [('a', "a", 3.9), ('i', "I", 3.7)];

/// One key pressed.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tap {
    /// The letter it typed; none for a digit, from the row above the letters.
    pub unit: Option<u8>,
    /// Where the finger came down; none where that is not known, as of a letter that was there
    /// before.
    pub at: Option<Point>,
}

/// The touches of one word, with what each of them says about every key.
pub struct Touches {
    taps: Vec<Tap>,
    /// `hits[i][unit]`: what touch `i` costs when `unit` was meant.
    hits: Vec<[f32; UNIT_COUNT]>,
    /// What touch `i` costs when the space bar was meant.
    spaces: Vec<f32>,
    /// `rest[i]`: the least the touches from `i` on cost, whatever was meant.
    rest: Vec<f32>,
}

impl Touches {
    /// The touches `taps` on `keyboard`; those after the [`MOST_TAPS`]th are left out.
    pub fn new(keyboard: &Keyboard, taps: &[Tap]) -> Self {
        let taps = taps[..taps.len().min(MOST_TAPS)].to_vec();
        let wrong = (-slip::WRONG).exp();
        let cost = |likely: f32| -(likely + wrong).ln();
        let row_height = keyboard.row_height();
        let (bar, half) = keyboard.space_bar();
        let mut hits = vec![[f32::INFINITY; UNIT_COUNT]; taps.len()];
        let mut spaces = Vec::with_capacity(taps.len());
        for (tap, hits) in taps.iter().zip(&mut hits) {
            let typed = tap.unit.and_then(|unit| keyboard.centre(unit));
            let likely = |centre: Point, slack: f32| {
                let off = |at: Point| {
                    let aside = ((at.x - centre.x).abs() - slack).max(0.0);
                    (aside, (at.y - centre.y) / row_height)
                };
                match (tap.at.map(off), typed.map(off)) {
                    (Some((aside, down)), _) => {
                        peak_share(aside, slip::SPREAD.0) * peak_share(down, slip::SPREAD.1)
                    }
                    (None, Some((aside, down))) => {
                        key_share(aside, slip::SPREAD.0) * key_share(down, slip::SPREAD.1)
                    }
                    (None, None) => 0.0,
                }
            };
            for (unit, centre) in keyboard.keys() {
                hits[usize::from(unit)] = cost(likely(centre, 0.0));
            }
            spaces.push(cost(likely(bar, half)));
        }
        let rest = Self::rest(&hits);
        Self {
            taps,
            hits,
            spaces,
            rest,
        }
    }

    fn rest(hits: &[[f32; UNIT_COUNT]]) -> Vec<f32> {
        let mut rest = vec![0.0; hits.len() + 1];
        for (index, hits) in hits.iter().enumerate().rev() {
            let least = hits.iter().copied().fold(slip::STRAY, f32::min);
            rest[index] = rest[index + 1] + least;
        }
        rest
    }

    /// The first `count` of them.
    fn first(&self, count: usize) -> Self {
        let hits = self.hits[..count].to_vec();
        Self {
            taps: self.taps[..count].to_vec(),
            spaces: self.spaces[..count].to_vec(),
            rest: Self::rest(&hits),
            hits,
        }
    }

    /// How many there are.
    pub fn len(&self) -> usize {
        self.taps.len()
    }

    /// Whether there are none.
    pub fn is_empty(&self) -> bool {
        self.taps.is_empty()
    }

    fn hit(&self, unit: u8, index: usize) -> f32 {
        self.hits[index][usize::from(unit)]
    }

    /// What the touches `range` cost when the keys pressed were the ones meant.
    fn as_typed(&self, range: Range<usize>) -> f32 {
        range
            .filter_map(|index| Some(self.hit(self.taps[index].unit?, index)))
            .sum()
    }

    /// The letters typed by the touches `range`, in lower case; a digit is a `#`.
    fn letters(&self, range: Range<usize>) -> String {
        self.taps[range]
            .iter()
            .map(|tap| tap.unit.map_or('#', |unit| char::from(b'a' + unit)))
            .collect()
    }
}

/// How likely a touch `off` a key's middle is, against one in the middle.
fn peak_share(off: f32, spread: f32) -> f32 {
    (-(off / spread).powi(2) / 2.0).exp()
}

/// How likely a touch falls anywhere in a key one wide whose middle is `off` the middle of the
/// key meant, against one that falls in the key meant.
fn key_share(off: f32, spread: f32) -> f32 {
    let within = |off: f32| normal_below((off + 0.5) / spread) - normal_below((off - 0.5) / spread);
    (within(off) / within(0.0)).max(0.0)
}

/// The share of a normal distribution below `x` (Abramowitz and Stegun 26.2.17).
fn normal_below(x: f32) -> f32 {
    let t = 1.0 / (1.0 + 0.231_641_9 * x.abs());
    let series = t
        * (0.319_381_53
            + t * (-0.356_563_78 + t * (1.781_477_9 + t * (-1.821_255_9 + t * 1.330_274_5))));
    let above = (-x * x / 2.0).exp() / std::f32::consts::TAU.sqrt() * series;
    if x < 0.0 {
        above
    } else {
        1.0 - above
    }
}

/// `row[i]`: the least the first `i` touches cost as the keys in hand so far.
type Row = [f32; MOST_TAPS + 1];

/// How often a letter of the word is written there.
#[derive(Clone, Copy, PartialEq)]
enum Written {
    Once,
    Twice,
    /// Not known yet: whichever is cheaper.
    Either,
}

impl Written {
    /// What one touch costs for the letter, and what two cost.
    fn costs(self) -> (f32, f32) {
        match self {
            Self::Once => (0.0, slip::TWICE_FOR_ONCE),
            Self::Twice => (slip::ONCE_FOR_TWICE, 0.0),
            Self::Either => (0.0, 0.0),
        }
    }
}

impl Touches {
    /// The row before the first key.
    fn first_row(&self) -> Row {
        let mut row = [f32::INFINITY; MOST_TAPS + 1];
        for (index, slot) in row[..=self.len()].iter_mut().enumerate() {
            *slot = index as f32 * slip::STRAY;
        }
        row
    }

    /// The row after one more key, `unit`. `before` is the row in front of it and `earlier` the
    /// one before that, with the key between the two.
    fn next_row(
        &self,
        earlier: Option<(&Row, u8)>,
        before: &Row,
        unit: u8,
        written: Written,
    ) -> Row {
        let (once, twice) = written.costs();
        let mut row = [f32::INFINITY; MOST_TAPS + 1];
        row[0] = before[0] + slip::LEFT_OUT;
        for index in 1..=self.len() {
            let hit = self.hit(unit, index - 1);
            let mut least = (before[index - 1] + hit + once)
                .min(before[index] + slip::LEFT_OUT)
                .min(row[index - 1] + slip::STRAY);
            if index > 1 {
                let hit_before = self.hit(unit, index - 2);
                least = least.min(before[index - 2] + hit_before + hit + twice);
                if let Some((earlier, previous)) = earlier {
                    let swapped = hit_before + self.hit(previous, index - 1) + slip::SWAPPED;
                    least = least.min(earlier[index - 2] + swapped);
                }
            }
            row[index] = least;
        }
        row
    }

    /// The least the touches cost as the whole of `path`, or, `unfinished`, as a beginning of it.
    fn cost_as(&self, path: &WordPath, unfinished: bool) -> f32 {
        let (mut earlier, mut before) = (None, self.first_row());
        let mut begun = f32::INFINITY;
        for (index, unit) in path.units().enumerate() {
            let written = if path.is_doubled(index) {
                Written::Twice
            } else {
                Written::Once
            };
            let row = self.next_row(
                earlier.as_ref().map(|(row, unit)| (row, *unit)),
                &before,
                unit,
                written,
            );
            earlier = Some((before, unit));
            before = row;
            begun = begun.min(row[self.len()]);
        }
        if unfinished {
            begun
        } else {
            before[self.len()]
        }
    }
}

/// A word that explains the touches.
#[derive(Clone, Debug)]
struct Found {
    text: String,
    /// What the touches cost as this word, and the word itself.
    cost: f32,
}

/// The words that explain the touches best: an exact search of the vocabularies that leaves a
/// branch as soon as no word in it can enter the result any more.
struct Search<'a> {
    touches: &'a Touches,
    /// The word may go on after the last touch.
    unfinished: bool,
    /// What the letters cost as typed.
    typed: f32,
    found: Vec<Found>,
}

impl Search<'_> {
    /// Searches the words of `vocabulary` that go on from `place`, which the `depth` keys of
    /// `path` lead to. `before` is the row after them and `earlier` the one before the last of
    /// them, with that key; `begun` is the least the touches cost as a beginning of them.
    #[allow(clippy::too_many_arguments)]
    fn visit(
        &mut self,
        vocabulary: &Vocabulary,
        place: Place,
        path: WordPath,
        depth: usize,
        earlier: Option<(&Row, u8)>,
        before: &Row,
        begun: f32,
    ) {
        if depth == MAX_KEYS {
            return;
        }
        // The best branch first: it raises the bar for the others.
        let mut branches = Vec::with_capacity(UNIT_COUNT);
        for step in vocabulary.steps(place) {
            let row = self
                .touches
                .next_row(earlier, before, step.unit, Written::Either);
            let begun = if self.unfinished {
                begun.min(row[self.touches.len()])
            } else {
                begun
            };
            let least = row
                .iter()
                .zip(&self.touches.rest)
                .fold(begun, |least, (cost, rest)| least.min(cost + rest))
                + step.lowest_cost;
            if least < self.bar() {
                branches.push((least, step, row, begun));
            }
        }
        branches.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
        for (least, step, row, begun) in &branches {
            if *least >= self.bar() {
                break;
            }
            let path = path.with(depth, step.unit);
            for (word, cost) in vocabulary.words_at(step.to) {
                if cost >= self.bar() {
                    break;
                }
                let path = vocabulary.path(word, &path);
                let cost = cost + self.touches.cost_as(&path, self.unfinished);
                if cost < self.bar() {
                    let at = self.found.partition_point(|found| found.cost <= cost);
                    self.found.insert(
                        at,
                        Found {
                            text: vocabulary.text(word, &path),
                            cost,
                        },
                    );
                    self.found.truncate(SHORTLIST);
                }
            }
            self.visit(
                vocabulary,
                step.to,
                path,
                depth + 1,
                Some((before, step.unit)),
                row,
                *begun,
            );
        }
    }

    /// What a word must cost less than to enter the result.
    fn bar(&self) -> f32 {
        let best = self.found.first().map_or(self.typed, |best| best.cost);
        let hopeless = best.min(self.typed) + FARTHEST;
        match self.found.get(SHORTLIST - 1) {
            Some(last) => last.cost.min(hopeless),
            None => hopeless,
        }
    }
}

/// The English words there are.
#[derive(Clone, Copy)]
pub struct Words<'a> {
    /// Everybody's.
    pub english: &'a English,
    /// The user's own, such as the names of their contacts.
    pub own: &'a Vocabulary,
}

impl Words<'_> {
    fn vocabularies(&self) -> [&Vocabulary; 2] {
        [&self.english.words, self.own]
    }

    /// The word that `letters` (a-z) spell, as it is written, and its cost.
    fn find(&self, letters: &str) -> Option<(String, f32)> {
        let mut all = letters.chars();
        if let (Some(letter), None) = (all.next(), all.next()) {
            return ONE_LETTER_WORDS
                .iter()
                .find(|(key, ..)| *key == letter)
                .map(|&(_, text, cost)| (text.to_owned(), cost));
        }
        self.vocabularies()
            .into_iter()
            .filter_map(|words| words.find(letters))
            .min_by(|a, b| a.1.total_cmp(&b.1))
    }
}

/// A word as it was typed and what is known of it.
pub struct Typed<'a> {
    /// The word as it stands in the text.
    pub text: &'a str,
    /// The touches of its letters and digits, one each.
    pub touches: &'a Touches,
    /// The word before, empty where there is none.
    pub previous: &'a str,
    /// How the platform's spelling checker writes it, where it knows it: as it was typed, or with
    /// a capital. Empty where it does not.
    pub known_as: &'a str,
}

impl Typed<'_> {
    /// What the word costs as a word of its own that no list has.
    fn cost(&self, english: &English, extent: Extent) -> f32 {
        let touches = self.touches;
        let letters = touches.letters(0..touches.len());
        let digits = letters.chars().filter(|&letter| letter == '#').count();
        let mut cost = UNLISTED
            + english.spelling.cost(&letters, extent == Extent::Whole)
            + digits as f32 * DIGIT;
        if !self.known_as.is_empty() {
            cost = cost.min(KNOWN_ELSEWHERE);
        }
        // The first word of a sentence has its capital from the keyboard.
        if !self.previous.is_empty() && self.text.starts_with(char::is_uppercase) {
            cost -= CAPITAL;
        }
        cost + touches.as_typed(0..touches.len())
    }

    /// Whether it was written this way on purpose: with digits (`mp3`), or with capitals in the
    /// middle of it (`iPhone`).
    fn is_deliberate(&self) -> bool {
        let letters = || self.text.chars().filter(|letter| letter.is_alphabetic());
        self.text.contains(|letter: char| letter.is_numeric())
            || letters().skip(1).any(char::is_uppercase) && !letters().all(char::is_uppercase)
    }

    /// Whether `text` is the word typed, whatever its capitals.
    fn is(&self, text: &str) -> bool {
        plain(text) == plain(self.text)
    }

    /// Whether what was typed is a word as it stands: a listed one, or one the checker knows.
    pub fn is_word(&self, words: &Words) -> bool {
        let touches = self.touches;
        !self.known_as.is_empty() && self.known_as == self.text
            || words
                .find(&touches.letters(0..touches.len()))
                .is_some_and(|(text, _)| self.is(&text))
    }
}

/// How much of a word was typed.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Extent {
    /// All of it.
    Whole,
    /// Its beginning, or all of it.
    Beginning,
}

/// The English words that may be meant, likeliest first, the one typed among them. A word is
/// written as its list has it, one that no list has as the checker writes it or as it was typed.
pub fn read(typed: &Typed, extent: Extent, words: &Words) -> Vec<Reading> {
    if typed.touches.is_empty() {
        return Vec::new();
    }
    let mut costs = costs(typed, extent, words);
    costs.extend(possessives(typed, words));
    ranked(costs)
}

/// What each word costs that may be meant, as −ln p up to a constant.
fn costs(typed: &Typed, extent: Extent, words: &Words) -> Vec<(f32, String)> {
    let touches = typed.touches;
    let english = words.english;
    let as_typed = typed.cost(english, extent);
    let mut search = Search {
        touches,
        unfinished: extent == Extent::Beginning,
        typed: as_typed,
        found: Vec::with_capacity(SHORTLIST + 1),
    };
    for vocabulary in words.vocabularies() {
        search.visit(
            vocabulary,
            vocabulary.root(),
            WordPath::default(),
            0,
            None,
            &touches.first_row(),
            f32::INFINITY,
        );
    }
    // Nobody types an apostrophe by accident: it has no key among the letters.
    let has_apostrophe = plain(typed.text).contains('\'');
    let mut costs: Vec<(f32, String)> = search
        .found
        .into_iter()
        .map(|Found { text, cost }| {
            let is_odd = has_apostrophe && !text.contains('\'');
            let gain = english.gain(typed.previous, &text);
            let odd = if is_odd { slip::STRAY } else { 0.0 };
            (cost + odd - gain, text)
        })
        .collect();
    if touches.len() == 1 {
        costs.extend(ONE_LETTER_WORDS.iter().filter_map(|&(letter, text, cost)| {
            let cost = cost + touches.hit(unit_of_letter(letter)?, 0);
            Some((cost - english.gain(typed.previous, text), text.to_owned()))
        }));
    }
    if !costs.iter().any(|(_, text)| typed.is(text)) {
        let written = if typed.known_as.is_empty() {
            typed.text
        } else {
            typed.known_as
        };
        costs.push((as_typed, written.to_owned()));
    }
    if extent == Extent::Whole && !has_apostrophe {
        costs.extend(two_words(typed, words));
    }
    costs
}

/// The readings of a word typed with `'s` at its end as somebody's or something's, whose name
/// was typed before it. The word list has those that are short for two words (`it's`).
fn possessives(typed: &Typed, words: &Words) -> Vec<(f32, String)> {
    let plain = plain(typed.text);
    let Some(owner) = plain.strip_suffix("'s") else {
        return Vec::new();
    };
    let count = typed.touches.len() - 1;
    if count < 3 || owner.contains('\'') {
        return Vec::new();
    }
    let end: String = typed.text.chars().skip(owner.chars().count()).collect();
    let owner: String = typed.text.chars().take(owner.chars().count()).collect();
    let owner = Typed {
        text: &owner,
        touches: &typed.touches.first(count),
        previous: typed.previous,
        known_as: "",
    };
    let s = typed.touches.as_typed(count..count + 1);
    costs(&owner, Extent::Whole, words)
        .into_iter()
        .filter(|(_, text)| !text.contains('\''))
        .map(|(cost, text)| {
            // The commonest words (`to`, `this`) own nothing.
            let word = words.find(&text.to_lowercase());
            let too_common = word.map_or(0.0, |(_, cost)| (COMMONEST_OWNER - cost).max(0.0));
            (cost + too_common + POSSESSIVE + s, format!("{text}{end}"))
        })
        .collect()
}

/// What a space typed after the word writes in its place, if anything: the likeliest of its
/// `readings` as a [`Whole`](Extent::Whole) word, where it is likely enough to be written
/// unasked.
pub fn correction<'a>(typed: &Typed, readings: &'a [Reading], words: &Words) -> Option<&'a str> {
    let best = readings.first()?;
    if typed.is_deliberate() {
        return None;
    }
    let has_capital = |text: &str| text.contains(char::is_uppercase);
    if typed.is(&best.text) {
        // The word is right; it may want its capital (`monday`), if it is likelier written with
        // one (`hunter` is a word and may be the name of a contact).
        let same = readings.iter().filter(|reading| typed.is(&reading.text));
        let all: f32 = same.map(|reading| reading.probability).sum();
        let wants_capital = !has_capital(typed.text) && has_capital(&best.text);
        return (wants_capital && best.probability >= LIKELY_ENOUGH * all).then_some(&best.text);
    }
    if typed.touches.len() == 1 {
        return None;
    }
    let needed = if typed.is_word(words) {
        OVER_A_WORD
    } else {
        LIKELY_ENOUGH
    };
    (best.probability >= needed).then_some(&best.text)
}

/// `text` in lower case, its apostrophes plain.
fn plain(text: &str) -> String {
    text.to_lowercase().replace('\u{2019}', "'")
}

/// The readings as two listed words whose space was left out, or came out as the letter above
/// the space bar.
fn two_words(typed: &Typed, words: &Words) -> Vec<(f32, String)> {
    let touches = typed.touches;
    let english = words.english;
    let word = |range: Range<usize>| {
        let (text, cost) = words.find(&touches.letters(range.clone()))?;
        Some((text, cost + touches.as_typed(range)))
    };
    let mut readings = Vec::new();
    for index in 1..touches.len() {
        let Some((first, first_cost)) = word(0..index) else {
            continue;
        };
        let first_cost = first_cost - english.gain(typed.previous, &first);
        let mut push = |range, space: f32| {
            if let Some((second, cost)) = word(range) {
                let cost = first_cost + space + cost - english.gain(&first, &second);
                readings.push((cost, format!("{first} {second}")));
            }
        };
        push(index..touches.len(), slip::NO_SPACE);
        if index + 1 < touches.len() {
            push(index + 1..touches.len(), touches.spaces[index]);
        }
    }
    readings
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::english::tests::{open, pair_file};
    use crate::english::{own_words, Spelling};
    use crate::keyboard::tests::qwerty;
    use crate::vocabulary::tests::vocabulary;

    /// Enough plain English to learn from how its words are spelled.
    const TEXT: &str = "
        when the morning train finally arrived nobody on the platform looked surprised because
        every passenger had already read about the broken signal between the harbour and the old
        market some people walked home while others bought coffee and waited under the clock where
        a small brown dog slept beside its owner my sister says the weather will change before
        evening so we should close the kitchen windows and bring the chairs inside children from
        the school next door were drawing bright pictures of mountains rivers and strange animals
        with seven legs their teacher smiled and asked which creature could swim fastest nobody
        knew the answer but everyone had an opinion later that week a letter came from my
        grandfather who lives near the lake he writes slowly with careful words about fishing
        growing vegetables and repairing wooden boats sometimes he forgets to finish a sentence
        and simply starts another one which makes reading them feel like following a path through
        thick forest what matters most he wrote is patience since good bread and good friendship
        both need time yesterday we cooked noodles with garlic pepper and green onions then played
        music until midnight tomorrow might bring rain again but the garden certainly needs water
        please remember to call your brother after lunch and tell him the package was delivered
        this happened twice during summer when travelling across several countries without enough
        money for hotels they stayed with families instead learning simple phrases and local
        recipes experience like this cannot be purchased anywhere perhaps that explains why old
        photographs still hang above the fireplace beside an empty frame waiting for the next
        adventure";

    /// English with its commonest words, at counts like theirs in a large body of text.
    fn english() -> English {
        let words = "the\t23135851\nof\t13151942\nto\t12136980\nin\t8469404\nis\t4705743\n\
            be\t2398724\nI\t3086225\nhe\t1630000\nyou\t2996181\nten\t100744\nthen\t227389\n\
            them\t403000\nthey\t883223\ntree\t46000\ngod\t123000\ngood\t411000\nhello\t32960\n\
            hell\t31000\nhelp\t611054\nwill\t1356293\nwell\t320000\nwe'll\t60000\nits\t693000\n\
            it's\t420000\ndon't\t350000\nMonday\t89000\nthis\t3228469\ngoing\t126000\n\
            definitely\t22000\nlittle\t140000\nfield\t190000\nship\t76000\nEngland\t70000\nherbert\t60000\n";
        let pairs = [
            ("in", "the", 2_000),
            ("should", "be", 3_000),
            ("should", "", -1_500),
            ("way", "then", 6_000),
        ];
        let mut english = open(words, &pair_file(&pairs)).unwrap();
        english.spelling = Spelling::of(TEXT.split_whitespace());
        english
    }

    /// What the finger hit: each letter with how far from the middle of its key it came down,
    /// in key widths and key heights; `None` for letters nothing is known of.
    fn touches(typed: &str, off: Option<&[(f32, f32)]>) -> Touches {
        let keyboard = qwerty();
        let taps: Vec<Tap> = typed
            .chars()
            .filter(|letter| !matches!(letter, '\'' | '\u{2019}'))
            .enumerate()
            .map(|(index, letter)| {
                let unit = unit_of_letter(letter);
                let at = off.and_then(|off| {
                    let centre = keyboard.centre(unit?)?;
                    let (x, y) = off.get(index).copied().unwrap_or_default();
                    Some(Point {
                        x: centre.x + x,
                        y: centre.y + y * keyboard.row_height(),
                    })
                });
                Tap { unit, at }
            })
            .collect();
        Touches::new(&keyboard, &taps)
    }

    /// A word typed, and what becomes of it.
    struct Case<'a> {
        typed: &'a str,
        off: Option<&'a [(f32, f32)]>,
        previous: &'a str,
        known_as: &'a str,
    }

    impl<'a> Case<'a> {
        fn of(typed: &'a str) -> Self {
            Self {
                typed,
                off: None,
                previous: "",
                known_as: "",
            }
        }

        fn read(&self, extent: Extent) -> (Vec<Reading>, Option<String>) {
            let (english, own) = (english(), own_words(["Ragland", "Field"].into_iter()));
            let words = Words {
                english: &english,
                own: &own,
            };
            let typed = Typed {
                text: self.typed,
                touches: &touches(self.typed, self.off),
                previous: self.previous,
                known_as: self.known_as,
            };
            let readings = read(&typed, extent, &words);
            let correction = correction(&typed, &readings, &words).map(str::to_owned);
            (readings, correction)
        }

        fn correction(&self) -> Option<String> {
            self.read(Extent::Whole).1
        }

        fn words(&self, extent: Extent) -> Vec<String> {
            let (readings, _) = self.read(extent);
            readings.into_iter().map(|reading| reading.text).collect()
        }
    }

    #[test]
    fn slips_of_every_kind_are_corrected() {
        for (typed, word) in [
            ("thr", "the"),
            ("teh", "the"),
            ("thhe", "the"),
            ("god", "god"),
            ("litle", "little"),
            ("helllo", "hello"),
            ("definately", "definitely"),
            ("definitly", "definitely"),
            ("defibnitely", "definitely"),
            ("dont", "don't"),
            ("Teh", "the"),
            ("TEH", "the"),
            ("monday", "Monday"),
            ("i", "I"),
            ("england", "England"),
            ("ragland", "Ragland"),
            ("raglamd", "Ragland"),
            ("ofthe", "of the"),
            ("thisbis", "this is"),
        ] {
            let case = Case::of(typed);
            let wanted = (typed != word).then(|| word.to_owned());
            assert_eq!(
                case.correction(),
                wanted,
                "{typed}: {:?}",
                case.read(Extent::Whole)
            );
        }
    }

    #[test]
    fn a_name_with_an_s_after_it_is_read_by_the_name() {
        for (typed, word) in [
            ("raglamd's", "Ragland's"),
            ("raglamd\u{2019}s", "Ragland\u{2019}s"),
            ("ragland's", "Ragland's"),
            ("hlep's", "help's"),
            // One the list has as it is.
            ("ti's", "it's"),
        ] {
            let case = Case::of(typed);
            let corrected = case.correction();
            assert_eq!(
                corrected.as_deref(),
                Some(word),
                "{typed}: {:?}",
                case.read(Extent::Whole)
            );
        }
        for typed in ["xiulan's", "it's", "ship's", "Ragland's", "tv's"] {
            let case = Case::of(typed);
            assert_eq!(
                case.correction(),
                None,
                "{typed}: {:?}",
                case.read(Extent::Whole)
            );
        }
    }

    #[test]
    fn what_may_well_be_meant_is_left_alone() {
        for typed in [
            // Also the name of a contact.
            "field",
            "Field",
            // Words, whatever is commoner.
            "ten",
            "its",
            "well",
            "hell",
            "he",
            "ship",
            "Monday",
            "MONDAY",
            // No words, and like none.
            "xkcd",
            "hsbc",
            "taiuan",
            "u",
            // Written on purpose.
            "tHe",
            "iHpone",
            "th3",
            "mp3",
            "don't",
            "don\u{2019}t",
        ] {
            let case = Case::of(typed);
            assert_eq!(
                case.correction(),
                None,
                "{typed}: {:?}",
                case.read(Extent::Whole)
            );
        }
    }

    /// `thr`: the last touch on the edge towards `e`, or well inside `r`.
    #[test]
    fn where_a_key_was_hit_tells_a_slip_from_a_letter_meant() {
        let share = |x: f32| {
            let off = [(0.0, 0.0), (0.0, 0.0), (x, 0.0)];
            let case = Case {
                off: Some(&off),
                ..Case::of("thr")
            };
            let (readings, _) = case.read(Extent::Whole);
            let the = readings.iter().find(|reading| reading.text == "the");
            the.map_or(0.0, |reading| reading.probability)
        };
        assert!(share(-0.45) > 0.98, "{}", share(-0.45));
        assert!(share(-0.45) > share(0.0) && share(0.0) > share(0.45));
    }

    /// Without the touches a neighbouring key is as likely as it is on average.
    #[test]
    fn letters_without_a_touch_count_as_hit_anywhere_in_their_keys() {
        let keyboard = qwerty();
        let of = |letter: char| unit_of_letter(letter).unwrap();
        let unknown = touches("r", None);
        let centred = touches("r", Some(&[]));
        assert!(unknown.hit(of('r'), 0) < 0.01);
        for (letter, least) in [('e', 1.5), ('d', 2.0), ('p', 8.0)] {
            assert!(unknown.hit(of(letter), 0) > least, "{letter}");
            assert!(
                unknown.hit(of(letter), 0) <= centred.hit(of(letter), 0),
                "{letter}"
            );
        }
        assert!(unknown.hit(crate::keyboard::O_DOT, 0).is_infinite());
        // Shares of the keys sum up to one finger.
        let all: f32 = keyboard
            .keys()
            .map(|(unit, _)| (-unknown.hit(unit, 0)).exp() - (-slip::WRONG).exp())
            .sum();
        assert!((1.1..1.5).contains(&all), "{all}");
    }

    #[test]
    fn the_word_before_decides_between_words_as_near() {
        let first = |previous| {
            let case = Case {
                previous,
                ..Case::of("thwn")
            };
            case.words(Extent::Whole)[0].clone()
        };
        assert_eq!(first("way"), "then");
        // A word as it stands needs more than that: `he` after `should`.
        let case = Case {
            previous: "should",
            off: Some(&[(-0.2, 0.3), (0.0, 0.0)]),
            ..Case::of("he")
        };
        assert_eq!(case.correction(), None);
        assert!(case.words(Extent::Whole).contains(&"be".to_owned()));
    }

    #[test]
    fn a_name_is_kept_where_its_capital_or_the_checker_says_so() {
        let change = |typed, previous, known_as| {
            let case = Case {
                previous,
                known_as,
                ..Case::of(typed)
            };
            case.correction()
        };
        // `Helo` in the middle of a sentence is likelier a name than `helo` is.
        let share = |typed| {
            let case = Case {
                previous: "in",
                ..Case::of(typed)
            };
            let (readings, _) = case.read(Extent::Whole);
            let as_typed = readings.iter().find(|reading| reading.text == typed);
            as_typed.map_or(0.0, |reading| reading.probability)
        };
        assert!(share("Helo") > 5.0 * share("helo"));
        // The checker knows the word: it stays, with its capital.
        assert_eq!(change("hebert", "", ""), Some("herbert".to_owned()));
        assert_eq!(change("hebert", "", "hebert"), None);
        assert_eq!(change("hebert", "", "Hebert"), Some("Hebert".to_owned()));
    }

    #[test]
    fn a_word_is_one_of_a_list_or_one_the_checker_knows() {
        let is_word = |text, known_as| {
            let (english, own) = (english(), own_words(["Ragland"].into_iter()));
            let typed = Typed {
                text,
                touches: &touches(text, None),
                previous: "",
                known_as,
            };
            typed.is_word(&Words {
                english: &english,
                own: &own,
            })
        };
        for word in ["the", "The", "monday", "don't", "ragland", "a", "i"] {
            assert!(is_word(word, ""), "{word}");
        }
        for word in ["dont", "teh", "hebert", "u", ""] {
            assert!(!is_word(word, ""), "{word}");
        }
        assert!(is_word("taiuan", "taiuan"));
        // It is one with its capital only.
        assert!(!is_word("hebert", "Hebert"));
    }

    #[test]
    fn a_beginning_offers_the_words_that_go_on_with_it() {
        let mut words = Case::of("th").words(Extent::Beginning);
        words.retain(|word| word != "th");
        assert_eq!(words[..3], ["the", "this", "they"]);
        let slipped = Case::of("defunit").words(Extent::Beginning);
        assert_eq!(slipped[0], "definitely");
        assert_eq!(Case::of("rag").words(Extent::Beginning)[0], "Ragland");
        let words = Case::of("i").words(Extent::Beginning);
        assert!(words[..4].contains(&"I".to_owned()), "{words:?}");
    }

    #[test]
    fn probabilities_are_shares_of_one_and_the_word_typed_is_among_them() {
        for typed in ["helo", "xkcd", "h3llo", "don't", "a"] {
            for extent in [Extent::Whole, Extent::Beginning] {
                let (readings, _) = Case::of(typed).read(extent);
                let total: f32 = readings.iter().map(|reading| reading.probability).sum();
                assert!((total - 1.0).abs() < 1e-3, "{typed}: {total}");
                assert!(
                    readings.iter().any(|reading| plain(&reading.text) == typed),
                    "{typed}"
                );
            }
        }
        assert!(Case::of("").read(Extent::Whole).0.is_empty());
    }

    /// Numbers that look random and are the same every time.
    struct Numbers(u64);

    impl Numbers {
        fn next(&mut self, below: usize) -> usize {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 40) as usize % below
        }

        fn word(&mut self, letters: &[u8]) -> String {
            (0..2 + self.next(6))
                .map(|_| char::from(letters[self.next(letters.len())]))
                .collect()
        }
    }

    /// The bound may leave out no word that belongs to the result.
    #[test]
    fn the_search_finds_what_trying_every_word_finds() {
        let mut numbers = Numbers(7);
        for round in 0..200 {
            let letters = b"asdewqsz";
            let list: Vec<(String, f32)> = (0..150)
                .map(|_| (numbers.word(letters), numbers.next(12) as f32))
                .filter(|(word, _)| WordPath::of_letters(word).is_some())
                .collect();
            let words: Vocabulary = vocabulary(
                &list
                    .iter()
                    .map(|(word, cost)| (&word[..], *cost))
                    .collect::<Vec<_>>(),
            );
            let typed = numbers.word(letters);
            let off: Vec<(f32, f32)> = (0..typed.len())
                .map(|_| {
                    let mut share = || numbers.next(100) as f32 / 100.0 - 0.5;
                    (share(), share())
                })
                .collect();
            let touches = touches(&typed, Some(&off));
            for unfinished in [false, true] {
                let mut search = Search {
                    touches: &touches,
                    unfinished,
                    typed: f32::INFINITY,
                    found: Vec::new(),
                };
                let (root, row) = (words.root(), touches.first_row());
                search.visit(
                    &words,
                    root,
                    WordPath::default(),
                    0,
                    None,
                    &row,
                    f32::INFINITY,
                );
                let mut all: Vec<f32> = list
                    .iter()
                    .map(|(word, _)| word)
                    .collect::<std::collections::BTreeSet<_>>()
                    .into_iter()
                    .map(|word| {
                        let path = WordPath::of_letters(word).unwrap();
                        let (_, cost) = words.find(word).unwrap();
                        cost + touches.cost_as(&path, unfinished)
                    })
                    .collect();
                all.sort_by(f32::total_cmp);
                all.truncate(SHORTLIST);
                let mut found: Vec<f32> = search.found.iter().map(|found| found.cost).collect();
                let farthest = all[0] + FARTHEST;
                all.retain(|cost| *cost < farthest);
                found.retain(|cost| *cost < farthest);
                assert_eq!(found.len(), all.len(), "round {round}");
                for (found, wanted) in found.iter().zip(&all) {
                    assert!(
                        (found - wanted).abs() < 1e-3,
                        "round {round}: {found} {wanted}"
                    );
                }
            }
        }
    }
}
