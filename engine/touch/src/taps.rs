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
use crate::keyboard::{plain_letter, unit_of_letter, Keyboard, UNIT_COUNT};
use crate::reading::{ranked, Reading};
use crate::vocabulary::{Place, Step, Vocabulary, WordPath, MAX_KEYS};

/// Words the search hands on to be ranked with the word before.
const SHORTLIST: usize = 80;
/// How much more than the best word, or the letters as typed, a word may cost and still be handed
/// on: about as much as the word before makes up for.
const FARTHEST: f32 = 7.0;
/// The most the touches of a word may cost: [`MOST_SLIPS`] and as much as
/// [`SLIPS_PER_TOUCH`] for each of them.
const MOST_SLIPS: f32 = 12.0;
/// The same for each of several words typed in one run: a letter that is quite another, or two
/// that were hit beside their keys.
const MOST_SLIPS_IN_A_RUN: f32 = 9.0;
const SLIPS_PER_TOUCH: f32 = 1.2;
/// The most touches read as one word.
pub const MOST_TAPS: usize = MAX_KEYS;

/// What goes wrong on the way from a word to its touches, as −ln p. A touch costs nothing where
/// the key meant is hit in the middle.
pub(crate) mod slip {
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
pub(crate) const UNLISTED: f32 = 3.3;
/// A digit of such a word.
const DIGIT: f32 = 5.0;
/// A word drawn out on purpose (`sooo`), on top of the word: one use in a thousand.
const DRAWN_OUT: f32 = 7.0;
/// The most letters of a word that are drawn out: each doubles the words to try.
const MOST_DRAWN_OUT: usize = 3;
/// The most a word costs that the platform's spelling checker knows and the list does not.
const KNOWN_ELSEWHERE: f32 = 12.0;
/// How much less a word no list has costs when the user gave it a capital: it is a name.
const CAPITAL: f32 = 3.0;
/// An abbreviation no list has (`HDR`), on top of its letters, of which any may follow any.
const ABBREVIATION: f32 = 4.0;
/// A word with `'s` after it, on top of the word, and the least the word itself costs then.
const POSSESSIVE: f32 = 4.5;
const COMMONEST_OWNER: f32 = 7.0;
/// A word of the user's with an `s` after it, on top of the word. Of the listed words there is one
/// use with an `s` for five without.
const PLURAL: f32 = 1.6;
/// How likely another word must be to be written in place of letters that are no word, in place
/// of a word, and, among the words on the same keys, in place of one that lacks only its
/// apostrophe (`its`).
const LIKELY_ENOUGH: f32 = 0.7;
const OVER_A_WORD: f32 = 0.95;
/// What a name only the user has may cost more by its touches than letters nobody knows that begin
/// with a capital inside a sentence, to be written for them: about one slip. What is further off is
/// another name.
const MOST_OVER_A_NAME: f32 = 7.0;
const OVER_A_TWIN: f32 = 0.9;
/// A word left unfinished for the space to write the rest of it, and how likely that word must
/// be.
pub(crate) const STOPPED: f32 = 3.0;
const SURE_TO_FINISH: f32 = 0.6;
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

impl Tap {
    /// What the touch costs for each key that may have been meant on `keyboard`, infinite for one
    /// that is not there, and for the space bar.
    pub(crate) fn key_costs(&self, keyboard: &Keyboard) -> ([f32; UNIT_COUNT], f32) {
        let wrong = (-slip::WRONG).exp();
        let cost = |likely: f32| -(likely + wrong).ln();
        let row_height = keyboard.row_height();
        let typed = self.unit.and_then(|unit| keyboard.centre(unit));
        let likely = |centre: Point, slack: f32| {
            let off = |at: Point| {
                let aside = ((at.x - centre.x).abs() - slack).max(0.0);
                (aside, (at.y - centre.y) / row_height)
            };
            match (self.at.map(off), typed.map(off)) {
                (Some((aside, down)), _) => {
                    peak_share(aside, slip::SPREAD.0) * peak_share(down, slip::SPREAD.1)
                }
                (None, Some((aside, down))) => {
                    key_share(aside, slip::SPREAD.0) * key_share(down, slip::SPREAD.1)
                }
                (None, None) => 0.0,
            }
        };
        let mut hits = [f32::INFINITY; UNIT_COUNT];
        for (unit, centre) in keyboard.keys() {
            hits[usize::from(unit)] = cost(likely(centre, 0.0));
        }
        let (bar, half) = keyboard.space_bar();
        (hits, cost(likely(bar, half)))
    }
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
        let (hits, spaces): (Vec<_>, Vec<_>) =
            taps.iter().map(|tap| tap.key_costs(keyboard)).unzip();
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
    pub(crate) fn first(&self, count: usize) -> Self {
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
    pub(crate) fn as_typed(&self, range: Range<usize>) -> f32 {
        range
            .filter_map(|index| Some(self.hit(self.taps[index].unit?, index)))
            .sum()
    }

    /// What the touches of a word cost at most that is nearly the letters as typed.
    fn few_slips(&self) -> f32 {
        self.as_typed(0..self.len()) + MOST_SLIPS
    }

    /// The letters typed by the touches `range`, in lower case; a digit is a `#`.
    pub(crate) fn letters(&self, range: Range<usize>) -> String {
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

/// What the first touches cost as the keys in hand so far: `cells[i]` is the least the first `i`
/// of them do. Those outside `from..=to` cost too much to lead anywhere.
#[derive(Clone, Copy)]
struct Row {
    cells: [f32; MOST_TAPS + 1],
    from: usize,
    to: usize,
}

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
    /// The row before the first key of a word that begins behind the first `start` touches.
    fn first_row(&self, start: usize) -> Row {
        let mut cells = [f32::INFINITY; MOST_TAPS + 1];
        for (index, cell) in cells[start..=self.len()].iter_mut().enumerate() {
            *cell = index as f32 * slip::STRAY;
        }
        let (from, to) = (start, self.len());
        Row { cells, from, to }
    }

    /// The row after one more key, `unit`. `before` is the row in front of it and `earlier` the
    /// one before that, with the key between the two. None where all the touches cost `limit` or
    /// more, whatever follows.
    fn next_row(
        &self,
        earlier: Option<(&Row, u8)>,
        before: &Row,
        unit: u8,
        written: Written,
        limit: f32,
    ) -> Option<Row> {
        let (once, twice) = written.costs();
        let was = &before.cells;
        let mut cells = [f32::INFINITY; MOST_TAPS + 1];
        let mut active: Option<(usize, usize)> = None;
        for index in before.from..=self.len() {
            let mut least = was[index] + slip::LEFT_OUT;
            if index > 0 {
                let hit = self.hit(unit, index - 1);
                least = least
                    .min(was[index - 1] + hit + once)
                    .min(cells[index - 1] + slip::STRAY);
                if index > 1 {
                    let hit_before = self.hit(unit, index - 2);
                    least = least.min(was[index - 2] + hit_before + hit + twice);
                    if let Some((earlier, previous)) = earlier {
                        let swapped = hit_before + self.hit(previous, index - 1) + slip::SWAPPED;
                        least = least.min(earlier.cells[index - 2] + swapped);
                    }
                }
            }
            if least + self.rest[index] < limit {
                cells[index] = least;
                active = Some((active.map_or(index, |(from, _)| from), index));
            } else if index > before.to + 2 {
                break;
            }
        }
        active.map(|(from, to)| Row { cells, from, to })
    }

    /// The least the touches cost as the whole of `path` and as a beginning of it; what would
    /// cost `limit` or more, whatever follows, counts as impossible.
    fn cost_as(&self, path: &WordPath, limit: f32) -> (f32, f32) {
        let (row, begun) = self.row_after(path, self.first_row(0), limit);
        (
            row.map_or(f32::INFINITY, |row| row.cells[self.len()]),
            begun,
        )
    }

    /// The row after all of `path`, which begins where `first` is, and the least that all the
    /// touches cost as a beginning of it.
    fn row_after(&self, path: &WordPath, first: Row, limit: f32) -> (Option<Row>, f32) {
        let mut earlier = None;
        let mut before = first;
        let mut begun = f32::INFINITY;
        for (index, unit) in path.units().enumerate() {
            let written = if path.is_doubled(index) {
                Written::Twice
            } else {
                Written::Once
            };
            let after = earlier.as_ref().map(|(row, unit)| (row, *unit));
            let Some(row) = self.next_row(after, &before, unit, written, limit) else {
                return (None, begun);
            };
            earlier = Some((before, unit));
            before = row;
            begun = begun.min(row.cells[self.len()]);
        }
        (Some(before), begun)
    }
}

/// The words that explain the touches best, cheapest first: what each costs, with its touches.
struct Shortlist {
    found: Vec<(f32, String)>,
    /// What the letters cost as typed.
    typed: f32,
}

impl Shortlist {
    /// An empty one, or, without a cost for the letters as typed, one that takes no word.
    fn new(typed: Option<f32>) -> Self {
        Self {
            found: Vec::new(),
            typed: typed.unwrap_or(f32::NEG_INFINITY),
        }
    }

    /// What a word must cost less than to enter it.
    fn bar(&self) -> f32 {
        let best = self.found.first().map_or(self.typed, |(best, _)| *best);
        let hopeless = best.min(self.typed) + FARTHEST;
        match self.found.get(SHORTLIST - 1) {
            Some((last, _)) => last.min(hopeless),
            None => hopeless,
        }
    }

    fn take(&mut self, cost: f32, text: impl FnOnce() -> String) {
        if cost < self.bar() {
            let at = self.found.partition_point(|(found, _)| *found <= cost);
            self.found.insert(at, (cost, text()));
            self.found.truncate(SHORTLIST);
        }
    }
}

/// A search of the vocabularies for the words that explain the touches best, which leaves a
/// branch as soon as no word in it can enter the result any more.
struct Search<'a> {
    touches: &'a Touches,
    /// What the touches of a word must cost less than.
    most_slips: f32,
    /// The words the touches may be all of.
    whole: Shortlist,
    /// The words they may be the beginning of, or all of.
    begun: Shortlist,
}

/// One more key on the way to words.
struct Branch {
    step: Step,
    row: Option<Row>,
    /// The least the touches cost as a beginning of the keys up to here.
    begun: f32,
    /// The least a word of the branch costs.
    least: f32,
}

impl Search<'_> {
    /// Searches the words of `vocabulary` that go on from `place`, which the `depth` keys of
    /// `path` lead to. `before` is the row after them, None where only words begun by then are
    /// left, and `earlier` the one before the last of them, with that key; `begun` is the least
    /// the touches cost as a beginning of them.
    #[allow(clippy::too_many_arguments)]
    fn visit(
        &mut self,
        vocabulary: &Vocabulary,
        place: Place,
        path: WordPath,
        depth: usize,
        earlier: Option<(&Row, u8)>,
        before: Option<&Row>,
        begun: f32,
    ) {
        if depth == MAX_KEYS {
            return;
        }
        // The best branch first: it raises the bar for the others.
        let mut branches = Vec::new();
        for step in vocabulary.steps(place) {
            let limit = self.most_slips.min(self.bar() - step.lowest_cost);
            let row = before.and_then(|before| {
                self.touches
                    .next_row(earlier, before, step.unit, Written::Either, limit)
            });
            let begun = row.map_or(begun, |row| begun.min(row.cells[self.touches.len()]));
            let least = self.least(row.as_ref(), begun) + step.lowest_cost;
            if least < self.bar() {
                branches.push(Branch {
                    step,
                    row,
                    begun,
                    least,
                });
            }
        }
        branches.sort_unstable_by(|a, b| a.least.total_cmp(&b.least));
        for branch in &branches {
            if branch.least >= self.bar() {
                break;
            }
            let Branch {
                step, row, begun, ..
            } = branch;
            let path = path.with(depth, step.unit);
            for (word, cost) in vocabulary.words_at(step.to) {
                if cost >= self.bar() {
                    break;
                }
                let path = vocabulary.path(word, &path);
                let limit = self.most_slips.min(self.bar() - cost);
                let (whole, begun) = self.touches.cost_as(&path, limit);
                let text = || vocabulary.text(word, &path);
                self.whole.take(cost + whole, text);
                self.begun.take(cost + begun, text);
            }
            let before = before.map(|row| (row, step.unit));
            self.visit(
                vocabulary,
                step.to,
                path,
                depth + 1,
                before,
                row.as_ref(),
                *begun,
            );
        }
    }

