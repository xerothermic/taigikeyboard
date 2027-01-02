//! Words that two thumbs draw on a keyboard in two halves.
//!
//! Each thumb draws the letters of its own half, in one touch or in several; a letter that stands
//! alone it taps. The word is the one both halves spell together. Two thumbs also take turns, each
//! with a word of its own, and how many words the touches make nobody says: [`read_words`] finds
//! the likeliest way to cut them into words.

use std::ops::Range;

use crate::alignment::{Aligner, Fit};
use crate::geometry::{Point, Sample};
use crate::keyboard::{Keyboard, UNIT_COUNT};
use crate::network::{Emissions, Network};
use crate::search::{search_together, Bounds, Shares, MOST_FINGERS};
use crate::swipe::{best, weight, Candidate, Swipe, SEARCH_COST_WEIGHT, SHORTLIST};
use crate::taps::Costs;
use crate::vocabulary::{Vocabulary, WordPath};

/// How much more the cost of a word counts than for one finger's swipe ([`weight::COST`]): two
/// short strokes say less about it than one long one.
const COST_MORE: f32 = 0.19;
/// What the order of time counts, and letters of a touch that come before those of an earlier one
/// ([`order`]).
const ORDER: f32 = 0.61;
const OUT_OF_TURN: f32 = 4.0;

/// Spread of the taps around the middle of a key, in key widths and key heights, and how likely
/// one is that meant another key than it hit ([`crate::taps`]).
const SPREAD: (f32, f32) = (0.38, 0.24);
const WRONG: f32 = 2.2e-4;

/// What speaks against one word more, against every second within a word in which no finger was
/// down, and against every second in which a thumb was on its way with one word and the other one
/// down for the next.
const CUT: f32 = 0.5;
const PAUSE: f32 = 10.0;
const AT_ONCE: f32 = 25.0;
/// What speaks against letters that were tapped and are no word, and against a last one that begins
/// a word the user goes on tapping.
const NO_WORD: f32 = 7.0;
const FIRST_LETTER: f32 = 3.2;
/// What a swipe costs that means no word.
const NOTHING: f32 = 30.0;
/// How far the words of several touches are searched ([`crate::swipe::BOUNDS`]). They may be pieces
/// of two words, and one that scores less has hardly anything to do with them.
const BOUNDS: Bounds = Bounds {
    lowest: -50.0,
    ..crate::swipe::BOUNDS
};

/// A touch of one thumb: a swipe, or a tap when it went nowhere.
#[derive(Clone, Debug)]
pub struct Touch {
    /// The half of the keyboard it came down on: 0 or 1.
    pub half: usize,
    /// Where it was when, never empty.
    pub samples: Vec<Sample>,
}

impl Touch {
    fn began(&self) -> f32 {
        self.samples[0].time
    }

    fn ended(&self) -> f32 {
        self.last().time
    }

    fn last(&self) -> Sample {
        self.samples[self.samples.len() - 1]
    }

    /// When the finger was on its way, without its rests at either end, or on the key it tapped.
    fn moved(&self) -> (f32, f32) {
        /// How far off its place a finger no longer rests there, in key widths.
        const OFF: f32 = 0.2;
        let is_off =
            |place: Point| move |sample: &&Sample| sample.at.distance_squared(place) > OFF * OFF;
        let left = self.samples.iter().find(is_off(self.samples[0].at));
        let came = self.samples.iter().rfind(is_off(self.last().at));
        match (left, came) {
            (Some(left), Some(came)) => (left.time, came.time),
            _ => (self.began(), self.ended()),
        }
    }
}

/// What both thumbs drew.
#[derive(Clone, Debug)]
pub struct Drawn {
    /// All letter keys.
    pub keyboard: Keyboard,
    /// Those of either half, on the scale of `keyboard`.
    pub halves: [Keyboard; MOST_FINGERS],
    /// Every touch, in the order they came down.
    pub touches: Vec<Touch>,
    /// So many of them, the first ones, stand in the text already, as a word or as letters.
    pub standing: usize,
}

/// What a word comes after.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Before<'a> {
    /// What stands in the text ahead of everything drawn.
    Everything,
    /// What the touches wrote that stand in the text, most likely of the `language` of that number.
    Standing(usize),
    /// Another word of the touches and its language. Empty when they mean none.
    Word(&'a str, usize),
}

/// A word of the touches, or letters that they tapped.
#[derive(Clone, Debug, PartialEq)]
pub struct Word {
    /// How many touches drew it.
    pub touches: usize,
    /// What it may be and what speaks against that, for each of the languages. None for letters.
    pub costs: Vec<Costs>,
}

/// The words of one language that there are to draw.
#[derive(Clone, Copy)]
pub struct Words<'a> {
    /// Those of several keys.
    pub vocabularies: &'a [&'a Vocabulary],
    /// The keys that are words by themselves, which no vocabulary has.
    pub of_one_key: &'a [u8],
    /// What speaks against any of them: how seldom the language is written there.
    pub cost: f32,
}

impl Words<'_> {
    fn have(&self, units: &[u8]) -> bool {
        match *units {
            [unit] => self.of_one_key.contains(&unit),
            _ => WordPath::of_taps(units).is_some_and(|path| {
                let mut vocabularies = self.vocabularies.iter();
                vocabularies.any(|words| words.words_of(path).next().is_some())
            }),
        }
    }

    /// Whether a word goes on from `units`.
    fn begin_with(&self, units: &[u8]) -> bool {
        let letters: String = units.iter().map(|unit| char::from(b'a' + unit)).collect();
        let mut vocabularies = self.vocabularies.iter();
        vocabularies.any(|words| words.along(&letters).longer.is_finite())
    }
}