    /// The least the touches cost in a branch whose last row is `row`.
    fn least(&self, row: Option<&Row>, begun: f32) -> f32 {
        let begun = if self.begun.typed.is_finite() {
            begun
        } else {
            f32::INFINITY
        };
        row.map_or(begun, |row| {
            let active = row.from..=row.to;
            row.cells[active.clone()]
                .iter()
                .zip(&self.touches.rest[active])
                .fold(begun, |least, (cost, rest)| least.min(cost + rest))
        })
    }

    /// What a word must cost less than to enter either result.
    fn bar(&self) -> f32 {
        self.whole.bar().max(self.begun.bar())
    }
}

/// What touches cost as words of a vocabulary typed in one run, with the slips a hand makes.
pub(crate) struct Run<'a> {
    touches: &'a Touches,
    vocabulary: &'a Vocabulary,
    /// What all the words must cost less than.
    most: f32,
    /// `whole[i]`: the first `i` touches as words.
    pub whole: Vec<f32>,
    /// All of them, where the last word is not finished.
    pub unfinished: f32,
}

/// Where a word of a run begins.
struct Beginning {
    /// What the words in front of it cost.
    before: f32,
    /// What its touches and those behind it must cost less than.
    most_slips: f32,
    row: Row,
}

impl<'a> Run<'a> {
    pub fn new(touches: &'a Touches, vocabulary: &'a Vocabulary, most: f32) -> Self {
        let mut whole = vec![f32::INFINITY; touches.len() + 1];
        whole[0] = 0.0;
        Self {
            touches,
            vocabulary,
            most,
            whole,
            unfinished: f32::INFINITY,
        }
    }