/// The words the touches most likely mean, in their order. What stands in the text stays in one
/// piece. `weigh` is asked what speaks against each of some candidates of a language, by its number
/// among `languages`, behind what comes before ([`crate::swipe::weigh`]).
pub fn read_words<E>(
    network: &Network,
    drawn: &Drawn,
    languages: &[Words<'_>],
    weigh: impl Fn(usize, Before<'_>, Vec<Candidate>) -> Result<Costs, E>,
) -> Result<Vec<Word>, E> {
    struct Way {
        cost: f32,
        from: usize,
        costs: Vec<Costs>,
    }
    let thumbs = Thumbs::new(network, drawn, languages);
    let count = drawn.touches.len();
    let is_cut = |at: usize| at == 0 || at >= drawn.standing;
    // ways[i]: the best way to have the first `i` touches make words, and the last one of them.
    let mut ways: Vec<Option<Way>> = (0..=count).map(|_| None).collect();
    ways[0] = Some(Way {
        cost: 0.0,
        from: 0,
        costs: Vec::new(),
    });
    for to in (1..=count).filter(|&to| is_cut(to)) {
        for from in (0..to).filter(|&from| is_cut(from)) {
            let Some(way) = &ways[from] else { continue };
            let before = match likeliest(&way.costs) {
                _ if from == 0 => Before::Everything,
                likeliest if from == drawn.standing => {
                    let (language, _) = likeliest.unzip();
                    Before::Standing(language.unwrap_or(0))
                }
                Some((language, (_, text))) => Before::Word(text, language),
                None => Before::Word("", 0),
            };
            let (cost, costs) = match thumbs.kind(from..to) {
                None => continue,
                Some(Kind::Letters) => (thumbs.letters(from..to), Vec::new()),
                Some(Kind::Word) => {
                    let found = thumbs.candidates(from..to, SHORTLIST);
                    let found = found.into_iter().enumerate();
                    let costs = found
                        .map(|(language, found)| weigh(language, before, found))
                        .collect::<Result<Vec<_>, E>>()?;
                    let lowest = likeliest(&costs).map(|(_, (cost, _))| *cost);
                    (lowest.unwrap_or(NOTHING), costs)
                }
            };
            let cut = if from == 0 {
                0.0
            } else {
                CUT + AT_ONCE * drawn.at_once(from)
            };
            let cost = way.cost + cut + cost + PAUSE * drawn.pauses(from..to);
            if ways[to].as_ref().is_none_or(|other| cost < other.cost) {
                ways[to] = Some(Way { cost, from, costs });
            }
        }
    }
    let mut words = Vec::new();
    let mut to = count;
    while let Some(way) = ways[to].take().filter(|_| to > 0) {
        words.push(Word {
            touches: to - way.from,
            costs: way.costs,
        });
        to = way.from;
    }
    words.reverse();
    Ok(words)
}

/// The word that the least speaks against, and the number of its language.
fn likeliest(costs: &[Costs]) -> Option<(usize, &(f32, String))> {
    let languages = costs.iter().enumerate();
    languages
        .flat_map(|(language, costs)| costs.iter().map(move |word| (language, word)))
        .min_by(|(_, a), (_, b)| a.0.total_cmp(&b.0))
}

impl Drawn {
    /// How long no finger was down between the first and the last of `touches`, in seconds.
    fn pauses(&self, touches: Range<usize>) -> f32 {
        let touches = &self.touches[touches];
        let mut ended = touches[0].ended();
        let mut pauses = 0.0;
        for touch in &touches[1..] {
            pauses += (touch.began() - ended).max(0.0);
            ended = ended.max(touch.ended());
        }
        pauses
    }

    /// How long a touch before the one at `cut` was still on its way after one from there on had
    /// come down, in seconds. That one may wait on its first key: who draws two words comes down
    /// for the second when the first is done.
    fn at_once(&self, cut: usize) -> f32 {
        let (before, after) = self.touches.split_at(cut);
        let mut longest = 0.0f32;
        for (began, ended) in before.iter().map(Touch::moved) {
            for other in after {
                let (_, came) = other.moved();
                longest = longest.max(ended.min(came) - began.max(other.began()));
            }
        }
        longest
    }
}

/// What touches may be together.
enum Kind {
    /// Letters tapped, as they are.
    Letters,
    /// A word drawn by them.
    Word,
}

/// The touches with what the network read in each.
pub struct Thumbs<'a> {
    drawn: &'a Drawn,
    languages: &'a [Words<'a>],
    /// By touch; none for a tap.
    swipes: Vec<Option<Swipe>>,
}

impl<'a> Thumbs<'a> {
    /// Has `network` read what was `drawn`.
    pub fn new(network: &Network, drawn: &'a Drawn, languages: &'a [Words<'a>]) -> Self {
        let touches = drawn.touches.iter();
        Self {
            drawn,
            languages,
            swipes: touches
                .map(|touch| Swipe::read(network, &drawn.keyboard, &touch.samples))
                .collect(),
        }
    }

    fn kind(&self, touches: Range<usize>) -> Option<Kind> {
        if self.swipes[touches.clone()].iter().all(Option::is_none) {
            return Some(Kind::Letters);
        }
        let drawn = &self.drawn.touches[touches.clone()];
        let are_both = drawn.iter().any(|touch| touch.half != drawn[0].half);
        if drawn.len() == 1 || are_both {
            return Some(Kind::Word);
        }
        // No thumb draws a word in several touches by itself: what stands of such are the letters of their keys, where
        // one of the taps slid.
        (touches == (0..self.drawn.standing)).then_some(Kind::Letters)
    }

    /// What it costs that `touches`, all of them taps, are just the letters they hit.
    fn letters(&self, touches: Range<usize>) -> f32 {
        let mut letters = Vec::with_capacity(touches.len());
        let mut cost = 0.0;
        for touch in &self.drawn.touches[touches.clone()] {
            let keyboard = &self.drawn.halves[touch.half];
            if let Some((miss, unit)) = hit(keyboard, touch.samples[0].at) {
                cost += miss + weight::KEY;
                letters.push(unit);
            }
        }
        let is_last = touches.end == self.drawn.touches.len() && touches.end > self.drawn.standing;
        if !is_last && self.languages.iter().any(|words| words.have(&letters)) {
            return cost;
        }
        let begun = self.languages.iter();
        let begun = begun.filter(|words| is_last && words.begin_with(&letters));
        cost + begun
            .map(|words| FIRST_LETTER + words.cost)
            .fold(NO_WORD, f32::min)
    }

    /// The words of each language that `touches` may draw, best first as far as they alone tell, at
    /// most `limit`: one swipe as any swipe is read, several touches as those of both thumbs.
    pub fn candidates(&self, touches: Range<usize>, limit: usize) -> Vec<Vec<Candidate>> {
        let drawn = &self.drawn.touches[touches.clone()];
        let swipes = &self.swipes[touches];
        let halves = &self.drawn.halves;
        if let [Some(swipe)] = swipes {
            // A letter that both halves have is the one of its own half to a thumb.
            let keyboard = self.drawn.keyboard.with_those_of(&halves[drawn[0].half]);
            let mut swipe = swipe.on(&keyboard);
            let languages = self.languages.iter();
            return languages
                .map(|words| swipe.candidates(words.vocabularies, limit))
                .collect();
        }
        let strokes: Vec<Stroke> = drawn
            .iter()
            .zip(swipes)
            .map(|(touch, swipe)| Stroke {
                touch,
                swipe: swipe.as_ref(),
                again: None,
            })
            .collect();
        let mut candidates = self.candidates_of_both(&strokes, limit);
        if let Some(strokes) = with_letters_tapped_twice(strokes, halves) {
            for (found, more) in candidates
                .iter_mut()
                .zip(self.candidates_of_both(&strokes, limit))
            {
                found.extend(more);
            }
        }
        let candidates = candidates.into_iter();
        candidates.map(|found| best(found, limit)).collect()
    }

    fn candidates_of_both(&self, strokes: &[Stroke], limit: usize) -> Vec<Vec<Candidate>> {
        let halves = &self.drawn.halves;
        let of_half = |half: usize| {
            let both = strokes.iter();
            both.filter(move |stroke| stroke.touch.half == half)
        };
        let read = [0, 1].map(|half| {
            of_half(half)
                .map(|stroke| match stroke.swipe {
                    Some(swipe) => swipe.emissions(&halves[half]),
                    None => tapped(&halves[half], stroke.touch.samples[0].at),
                })
                .reduce(|before, next| before.then(&next))
        });
        let [Some(left), Some(right)] = read else {
            return vec![Vec::new(); self.languages.len()];
        };
        let read = [left, right];
        let mut fitter = Fitter {
            thumbs: [0, 1].map(|half| Thumb {
                touches: of_half(half)
                    .map(|stroke| Fitted::new(&halves[half], stroke))
                    .collect(),
            }),
        };
        let mut candidates_of = |words: &Words| {
            let mut candidates = Vec::with_capacity(limit);
            for vocabulary in words.vocabularies {
                for found in search_together(vocabulary, &read, SEARCH_COST_WEIGHT, limit, BOUNDS) {
                    let path = vocabulary.path(found.word, &found.path);
                    let Some((together, times)) = fitter.fit(&path, &found.shares) else {
                        continue;
                    };
                    let held = (0..found.path.len()).filter(|&key| found.shares.is_held(key));
                    candidates.push(Candidate {
                        text: vocabulary.text(found.word, &found.path),
                        path: found.path,
                        spelled: found.spelled,
                        fit: together.fit,
                        cost: found.cost,
                        together: COST_MORE * found.cost - weight::KEY * held.count() as f32
                            + together.taps
                            + order(&found.path, &found.shares, &times),
                    });
                }
            }
            candidates
        };
        self.languages.iter().map(&mut candidates_of).collect()
    }
}

/// A touch as it is compared with words.
struct Stroke<'a> {
    touch: &'a Touch,
    /// None for a tap.
    swipe: Option<&'a Swipe>,
    /// Where the same thumb tapped its last letter once more.
    again: Option<Point>,
}