    /// Lets a word begin behind the first `start` touches. Those that begin further in front have
    /// had their turn.
    pub fn go_on_from(&mut self, start: usize) {
        let touches = self.touches;
        let beginning = Beginning {
            before: self.whole[start],
            most_slips: touches.as_typed(start..touches.len()) + MOST_SLIPS_IN_A_RUN,
            row: touches.first_row(start),
        };
        if beginning.before < self.most {
            let root = self.vocabulary.root();
            let first = &beginning.row;
            self.visit(&beginning, root, WordPath::default(), 0, None, first);
        }
    }

    /// Tries the words that go on from `place`, which the `depth` keys of `path` lead to, with
    /// `before` and `earlier` as for [`Search::visit`].
    fn visit(
        &mut self,
        beginning: &Beginning,
        place: Place,
        path: WordPath,
        depth: usize,
        earlier: Option<(&Row, u8)>,
        before: &Row,
    ) {
        if depth == MAX_KEYS {
            return;
        }
        let (touches, vocabulary) = (self.touches, self.vocabulary);
        let most = self.most - beginning.before;
        let limit = |cost: f32| beginning.most_slips.min(most - cost);
        for step in vocabulary.steps(place) {
            let slips = limit(step.lowest_cost);
            let row = touches.next_row(earlier, before, step.unit, Written::Either, slips);
            let Some(row) = row else {
                continue;
            };
            let path = path.with(depth, step.unit);
            let begun = beginning.before + step.lowest_cost + row.cells[touches.len()];
            self.unfinished = self.unfinished.min(begun);
            for (word, cost) in vocabulary.words_at(step.to) {
                let path = vocabulary.path(word, &path);
                let (row, _) = touches.row_after(&path, beginning.row, limit(cost));
                for (whole, slips) in self
                    .whole
                    .iter_mut()
                    .zip(row.iter().flat_map(|row| row.cells))
                {
                    *whole = whole.min(beginning.before + cost + slips);
                }
            }
            let earlier = Some((before, step.unit));
            self.visit(beginning, step.to, path, depth + 1, earlier, &row);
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
    /// Those the keyboard has learned from what the user types.
    pub learned: &'a Vocabulary,
}

impl Words<'_> {
    fn vocabularies(&self) -> [&Vocabulary; 3] {
        [&self.english.words, self.own, self.learned]
    }

    /// The words that `letters` (a-z) spell (`its` and `it's`), as they are written, with their
    /// costs.
    fn spelled<'b>(&'b self, letters: &'b str) -> impl Iterator<Item = (String, f32)> + 'b {
        let of_one_letter = ONE_LETTER_WORDS
            .iter()
            .filter(move |(key, ..)| letters.chars().eq([*key]))
            .map(|&(_, text, cost)| (text.to_owned(), cost));
        let listed = self.vocabularies().into_iter();
        of_one_letter.chain(listed.flat_map(move |words| words.spelled(letters)))
    }

    /// The likeliest of them.
    pub(crate) fn find(&self, letters: &str) -> Option<(String, f32)> {
        self.spelled(letters).min_by(|a, b| a.1.total_cmp(&b.1))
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

impl<'a> Typed<'a> {
    /// What the word costs as a word of its own that no list has, or, not `whole`, as the
    /// beginning of one.
    fn cost(&self, words: &Words, whole: bool) -> f32 {
        let touches = self.touches;
        let letters = touches.letters(0..touches.len());
        let spelled = |letters: &str| {
            let digits = letters.chars().filter(|&letter| letter == '#').count();
            UNLISTED + words.english.spelling.cost(letters, whole) + digits as f32 * DIGIT
        };
        let mut cost = spelled(&letters);
        for word in undrawn(&letters) {
            let listed = words.find(&word).map_or(f32::INFINITY, |(_, cost)| cost);
            cost = cost.min(DRAWN_OUT + listed.min(spelled(&word)));
        }
        if !self.known_as.is_empty() {
            cost = cost.min(KNOWN_ELSEWHERE);
        }
        // The first word of a sentence has its capital from the keyboard.
        if !self.previous.is_empty() && self.text.starts_with(char::is_uppercase) {
            cost -= CAPITAL;
        }
        // Who shouts does so for more than a word.
        if is_in_capitals(self.text) && !is_in_capitals(self.previous) {
            cost = cost.min(ABBREVIATION + letters.len() as f32 * 26f32.ln());
        }
        cost + touches.as_typed(0..touches.len())
    }

    /// Whether it was written this way on purpose: with digits (`mp3`), with capitals in the
    /// middle of it (`iPhone`), with an apostrophe in front or behind (`parents'`, `'em`), or
    /// with one letter again and again (`mmm`).
    fn is_deliberate(&self) -> bool {
        let letters = || self.text.chars().filter(|letter| letter.is_alphabetic());
        self.text.contains(|letter: char| letter.is_numeric())
            || letters().skip(1).any(char::is_uppercase) && !letters().all(char::is_uppercase)
            || self.text.starts_with(APOSTROPHES)
            || self.text.ends_with(APOSTROPHES)
            || letters().count() > 2
                && self
                    .touches
                    .taps
                    .windows(2)
                    .all(|two| two[0].unit == two[1].unit)
    }

    /// Whether `text` is the word typed, whatever its capitals.
    pub(crate) fn is(&self, text: &str) -> bool {
        plain(text) == plain(self.text)
    }

    /// Whose something is, where the word says so with `'s` at its end, and that end.
    pub(crate) fn owner(&self) -> Option<(&'a str, &'a str)> {
        let (owner, s) = self.text.rsplit_once(APOSTROPHES)?;
        s.eq_ignore_ascii_case("s")
            .then(|| (owner, &self.text[owner.len()..]))
    }

    /// Whether a name was typed, by its capital, that is more than a slip away from `text`, which
    /// only the user has: a contact's or one they taught the keyboard.
    pub(crate) fn is_another_name(&self, text: &str, words: &Words) -> bool {
        let letters: String = text.chars().filter_map(plain_letter).collect();
        let has = |words: &Vocabulary| words.spelled(&letters).any(|(word, _)| word == text);
        let has_capital = !self.previous.is_empty() && self.text.starts_with(char::is_uppercase);
        let is_users_own = has(words.learned) || has(words.own);
        if !has_capital || !is_users_own || has(&words.english.words) {
            return false;
        }
        let as_typed = self.touches.as_typed(0..self.touches.len());
        WordPath::of_letters(&letters).is_some_and(|path| {
            self.touches.cost_as(&path, f32::INFINITY).0 - as_typed > MOST_OVER_A_NAME
        })
    }

    /// The word the keyboard has learned that was typed, as it is to be written.
    pub(crate) fn learned(&self, words: &Words) -> Option<String> {
        self.found_in(words.learned)
    }

    /// The same of the names of the user's contacts.
    fn contact(&self, words: &Words) -> Option<String> {
        self.found_in(words.own)
    }

    fn found_in(&self, users: &Vocabulary) -> Option<String> {
        let letters = self.touches.letters(0..self.touches.len());
        let mut spelled = users.spelled(&letters).map(|(text, _)| text);
        spelled.find(|text| self.is(text))
    }

    /// Whether what was typed is a word as it stands: a listed one, drawn out or not, or one the
    /// checker knows.
    pub fn is_word(&self, words: &Words) -> bool {
        let letters = self.touches.letters(0..self.touches.len());
        !self.known_as.is_empty() && self.known_as == self.text
            || words.spelled(&letters).any(|(text, _)| self.is(&text))
            || undrawn(&letters)
                .iter()
                .any(|word| words.find(word).is_some())
    }
}

/// What a word as it was typed may mean.
#[derive(Debug, Default)]
pub struct Meanings {
    /// The words that may be meant, likeliest first, the one typed among them: what a finished
    /// word may be, or what an unfinished one may become. A word is written as its list has it,
    /// one that no list has as the checker writes it or as it was typed.
    pub readings: Vec<Reading>,
    /// What is to be written in its place where it ends here; None to leave it.
    pub correction: Option<String>,
    /// The same where the space that ends it may also write the rest of it.
    pub completion: Option<String>,
}

/// Reads a word, which may go on unless it is `finished`.
pub fn read(typed: &Typed, finished: bool, words: &Words) -> Meanings {
    if typed.touches.is_empty() {
        return Meanings::default();
    }
    let (mut whole, mut begun) = costs(typed, !finished, None, words);
    let mut forms = possessives(typed, words);
    forms.extend(in_other_number(typed, words));
    whole.extend(forms.iter().cloned());
    let correction = correction(typed, &ranked(whole.clone()), words);
    if finished {
        return Meanings {
            readings: ranked(whole),
            completion: correction.clone(),
            correction,
        };
    }
    let completion = completion(typed, whole, &begun, correction.as_deref(), words);
    begun.extend(forms);
    Meanings {
        readings: ranked(begun),
        correction,
        completion,
    }
}

/// Words that may be meant, with what each costs as −ln p up to a constant.
pub type Costs = Vec<(f32, String)>;

/// What `typed` costs as each word it may be, and, where it may go on, as each it may become.
/// Where the touches may be something else, which costs `other`, only words with little wrong
/// about them are found, and only those that are not hopeless beside it.
pub(crate) fn costs(
    typed: &Typed,
    goes_on: bool,
    other: Option<f32>,
    words: &Words,
) -> (Costs, Costs) {
    let touches = typed.touches;
    let english = words.english;
    let as_typed = (
        typed.cost(words, true),
        goes_on.then(|| typed.cost(words, false)),
    );
    let bar = |as_typed: f32| other.map_or(as_typed, |other| other.min(as_typed));
    let mut search = Search {
        touches,
        most_slips: if other.is_some() {
            touches.few_slips()
        } else {
            MOST_SLIPS + SLIPS_PER_TOUCH * touches.len() as f32
        },
        whole: Shortlist::new(Some(bar(as_typed.0))),
        begun: Shortlist::new(as_typed.1.map(bar)),
    };
    for vocabulary in words.vocabularies() {
        search.visit(
            vocabulary,
            vocabulary.root(),
            WordPath::default(),
            0,
            None,
            Some(&touches.first_row(0)),
            f32::INFINITY,
        );
    }
    // Nobody types an apostrophe by accident: it has no key among the letters.
    let has_apostrophe = plain(typed.text).contains('\'');
    let weighed = |found: Shortlist, as_typed: f32| {
        let mut costs: Costs = found
            .found
            .into_iter()
            .map(|(cost, text)| {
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
        costs
    };
    let mut whole = weighed(search.whole, as_typed.0);
    if !has_apostrophe {
        whole.extend(two_words(typed, words));
    }
    let begun = as_typed.1.map(|cost| weighed(search.begun, cost));
    (whole, begun.unwrap_or_default())
}

/// The readings of a word typed with `'s` at its end as somebody's or something's, whose name
/// was typed before it. The word list has those that are short for two words (`it's`).
fn possessives(typed: &Typed, words: &Words) -> Costs {
    let Some((owner, end)) = typed.owner() else {
        return Vec::new();
    };
    let count = typed.touches.len() - 1;
    if count < 3 || owner.contains(APOSTROPHES) {
        return Vec::new();
    }
    let owner = Typed {
        text: owner,
        touches: &typed.touches.first(count),
        previous: typed.previous,
        known_as: "",
    };
    let s = typed.touches.as_typed(count..count + 1);
    let (owners, _) = costs(&owner, false, None, words);
    owners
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

/// What was typed read as a word that only the user has, but for an `s` at its end: one more for
/// several of it (`bobas`), or one less for a single one, which is as likely. Of its own words the
/// list has both.
fn in_other_number(typed: &Typed, words: &Words) -> Option<(f32, String)> {
    let touches = 0..typed.touches.len();
    let letters = typed.touches.letters(touches.clone());
    let singular = letters.trim_end_matches('s');
    let is_plural = singular != letters;
    let known = if is_plural {
        singular.to_owned()
    } else {
        format!("{letters}s")
    };
    // An `s` at the end of a contact belongs to the name.
    let own = is_plural.then_some(words.own);
    own.into_iter()
        .chain([words.learned])
        .flat_map(|users| users.spelled(&known))
        .filter_map(|(text, cost)| {
            let cost = cost - words.english.gain(typed.previous, &text);
            Some(if is_plural {
                (cost + PLURAL, format!("{text}s"))
            } else {
                (cost, text.strip_suffix('s')?.to_owned())
            })
        })
        .find(|(_, text)| typed.is(text))
        .map(|(cost, text)| (cost + typed.touches.as_typed(touches), text))
}

/// What is to be written in place of a word that ends here, if anything: the likeliest of the
/// words it may be, `readings`, where it is likely enough to be written unasked.
pub(crate) fn correction(typed: &Typed, readings: &[Reading], words: &Words) -> Option<String> {
    let best = readings.first()?;
    let has_capital = |text: &str| text.contains(char::is_uppercase);
    let wants_capital = |text: &str| !has_capital(typed.text) && has_capital(text);
    let is_same = typed.is(&best.text);
    let is_word = typed.is_word(words);
    // A word in capitals is meant as it is (`ID` is no `I'd`).
    let is_in_capitals = !typed.text.contains(char::is_lowercase);
    if typed.is_deliberate() || is_word && is_in_capitals {
        return None;
    }
    // So is one the user has taught the keyboard, whatever else is likely. At most it lacks its
    // capitals (`hdr`, and `Hdr` at the beginning of a sentence, for `HDR`).
    if let Some(learned) = typed.learned(words) {
        // A name learned without its capital may have become a contact's since.
        let written = typed.contact(words).unwrap_or(learned);
        let has_inner_capital = written.chars().skip(1).any(char::is_uppercase);
        return (has_inner_capital || wants_capital(&written)).then_some(written);
    }
    if is_same && !wants_capital(&best.text) {
        return None;
    }
    let keys = on_keys_of(&best.text, readings);
    let is_sure = if same_keys(typed.text, &best.text) {
        // The question is only how the word is written: with a capital (`monday`, but `hunter` is
        // a word and may be the name of a contact) or with an apostrophe (`its`).
        let needed = if is_same || !is_word {
            LIKELY_ENOUGH
        } else {
            OVER_A_TWIN
        };
        best.probability >= needed * keys
    } else {
        // `its` and `it's` count together: either is better than `itd`.
        let needed = if is_word { OVER_A_WORD } else { LIKELY_ENOUGH };
        typed.touches.len() > 1 && keys >= needed && !typed.is_another_name(&best.text, words)
    };
    is_sure.then(|| best.text.clone())
}

/// How likely the word meant has the keys of `text`, with whatever capitals and apostrophes.
fn on_keys_of(text: &str, readings: &[Reading]) -> f32 {
    let on_keys = readings
        .iter()
        .filter(|reading| same_keys(&reading.text, text));
    on_keys.map(|reading| reading.probability).sum()
}

/// What a space that may write the rest of a word is to write in its place, if anything: of the
/// words it may be, `whole`, and those it may become, `begun`, the likeliest. A word is never
/// gone on with (`he` stays), and letters that are more likely the beginning of a word than all
/// of it are not corrected to another (`tomor` is no `tumor`).
fn completion(
    typed: &Typed,
    whole: Costs,
    begun: &[(f32, String)],
    correction: Option<&str>,
    words: &Words,
) -> Option<String> {
    let least = |costs: &[(f32, String)]| {
        let costs = costs.iter().map(|(cost, _)| *cost);
        costs.fold(f32::INFINITY, f32::min)
    };
    let correction = || correction.map(str::to_owned);
    if typed.is_deliberate() || typed.touches.len() < 2 || typed.is_word(words) {
        return correction();
    }
    let begun: Costs = begun
        .iter()
        .filter(|(_, text)| !typed.is(text))
        .map(|(cost, text)| (cost + STOPPED, text.clone()))
        .collect();
    if least(&whole) <= least(&begun) {
        return correction();
    }
    let readings = ranked(whole.into_iter().chain(begun));
    let best = readings.first()?;
    (on_keys_of(&best.text, &readings) >= SURE_TO_FINISH).then(|| best.text.clone())
}

/// The plain apostrophe and the one of print.
pub(crate) const APOSTROPHES: [char; 2] = ['\'', '\u{2019}'];

/// The words that `letters` may be drawn out from: with one or two of each letter that stands
/// there three times in a row or more (`so` and `soo` of `sooo`). None for letters without one,
/// and for those with more than [`MOST_DRAWN_OUT`] of them: thumbs mashing the keys.
fn undrawn(letters: &str) -> Vec<String> {
    let runs = letters.as_bytes().chunk_by(|a, b| a == b);
    let runs: Vec<(char, usize)> = runs.map(|run| (char::from(run[0]), run.len())).collect();
    let drawn_out = runs.iter().filter(|&&(_, count)| count > 2).count();
    if drawn_out == 0 || drawn_out > MOST_DRAWN_OUT {
        return Vec::new();
    }
    let mut words = vec![String::new()];
    for (letter, count) in runs {
        let counts = if count < 3 { count..=count } else { 1..=2 };
        let longer = |count| {
            let run = letter.to_string().repeat(count);
            words.iter().map(move |word| format!("{word}{run}"))
        };
        words = counts.flat_map(longer).collect();
    }
    words
}

/// `text` in lower case, its apostrophes plain.
fn plain(text: &str) -> String {
    text.to_lowercase().replace('\u{2019}', "'")
}

/// Whether `text` is written in capitals throughout, more than one of them.
pub(crate) fn is_in_capitals(text: &str) -> bool {
    let mut letters = text.chars().filter(|letter| letter.is_alphabetic());
    letters.clone().count() > 1 && letters.all(char::is_uppercase)
}

/// Whether two words have the same letter keys: capitals and apostrophes take others.
pub fn same_keys(a: &str, b: &str) -> bool {
    let keys = |text: &str| plain(text).replace('\'', "");
    keys(a) == keys(b)
}

/// The readings as two listed words whose space was left out, or came out as the letter above
/// the space bar.
fn two_words(typed: &Typed, words: &Words) -> Costs {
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
pub(crate) mod tests {
    use super::*;
    use crate::english::tests::{open, pair_file};
    use crate::english::{learned_words, own_words, Learned, Spelling};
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
    pub(crate) fn english() -> English {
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
    pub(crate) fn touches(typed: &str, off: Option<&[(f32, f32)]>) -> Touches {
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

    /// A vocabulary of words learned, each used ten times.
    pub(crate) fn learned(words: &[&str]) -> Vocabulary {
        let words = words.iter().map(|&written| Learned {
            written,
            uses: 10,
            days_unused: 0,
        });
        learned_words(words)
    }

    /// A word typed, and what becomes of it.
    struct Case<'a> {
        typed: &'a str,
        off: Option<&'a [(f32, f32)]>,
        previous: &'a str,
        known_as: &'a str,
        learned: &'a [&'a str],
    }

    impl<'a> Case<'a> {
        fn of(typed: &'a str) -> Self {
            Self {
                typed,
                off: None,
                previous: "",
                known_as: "",
                learned: &[],
            }
        }

        fn read(&self, finished: bool) -> Meanings {
            let (english, own) = (
                english(),
                own_words(["Ragland", "Field", "Tobias"].into_iter()),
            );
            let words = Words {
                english: &english,
                own: &own,
                learned: &learned(self.learned),
            };
            let typed = Typed {
                text: self.typed,
                touches: &touches(self.typed, self.off),
                previous: self.previous,
                known_as: self.known_as,
            };
            read(&typed, finished, &words)
        }

        fn correction(&self) -> Option<String> {
            let (finished, unfinished) = (self.read(true), self.read(false));
            assert_eq!(finished.correction, unfinished.correction, "{}", self.typed);
            assert_eq!(finished.correction, finished.completion, "{}", self.typed);
            finished.correction
        }

        fn completion(&self) -> Option<String> {
            self.read(false).completion
        }

        fn words(&self, finished: bool) -> Vec<String> {
            let readings = self.read(finished).readings;
            readings.into_iter().map(|reading| reading.text).collect()
        }
    }

    #[test]
    fn a_learned_name_is_not_written_over_another_name_typed_right() {
        for (learned, typed) in [
            ("Jiahao", "Jiahui"),
            ("Chiawen", "Chiawei"),
            ("Xiulan", "Xiulin"),
        ] {
            // Every key hit in its middle, or none so well.
            for off in [Some(&[][..]), None] {
                let typed = Case {
                    off,
                    previous: "with",
                    learned: &[learned],
                    ..Case::of(typed)
                };
                assert_eq!(typed.correction(), None, "{}", typed.typed);
            }
        }
        // A contact's name either.
        let typed = Case {
            previous: "with",
            ..Case::of("Raglind")
        };
        assert_eq!(typed.correction(), None);
        // One slip away from it is the name, and so is anything close to it without a capital.
        for (learned, typed) in [
            ("Jiahao", "Jiahap"),
            ("Xiulan", "Xiukan"),
            ("Xiulan", "xiulin"),
        ] {
            let typed = Case {
                previous: "with",
                learned: &[learned],
                ..Case::of(typed)
            };
            assert_eq!(
                typed.correction().as_deref(),
                Some(learned),
                "{}",
                typed.typed
            );
        }
    }

    #[test]
    fn a_word_learned_in_small_letters_gets_the_capital_of_a_contact() {
        let typed = Case {
            previous: "with",
            learned: &["ragland"],
            ..Case::of("ragland")
        };
        assert_eq!(typed.correction().as_deref(), Some("Ragland"));
    }

    #[test]
    fn slips_of_every_kind_are_corrected() {
        for (typed, word) in [
            ("thr", "the"),
            ("teh", "the"),
            ("thhe", "the"),
            ("god", "god"),
            ("litle", "little"),
            // Three of a letter by a slip: nobody draws out `te`.
            ("teee", "tree"),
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
                case.read(true).readings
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
                case.read(true).readings
            );
        }
        for typed in ["xiulan's", "it's", "ship's", "Ragland's", "tv's"] {
            let case = Case::of(typed);
            assert_eq!(
                case.correction(),
                None,
                "{typed}: {:?}",
                case.read(true).readings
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
            // Drawn out.
            "helllo",
            "hellooo",
            "HELLLLLO",
            "theee",
            "wellll",
            "xiulannn",
            "mmm",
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
            "parents'",
            "ships\u{2019}",
            "'em",
        ] {
            let case = Case::of(typed);
            assert_eq!(
                case.correction(),
                None,
                "{typed}: {:?}",
                case.read(true).readings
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
            let readings = case.read(true).readings;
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
            case.words(true)[0].clone()
        };
        assert_eq!(first("way"), "then");
        // A word as it stands needs more than that: `he` after `should`.
        let case = Case {
            previous: "should",
            off: Some(&[(-0.2, 0.3), (0.0, 0.0)]),
            ..Case::of("he")
        };
        assert_eq!(case.correction(), None);
        assert!(case.words(true).contains(&"be".to_owned()));
    }

    /// `its` and `it's` have the same keys, and both are words.
    #[test]
    fn the_word_before_decides_whether_an_apostrophe_was_left_out() {
        let list = "they\t5000\nit's\t8000\nits\t350\nwe're\t1200\nwere\t1400\n";
        let pairs = [
            ("of", "its", 2_200),
            ("of", "", -1_200),
            ("think", "they", 2_000),
            ("think", "", -1_200),
        ];
        let english = open(list, &pair_file(&pairs)).unwrap();
        let words = Words {
            english: &english,
            own: &Vocabulary::default(),
            learned: &Vocabulary::default(),
        };
        for (previous, text, wanted) in [
            // 96 in 100 of them are `it's`.
            ("", "its", Some("it's")),
            ("think", "its", Some("it's")),
            // 2410 `it's` to 3159 `its`.
            ("of", "its", None),
            ("of", "it's", None),
            // Either is better than no word.
            ("of", "itd", Some("its")),
            ("", "were", None),
            ("", "wrre", Some("were")),
            // 8867 `we're` to 422 `were`.
            ("think", "were", Some("we're")),
            ("think", "Were", Some("we're")),
            ("think", "WERE", None),
        ] {
            let typed = Typed {
                text,
                touches: &touches(text, None),
                previous,
                known_as: "",
            };
            for finished in [true, false] {
                let meanings = read(&typed, finished, &words);
                assert_eq!(meanings.correction.as_deref(), wanted, "{previous} {text}");
                assert_eq!(meanings.completion.as_deref(), wanted, "{previous} {text}");
            }
        }
    }

    #[test]
    fn a_word_may_be_drawn_out_from_one_or_two_of_a_letter() {
        assert_eq!(undrawn("sooo"), ["so", "soo"]);
        assert_eq!(
            undrawn("haaappyyyy"),
            ["happy", "haappy", "happyy", "haappyy"]
        );
        assert_eq!(undrawn("aaabbbccc").len(), 8);
        for letters in ["", "so", "soo", "happy", "aaabbbcccddd"] {
            assert!(undrawn(letters).is_empty(), "{letters}");
        }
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
            let readings = case.read(true).readings;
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
    fn a_word_in_capitals_among_others_is_an_abbreviation_unless_it_is_an_obvious_slip() {
        for (typed, previous, word) in [
            ("HKP", "the", None),
            ("hkp", "the", Some("help")),
            // One that is shouted with the word before it.
            ("HKP", "OH", Some("help")),
            ("HLP", "the", Some("help")),
            ("TEH", "of", Some("the")),
        ] {
            let case = Case {
                off: Some(&[]),
                previous,
                ..Case::of(typed)
            };
            assert_eq!(case.correction().as_deref(), word, "{typed} {previous}");
        }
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
                learned: &Vocabulary::default(),
            })
        };
        for word in [
            "the", "The", "monday", "don't", "ragland", "a", "i", "its", "it's", "hellooo",
        ] {
            assert!(is_word(word, ""), "{word}");
        }
        for word in ["dont", "teh", "hebert", "u", "", "hebertttt"] {
            assert!(!is_word(word, ""), "{word}");
        }
        assert!(is_word("taiuan", "taiuan"));
        // It is one with its capital only.
        assert!(!is_word("hebert", "Hebert"));
    }

    #[test]
    fn a_learned_word_stays_as_it_is_but_for_its_capitals() {
        let learned = &["teh", "HDR", "Xiulan", "eBay"];
        let read = |typed| Case {
            learned,
            ..Case::of(typed)
        };
        for (typed, word) in [
            ("teh", None),
            ("Teh", None),
            ("TEH", None),
            ("hdr", Some("HDR")),
            // Its first capital may come from the beginning of a sentence.
            ("Hdr", Some("HDR")),
            ("HDR", None),
            ("xiulan", Some("Xiulan")),
            ("Xiulan", None),
            ("XIULAN", None),
            ("ebay", Some("eBay")),
            ("Ebay", Some("eBay")),
            ("eBay", None),
        ] {
            assert_eq!(read(typed).correction().as_deref(), word, "{typed}");
            assert_eq!(read(typed).completion().as_deref(), word, "{typed}");
        }
        assert_eq!(Case::of("teh").correction().as_deref(), Some("the"));
    }

    #[test]
    fn a_learned_word_is_offered_finished_and_corrected_to_like_a_listed_one() {
        let read = |typed| Case {
            learned: &["Kwame"],
            ..Case::of(typed)
        };
        assert_eq!(read("kwa").words(false)[0], "Kwame");
        assert_eq!(read("kwam").completion().as_deref(), Some("Kwame"));
        assert_eq!(read("kwsme").correction().as_deref(), Some("Kwame"));
        assert_eq!(read("kwame's").correction().as_deref(), Some("Kwame's"));
        for typed in ["kwam", "kwsme", "kwame's"] {
            assert_eq!(Case::of(typed).completion(), None, "{typed}");
        }
    }

    #[test]
    fn a_word_of_the_users_stays_with_an_s_more_or_less() {
        let read = |typed| Case {
            learned: &["kwame", "zoltans", "HKP", "O'Kwabo", "okwabo"],
            ..Case::of(typed)
        };
        for typed in ["kwames", "Kwames", "KWAMES", "zoltan", "Zoltan", "okwabos"] {
            assert_eq!(read(typed).completion(), None, "{typed}");
        }
        assert_eq!(read("kwames").words(false)[0], "kwames");
        for (typed, word) in [
            ("hkps", "HKPs"),
            // Contacts: several of one name, and a name with an `s` of its own.
            ("raglands", "Raglands"),
            ("tobia", "Tobias"),
            // Any other letter is a slip.
            ("kwamed", "kwame"),
            ("zolta", "zoltans"),
            ("zoltanss", "zoltans"),
        ] {
            assert_eq!(read(typed).completion().as_deref(), Some(word), "{typed}");
        }
    }

    #[test]
    fn a_beginning_offers_the_words_that_go_on_with_it() {
        let mut words = Case::of("th").words(false);
        words.retain(|word| word != "th");
        assert_eq!(words[..3], ["the", "this", "they"]);
        let slipped = Case::of("defunit").words(false);
        assert_eq!(slipped[0], "definitely");
        assert_eq!(Case::of("rag").words(false)[0], "Ragland");
        let words = Case::of("i").words(false);
        assert!(words[..4].contains(&"I".to_owned()), "{words:?}");
    }

    #[test]
    fn a_space_may_write_the_rest_of_a_word() {
        for (typed, word) in [
            ("defin", "definitely"),
            ("drfini", "definitely"),
            ("engl", "England"),
            ("mond", "Monday"),
            ("ragl", "Ragland"),
            // All of it, with a slip.
            ("teh", "the"),
            ("monday", "Monday"),
        ] {
            let case = Case::of(typed);
            let meanings = case.read(false);
            assert_eq!(
                case.completion().as_deref(),
                Some(word),
                "{typed}: {meanings:?}"
            );
        }
        for typed in [
            // Words as they stand.
            "he", "hell", "ten", "field", "Monday", "its", "heeee", "hellll", //
            // Like no word.
            "xkcd", "u", //
            // Written on purpose.
            "deFin", "def1n", "defin'", "'defin", "parents'",
        ] {
            let case = Case::of(typed);
            let meanings = case.read(false);
            assert_eq!(case.completion(), None, "{typed}: {meanings:?}");
        }
    }

    /// `car` may be a slip for the rare `cat`, but it is the beginning of two common words, and
    /// nobody knows of which.
    #[test]
    fn a_word_that_is_likely_just_begun_is_not_corrected_to_another() {
        let mut english = open(
            "carpet\t400000\ncarbon\t400000\ncat\t1000\n",
            &pair_file(&[]),
        )
        .unwrap();
        english.spelling = Spelling::of(TEXT.split_whitespace());
        let words = Words {
            english: &english,
            own: &Vocabulary::default(),
            learned: &Vocabulary::default(),
        };
        let typed = Typed {
            text: "car",
            touches: &touches("car", None),
            previous: "",
            known_as: "",
        };
        let meanings = read(&typed, false, &words);
        assert_eq!(meanings.correction.as_deref(), Some("cat"), "{meanings:?}");
        assert_eq!(meanings.completion, None, "{meanings:?}");
    }

    #[test]
    fn probabilities_are_shares_of_one_and_the_word_typed_is_among_them() {
        for typed in ["helo", "xkcd", "h3llo", "don't", "a"] {
            for finished in [true, false] {
                let readings = Case::of(typed).read(finished).readings;
                let total: f32 = readings.iter().map(|reading| reading.probability).sum();
                assert!((total - 1.0).abs() < 1e-3, "{typed}: {total}");
                assert!(
                    readings.iter().any(|reading| plain(&reading.text) == typed),
                    "{typed}"
                );
            }
        }
        assert!(Case::of("").read(true).readings.is_empty());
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
            let most_slips = touches.few_slips();
            let mut search = Search {
                touches: &touches,
                most_slips,
                whole: Shortlist::new(Some(f32::MAX)),
                begun: Shortlist::new(Some(f32::MAX)),
            };
            search.visit(
                &words,
                words.root(),
                WordPath::default(),
                0,
                None,
                Some(&touches.first_row(0)),
                f32::INFINITY,
            );
            let distinct: std::collections::BTreeSet<&String> =
                list.iter().map(|(word, _)| word).collect();
            let costs = |as_part: fn((f32, f32)) -> f32| -> Vec<f32> {
                let costs = distinct.iter().filter_map(|word| {
                    let path = WordPath::of_letters(word).unwrap();
                    let slips = as_part(touches.cost_as(&path, f32::INFINITY));
                    let (_, cost) = words.spelled(word).next()?;
                    (slips < most_slips).then_some(cost + slips)
                });
                let mut costs: Vec<f32> = costs.collect();
                costs.sort_by(f32::total_cmp);
                costs.truncate(SHORTLIST);
                costs
            };
            for (found, mut wanted) in [
                (search.whole, costs(|(whole, _)| whole)),
                (search.begun, costs(|(_, begun)| begun)),
            ] {
                let mut found: Vec<f32> = found.found.iter().map(|(cost, _)| *cost).collect();
                let farthest = wanted.first().map_or(0.0, |least| least + FARTHEST);
                found.retain(|cost| *cost < farthest);
                wanted.retain(|cost| *cost < farthest);
                assert_eq!(found.len(), wanted.len(), "round {round}");
                for (found, wanted) in found.iter().zip(&wanted) {
                    assert!(
                        (found - wanted).abs() < 1e-3,
                        "round {round}: {found} {wanted}"
                    );
                }
            }
        }
    }
}