/// `strokes` where a tap on the key on which the touch before it of its thumb ended is part of that
/// one: it means a letter that the word has twice. None when there is no such tap.
fn with_letters_tapped_twice<'a>(
    strokes: Vec<Stroke<'a>>,
    halves: &[Keyboard; MOST_FINGERS],
) -> Option<Vec<Stroke<'a>>> {
    let count = strokes.len();
    let mut kept: Vec<Stroke> = Vec::with_capacity(count);
    for stroke in strokes {
        let half = stroke.touch.half;
        let key = |at: Point| hit(&halves[half], at).map(|(_, unit)| unit);
        let at = stroke.touch.samples[0].at;
        match kept.iter_mut().rfind(|other| other.touch.half == half) {
            Some(before)
                if stroke.swipe.is_none()
                    && before.again.is_none()
                    && key(before.touch.last().at) == key(at) =>
            {
                before.again = Some(at);
            }
            _ => kept.push(stroke),
        }
    }
    (kept.len() < count).then_some(kept)
}

/// The key that a tap at `at` hit, and what it costs that it was meant.
fn hit(keyboard: &Keyboard, at: Point) -> Option<(f32, u8)> {
    keyboard
        .keys()
        .map(|(unit, centre)| (miss(keyboard, at, centre), unit))
        .min_by(|a, b| a.0.total_cmp(&b.0))
}

/// The one frame of a tap at `at`: a key for certain, the likelier the nearer.
fn tapped(keyboard: &Keyboard, at: Point) -> Emissions {
    let mut likely = vec![0.0; UNIT_COUNT];
    for (unit, centre) in keyboard.keys() {
        likely[usize::from(unit)] = (-miss(keyboard, at, centre)).exp() + WRONG;
    }
    let total: f32 = likely.iter().sum();
    likely.iter_mut().for_each(|share| *share /= total);
    Emissions::new(1, likely, vec![0.0])
}

/// What a tap at `at` costs when the key around `centre` was meant.
fn miss(keyboard: &Keyboard, at: Point, centre: Point) -> f32 {
    let (x, y) = (
        (at.x - centre.x) / SPREAD.0,
        (at.y - centre.y) / (SPREAD.1 * keyboard.row_height()),
    );
    (x * x + y * y) / 2.0
}

/// When a finger came to a key and when it left it, and the touch it was in.
#[derive(Clone, Copy, Debug, Default)]
struct Stay {
    reached: f32,
    left: f32,
    /// When that touch began and ended.
    touch: (f32, f32),
}

/// What speaks against the word in the order its keys were reached in: a key that the one thumb
/// reached later than the other one the next. Thumbs that are down together are loose about it. A
/// touch that was over before the other one began came first, and so do its letters.
fn order(path: &WordPath, shares: &Shares, stays: &[Stay]) -> f32 {
    /// How much too early the next key may be reached, in seconds, and how likely one is that was
    /// reached at any time.
    const LOOSE: f32 = 0.06;
    const ANY_TIME: f32 = 0.05;
    let mut cost = 0.0;
    let mut before = 0.0f32;
    for (key, stay) in stays.iter().enumerate().take(path.len()) {
        // A finger that still is on the key types it once more whenever the word wants it.
        let now = if shares.is_held(key) {
            before.max(stay.reached).min(stay.left)
        } else {
            stay.reached
        };
        if key > 0 && shares.finger(key) != shares.finger(key - 1) {
            let in_order = 1.0 / (1.0 + (-(now - before) / LOOSE).exp());
            cost -= ORDER * (in_order + ANY_TIME).ln();
            if stay.touch.1 < stays[key - 1].touch.0 {
                cost += OUT_OF_TURN;
            }
        }
        before = now;
    }
    cost
}

/// Compares what both thumbs drew with words.
struct Fitter<'a> {
    thumbs: [Thumb<'a>; MOST_FINGERS],
}

/// The touches of one thumb.
struct Thumb<'a> {
    touches: Vec<Fitted<'a>>,
}

/// A touch to lay keys over.
struct Fitted<'a> {
    keyboard: &'a Keyboard,
    /// When it began and ended.
    time: (f32, f32),
    way: Way<'a>,
    /// [`Stroke::again`].
    again: Option<Point>,
}

enum Way<'a> {
    Tap(Point),
    Swipe(Box<Aligner<'a>>),
}

/// How touches fit a word, added up.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Together {
    /// The parts of every swipe's.
    fit: Fit,
    /// What the taps cost.
    taps: f32,
}

impl Together {
    fn plus(self, other: Self) -> Self {
        Self {
            fit: Fit {
                way: self.fit.way + other.fit.way,
                start: self.fit.start + other.fit.start,
                end: self.fit.end + other.fit.end,
            },
            taps: self.taps + other.taps,
        }
    }

    fn total(&self) -> f32 {
        self.fit.way + self.fit.start + self.fit.end + self.taps
    }
}

impl Fitter<'_> {
    /// How the touches fit `path`, its keys drawn as `shares` says, and when each key was reached
    /// and left. None when a thumb has more touches than keys.
    fn fit(&mut self, path: &WordPath, shares: &Shares) -> Option<(Together, Vec<Stay>)> {
        let mut together = Together::default();
        let mut stays = vec![Stay::default(); path.len()];
        for (index, thumb) in self.thumbs.iter_mut().enumerate() {
            let own = (0..path.len()).filter(|&key| shares.finger(key) == index);
            let (stops, are_doubled): (Vec<u8>, Vec<bool>) = own
                .clone()
                .filter(|&key| !shares.is_held(key))
                .map(|key| (path.unit(key), path.is_doubled(key)))
                .unzip();
            let (part, of_stops) = thumb.fit(&stops, &are_doubled)?;
            together = together.plus(part);
            let mut stop = 0;
            for key in own {
                stop += usize::from(!shares.is_held(key));
                stays[key] = of_stops[stop - 1];
            }
        }
        Some((together, stays))
    }
}

impl Thumb<'_> {
    /// The best way to lay `stops` over the touches, each touch at least one of them, and when
    /// each was reached and left. `are_doubled`: which of them the word has twice in a row.
    fn fit(&mut self, stops: &[u8], are_doubled: &[bool]) -> Option<(Together, Vec<Stay>)> {
        // best[i]: the touches so far draw the first `i` stops, the last one those from `.1` on.
        let mut best = vec![vec![None; stops.len() + 1]];
        best[0][0] = Some((Together::default(), 0));
        for (index, touch) in self.touches.iter_mut().enumerate() {
            let mut next: Vec<Option<(Together, usize)>> = vec![None; stops.len() + 1];
            for to in 1..=stops.len() {
                if touch.again.is_some() && !are_doubled[to - 1] {
                    continue;
                }
                for from in 0..to {
                    let Some((before, _)) = best[index][from] else {
                        continue;
                    };
                    let Some(part) = touch.fit(&stops[from..to]) else {
                        continue;
                    };
                    let sum = before.plus(part);
                    if next[to].is_none_or(|(other, _)| sum.total() < other.total()) {
                        next[to] = Some((sum, from));
                    }
                }
            }
            best.push(next);
        }
        let (together, _) = best[self.touches.len()][stops.len()]?;
        let mut stays = vec![Stay::default(); stops.len()];
        let mut to = stops.len();
        for (index, touch) in self.touches.iter_mut().enumerate().rev() {
            let (_, from) = best[index + 1][to]?;
            stays[from..to].copy_from_slice(&touch.stays(&stops[from..to])?);
            to = from;
        }
        Some((together, stays))
    }
}

impl<'a> Fitted<'a> {
    fn new(keyboard: &'a Keyboard, stroke: &Stroke) -> Self {
        let touch = stroke.touch;
        Self {
            keyboard,
            time: (touch.began(), touch.ended()),
            way: match stroke.swipe {
                Some(_) => Way::Swipe(Box::new(Aligner::new(keyboard, &touch.samples))),
                None => Way::Tap(touch.samples[0].at),
            },
            again: stroke.again,
        }
    }

    fn fit(&mut self, stops: &[u8]) -> Option<Together> {
        let keyboard = self.keyboard;
        let tap = |at: Point, unit: u8| Some(miss(keyboard, at, keyboard.centre(unit)?));
        let mut together = Together::default();
        match &mut self.way {
            Way::Tap(at) => {
                let &[unit] = stops else { return None };
                together.taps += tap(*at, unit)?;
            }
            Way::Swipe(aligner) => together.fit = aligner.fit(&WordPath::of_units(stops))?,
        }
        if let Some(at) = self.again {
            together.taps += tap(at, *stops.last()?)? + weight::KEY;
        }
        Some(together)
    }

    fn stays(&mut self, stops: &[u8]) -> Option<Vec<Stay>> {
        let times = match &mut self.way {
            Way::Tap(_) => vec![self.time],
            Way::Swipe(aligner) => aligner.times(&WordPath::of_units(stops))?,
        };
        let stay = |(reached, left)| Stay {
            reached,
            left,
            touch: self.time,
        };
        Some(times.into_iter().map(stay).collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keyboard::tests::{qwerty, qwerty_keys};
    use crate::keyboard::Key;
    use crate::network::tests::shipped;
    use crate::swipe::tests::drawn as swiped;
    use crate::swipe::{contenders, weigh, Drawn as Swiped};
    use crate::vocabulary::tests::vocabulary;

    const LEFT: usize = 0;
    const RIGHT: usize = 1;

    fn keyboards() -> (Keyboard, [Keyboard; 2]) {
        let of = |letters: &str| {
            let keys: Vec<_> = qwerty_keys()
                .into_iter()
                .filter(|key| letters.contains(char::from(b'a' + key.unit)))
                .collect();
            qwerty().with_only(&keys)
        };
        (qwerty(), [of("qwertasdfgzxcv"), of("yuiopghjklvbnm")])
    }

    /// What the thumbs draw: each touch by the half it is on, the second it begins at and the keys
    /// it goes along. One key is a tap of 0.07 s.
    fn drawn(touches: &[(usize, f32, &str)], standing: usize) -> Drawn {
        let (keyboard, halves) = keyboards();
        let touches = touches.iter().map(|&(half, start, keys)| {
            let mut samples = swiped(&keyboard, keys);
            if samples.len() == 1 {
                samples.push(Sample {
                    time: 0.07,
                    ..samples[0]
                });
            }
            samples.iter_mut().for_each(|sample| sample.time += start);
            Touch { half, samples }
        });
        let touches = touches.collect();
        Drawn {
            keyboard,
            halves,
            touches,
            standing,
        }
    }

    /// Every word by how many touches drew it and what it most likely is; letters tapped have none.
    fn read(drawn: &Drawn, list: &[(&str, f32)]) -> Vec<(usize, String)> {
        let words = vocabulary(list);
        let words = Words {
            vocabularies: &[&words],
            of_one_key: &[0, 8],
            cost: 0.0,
        };
        let alone = |_, _: Before<'_>, found| Ok::<_, ()>(weigh(found, &[], &[]));
        read_words(&shipped(), drawn, &[words], alone)
            .unwrap()
            .into_iter()
            .map(|word| {
                let best = likeliest(&word.costs).map(|(_, (_, text))| text.clone());
                (word.touches, best.unwrap_or_default())
            })
            .collect()
    }

    fn one(touches: usize, text: &str) -> Vec<(usize, String)> {
        vec![(touches, text.to_owned())]
    }

    #[test]
    fn both_halves_spell_one_word() {
        let list = [
            "something",
            "smoothing",
            "setting",
            "set",
            "omit",
            "ohm",
            "on",
            "sent",
        ];
        let list = list.map(|word| (word, 9.0));
        let something = drawn(&[(LEFT, 0.0, "setg"), (RIGHT, 0.06, "omhin")], 0);
        assert_eq!(read(&something, &list), one(2, "something"));
        // Every letter of one half is on that half only.
        let letters =
            something.halves[LEFT].keys().count() + something.halves[RIGHT].keys().count();
        assert_eq!(letters, 26 + 2);
    }

    #[test]
    fn a_letter_that_stands_alone_is_tapped() {
        let list = [
            ("hat", 9.0),
            ("at", 5.0),
            ("that", 6.0),
            ("had", 7.0),
            ("hate", 10.0),
        ];
        for touches in [
            [(RIGHT, 0.0, "h"), (LEFT, 0.05, "at")],
            [(RIGHT, 0.0, "h"), (LEFT, 0.12, "at")],
        ] {
            assert_eq!(read(&drawn(&touches, 0), &list), one(2, "hat"));
            assert_eq!(read(&drawn(&touches, 1), &list), one(2, "hat"));
        }
    }

    #[test]
    fn a_thumb_may_lift_within_the_word() {
        let list = [
            ("keep", 8.0),
            ("kept", 8.0),
            ("sleep", 8.0),
            ("knee", 8.0),
            ("speed", 8.0),
        ];
        let speed = [(LEFT, 0.0, "s"), (RIGHT, 0.08, "p"), (LEFT, 0.16, "ed")];
        assert_eq!(read(&drawn(&speed, 0), &list), one(3, "speed"));
    }

    #[test]
    fn the_order_of_time_tells_words_of_the_same_strokes_apart() {
        let list = [("from", 7.0), ("form", 7.0)];
        // `r` is reached 0.07 s after `f`, and the left thumb is up 0.04 s later.
        for (then, word) in [(0.1, "from"), (0.03, "form")] {
            let strokes = [(LEFT, 0.0, "fr"), (RIGHT, then, "om")];
            assert_eq!(read(&drawn(&strokes, 0), &list), one(2, word));
        }
        // A thumb that was up before the other one came down is hardly ever late.
        let list = [("from", 9.0), ("form", 6.0)];
        let strokes = [(LEFT, 0.0, "fr"), (RIGHT, 0.14, "om")];
        assert_eq!(read(&drawn(&strokes, 0), &list), one(2, "from"));
    }

    #[test]
    fn a_thumb_that_rests_on_its_key_types_it_again() {
        let list = [("papa", 9.0), ("pa", 9.0), ("pap", 9.0), ("sap", 9.0)];
        let words = vocabulary(&list);
        let words = Words {
            vocabularies: &[&words],
            of_one_key: &[],
            cost: 0.0,
        };
        let drawn = drawn(&[(RIGHT, 0.0, "op"), (LEFT, 0.1, "sa")], 0);
        let network = shipped();
        let found = Thumbs::new(&network, &drawn, &[words]).candidates(0..2, 10);
        assert!(found[0].iter().any(|word| word.text == "papa"));
    }

    #[test]
    fn a_letter_that_the_word_has_twice_may_be_tapped_twice() {
        let list = [("good", 7.0), ("god", 7.0), ("will", 7.0), ("wil", 7.0)];
        let good = [(LEFT, 0.0, "gd"), (RIGHT, 0.06, "o"), (RIGHT, 0.16, "o")];
        assert_eq!(read(&drawn(&good, 0), &list), one(3, "good"));
        let will = [(LEFT, 0.0, "w"), (RIGHT, 0.1, "il"), (RIGHT, 0.4, "l")];
        for standing in [0, 2] {
            assert_eq!(read(&drawn(&will, standing), &list), one(3, "will"));
        }
        // Once is enough, and where the word has it once the other tap is none of it.
        assert_eq!(read(&drawn(&good[..2], 0), &[list[0]]), one(2, "good"));
        let read = read(&drawn(&good, 0), &[list[1]]);
        assert_eq!(read, [one(2, "god"), one(1, "")].concat());
    }

    #[test]
    fn two_words_one_after_the_other_stay_two() {
        let list = [("we", 5.0), ("in", 4.0), ("wine", 9.0), ("win", 8.0)];
        let apart = drawn(&[(LEFT, 0.0, "we"), (RIGHT, 0.35, "in")], 0);
        assert_eq!(read(&apart, &list), [one(1, "we"), one(1, "in")].concat());
        let standing = Drawn {
            standing: 1,
            ..apart
        };
        assert_eq!(
            read(&standing, &list),
            [one(1, "we"), one(1, "in")].concat()
        );
        let list = [("have", 5.0), ("lunch", 9.0)];
        let crossing = drawn(&[(LEFT, 0.0, "have"), (RIGHT, 0.8, "lunch")], 0);
        assert_eq!(
            read(&crossing, &list),
            [one(1, "have"), one(1, "lunch")].concat()
        );
    }

    /// Nobody draws two words at once.
    #[test]
    fn thumbs_that_move_at_once_draw_one_word() {
        let list = [("we", 5.0), ("ok", 8.0), ("work", 7.5)];
        let slowly = |then: f32| {
            let mut drawn = drawn(&[(LEFT, 0.0, "wr"), (RIGHT, then, "ok")], 0);
            let samples = drawn
                .touches
                .iter_mut()
                .flat_map(|touch| &mut touch.samples);
            samples.for_each(|sample| sample.time *= 5.0);
            drawn
        };
        let drawn = slowly(0.01);
        assert!(drawn.at_once(1) > 0.1);
        assert_eq!(read(&drawn, &list), one(2, "work"));
        // The second one comes down when the first is at its last key.
        let (_, came) = slowly(0.01).touches[0].moved();
        assert_eq!(slowly(came / 5.0).at_once(1), 0.0);
        // It comes down when the first is halfway, and waits for it on its key.
        let mut waiting = slowly(came / 5.0);
        let landing = Sample {
            time: came / 2.0,
            ..waiting.touches[1].samples[0]
        };
        waiting.touches[1].samples.insert(0, landing);
        assert!(waiting.at_once(1) > 0.1);
        assert_eq!(read(&waiting, &list), one(2, "work"));
    }

    #[test]
    fn a_letter_before_or_after_a_word_may_be_none_of_it() {
        let list = [("win", 8.0), ("on", 5.0), ("are", 5.0), ("area", 9.0)];
        let before = drawn(&[(LEFT, 0.0, "a"), (RIGHT, 0.2, "on")], 1);
        assert_eq!(read(&before, &list), [one(1, ""), one(1, "on")].concat());
        let after = drawn(&[(LEFT, 0.0, "are"), (RIGHT, 0.5, "h")], 1);
        assert_eq!(read(&after, &list), [one(1, "are"), one(1, "")].concat());
    }

    #[test]
    fn a_letter_that_is_a_word_stands_alone_more_readily() {
        let list = [("on", 5.0), ("aon", 9.0), ("son", 9.0)];
        for standing in [0, 1] {
            let after = |letter| drawn(&[(LEFT, 0.0, letter), (RIGHT, 0.12, "on")], standing);
            assert_eq!(
                read(&after("a"), &list),
                [one(1, ""), one(1, "on")].concat()
            );
            assert_eq!(read(&after("s"), &list), one(2, "son"));
        }
    }

    /// What is left behind a word is the beginning of the next one, or nothing.
    #[test]
    fn a_letter_that_begins_no_word_belongs_to_the_one_before() {
        let (ours, theirs) = (vocabulary(&[("goo", 5.0)]), vocabulary(&[("good", 6.0)]));
        let languages = [(&[&ours], 0.0), (&[&theirs], 4.0)];
        let languages = languages.map(|(vocabularies, cost)| Words {
            vocabularies,
            of_one_key: &[],
            cost,
        });
        let good = drawn(
            &[
                (LEFT, 0.0, "g"),
                (RIGHT, 0.06, "o"),
                (RIGHT, 0.2, "o"),
                (LEFT, 0.3, "d"),
            ],
            0,
        );
        let thumbs = Thumbs::new(&shipped(), &good, &languages);
        let (last, other) = (thumbs.letters(3..4), thumbs.letters(0..1));
        // No word begins with `d`, and nothing at all goes on from a `g` that is not the last one.
        assert!((last - other).abs() < 0.1, "{last} {other}");
        let again = Drawn {
            touches: good.touches[..1].to_vec(),
            ..good.clone()
        };
        let g = Thumbs::new(&shipped(), &again, &languages).letters(0..1);
        assert!((other - g - (NO_WORD - FIRST_LETTER)).abs() < 1e-3, "{g}");
        let g = Thumbs::new(&shipped(), &again, &languages[1..]).letters(0..1);
        assert!(
            (other - g - (NO_WORD - FIRST_LETTER - 4.0).max(0.0)).abs() < 1e-3,
            "{g}"
        );
    }

    #[test]
    fn what_stands_in_the_text_stays_in_one_piece() {
        let list = [("as", 5.0), ("on", 5.0), ("we", 5.0)];
        let words = [(LEFT, 0.0, "as"), (RIGHT, 0.4, "on"), (LEFT, 0.9, "we")];
        assert_eq!(read(&drawn(&words, 0), &list).len(), 3);
        let standing = read(&drawn(&words, 2), &list);
        assert_eq!(
            standing.iter().map(|word| word.0).collect::<Vec<_>>(),
            [2, 1]
        );
    }

    /// One of the taps that typed them slid so far that it may be a swipe.
    #[test]
    fn letters_that_stand_in_the_text_stay_as_they_are() {
        let list = [("we", 5.0), ("my", 5.0), ("weeny", 9.0), ("men", 8.0)];
        let taps = [(LEFT, 0.0, "w"), (LEFT, 0.2, "e"), (RIGHT, 0.4, "my")];
        for slid in 0..2 {
            let mut drawn = drawn(&taps, 2);
            let tap = &mut drawn.touches[slid].samples;
            tap[1].at.x = tap[0].at.x - 0.8;
            assert!(Swiped::read(&shipped(), &drawn.keyboard, tap).is_some());
            assert_eq!(read(&drawn, &list), [one(2, ""), one(1, "my")].concat());
        }
    }

    #[test]
    fn one_touch_is_read_as_any_swipe() {
        let words = vocabulary(&[("something", 9.0), ("smoothing", 11.0), ("seething", 12.0)]);
        let drawn = drawn(&[(LEFT, 0.0, "something")], 0);
        let all = [&words];
        let words = Words {
            vocabularies: &all,
            of_one_key: &[],
            cost: 0.0,
        };
        let network = shipped();
        let samples = &drawn.touches[0].samples;
        let alone = Swiped::read(&network, &drawn.keyboard, samples)
            .unwrap()
            .candidates(&all, SHORTLIST);
        assert_eq!(
            Thumbs::new(&network, &drawn, &[words]).candidates(0..1, SHORTLIST),
            std::slice::from_ref(&alone)
        );
        let taken_back = ["something".to_owned()];
        let gains = vec![2.0; contenders(&alone).len()];
        let asked = |language, before: Before<'_>, found| {
            assert_eq!((language, before), (0, Before::Everything));
            Ok::<_, ()>(weigh(found, &gains, &taken_back))
        };
        let read = read_words(&network, &drawn, &[words], asked).unwrap();
        assert_eq!(
            read,
            [Word {
                touches: 1,
                costs: vec![weigh(alone, &gains, &taken_back)]
            }]
        );
    }

    /// On a split keyboard either half has a `g` of its own, and the keyboard as a whole tells one.
    #[test]
    fn a_thumb_draws_the_letters_of_its_own_half() {
        let keys = |letters: &str, right: f32| -> Vec<_> {
            let of_half = |key: &Key| letters.contains(char::from(b'a' + key.unit));
            let keys = qwerty_keys().into_iter().filter(of_half);
            keys.map(|key| Key {
                x: key.x + right * key.width,
                ..key
            })
            .collect()
        };
        let halves = [keys("qwertasdfgzxcv", 0.0), keys("yuiopghjklvbnm", 4.0)];
        let list = [("tag", 9.0), ("tap", 9.0), ("him", 9.0), ("gum", 9.0)];
        for last in [LEFT, RIGHT] {
            let all = [halves[1 - last].clone(), halves[last].clone()].concat();
            let keyboard = Keyboard::new(&all).unwrap();
            let halves = halves.each_ref().map(|keys| keyboard.with_only(keys));
            let touch = |half: usize, start: f32, keys: &str| {
                let mut samples = swiped(&halves[half], keys);
                samples.iter_mut().for_each(|sample| sample.time += start);
                Touch { half, samples }
            };
            let touches = vec![touch(LEFT, 0.0, "tag"), touch(RIGHT, 2.0, "gum")];
            let drawn = Drawn {
                keyboard,
                halves,
                touches,
                standing: 0,
            };
            let words = [(1, "tag".to_owned()), (1, "gum".to_owned())];
            assert_eq!(
                read(&drawn, &list),
                words,
                "the keyboard's g is that of {last}"
            );
        }
    }

    #[test]
    fn every_word_is_asked_for_by_what_stands_before_it() {
        let (ours, theirs) = (vocabulary(&[("on", 5.0)]), vocabulary(&[("as", 5.0)]));
        let languages = [[&ours], [&theirs]];
        let languages = languages.each_ref().map(|words| Words {
            vocabularies: words,
            of_one_key: &[],
            cost: 0.0,
        });
        let asked = std::cell::RefCell::new(Vec::new());
        let weigh = |language, before: Before<'_>, found| {
            asked.borrow_mut().push((language, format!("{before:?}")));
            Ok::<_, ()>(weigh(found, &[], &[]))
        };
        let touches = [(LEFT, 0.0, "as"), (RIGHT, 0.5, "on")];
        for (standing, last) in [(0, Before::Word("as", 1)), (1, Before::Standing(1))] {
            let read = read_words(&shipped(), &drawn(&touches, standing), &languages, weigh);
            let words = read.unwrap();
            let words = words.iter().map(|word| likeliest(&word.costs).unwrap());
            let words: Vec<_> = words
                .map(|(language, (_, text))| (language, &text[..]))
                .collect();
            assert_eq!(words, [(1, "as"), (0, "on")]);
            let first = Before::Everything;
            let expected = [first, first, last]
                .map(|before| [0, 1].map(|language| (language, format!("{before:?}"))));
            assert_eq!(asked.take(), expected.concat());
        }
    }

    #[test]
    fn a_tap_costs_as_far_as_it_is_off_the_key() {
        let keyboard = qwerty();
        let centre = keyboard.centre(7).unwrap();
        let off = |x: f32, y: f32| Point {
            x: centre.x + x,
            y: centre.y + y,
        };
        assert_eq!(miss(&keyboard, centre, centre), 0.0);
        // One spread off is half a nat, whichever way.
        assert!((miss(&keyboard, off(0.38, 0.0), centre) - 0.5).abs() < 1e-4);
        assert!((miss(&keyboard, off(0.0, 0.24 * 1.5), centre) - 0.5).abs() < 1e-4);
        let between = tapped(&keyboard, off(0.5, 0.0));
        assert_eq!(between.frames(), 1);
        let (h, j) = (between.key(7)[0], between.key(9)[0]);
        assert!((h - j).abs() < 1e-3 && h > 0.45, "{h} {j}");
        assert!(tapped(&keyboard, centre).key(7)[0] > 0.9);
    }
}
