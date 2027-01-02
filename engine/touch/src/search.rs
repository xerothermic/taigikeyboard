//! Finds the words a path most likely spells: an exact search of the vocabulary that leaves a
//! branch as soon as no word in it can enter the result any more.
//!
//! Two thumbs may draw a word together. Each spells the keys of its own half in their order, so
//! the search keeps what each of them can have spelled so far apart, and a word is as likely as
//! the two together.

use crate::keyboard::UNIT_COUNT;
use crate::network::Emissions;
use crate::vocabulary::{Place, Vocabulary, WordId, WordPath, MAX_KEYS};

/// The most fingers that draw a word together.
pub const MOST_FINGERS: usize = 2;

/// Which finger draws which key of a word.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Shares {
    /// Bit `i`: the second finger draws key `i`.
    second: u32,
    /// Bit `i`: the finger of key `i` has drawn it already, as its last one, and is still there:
    /// the second `p` of `papa`, whose `a` the other thumb draws.
    held: u32,
}

impl Shares {
    /// The finger that draws key `index`: 0 or 1.
    pub fn finger(&self, index: usize) -> usize {
        (self.second >> index & 1) as usize
    }

    /// Whether key `index` is where its finger still is.
    pub fn is_held(&self, index: usize) -> bool {
        self.held >> index & 1 == 1
    }

    fn with(self, index: usize, finger: usize, is_held: bool) -> Self {
        Self {
            second: self.second | (finger as u32) << index,
            held: self.held | u32::from(is_held) << index,
        }
    }
}

/// A word found for a path.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Found {
    /// The word.
    pub word: WordId,
    /// The keys it stops on.
    pub path: WordPath,
    /// The fingers that draw them.
    pub shares: Shares,
    /// Natural logarithm of the probability that the path spells them.
    pub spelled: f32,
    /// The word's cost in the vocabulary.
    pub cost: f32,
    /// `spelled` less the weighted cost: what the words are ranked by here.
    pub score: f32,
}

/// How far a search goes. Without bounds it finds the best words there are, and where no word is
/// like the path it looks through most of the vocabulary for them.
#[derive(Clone, Copy, Debug)]
pub struct Bounds {
    /// The score that a word must beat to be worth finding.
    pub lowest: f32,
    /// The most frames it goes over: every beginning of a word that it goes on from, the likeliest
    /// first, takes those of every finger.
    pub frames: usize,
}

/// The `limit` best words of `vocabulary` within `bounds`, best first. `cost_weight` says how much
/// a word's cost counts against how well the path spells it.
pub fn search(
    vocabulary: &Vocabulary,
    emissions: &Emissions,
    cost_weight: f32,
    limit: usize,
    bounds: Bounds,
) -> Vec<Found> {
    search_together(
        vocabulary,
        std::slice::from_ref(emissions),
        cost_weight,
        limit,
        bounds,
    )
}

/// The `limit` best words of `vocabulary` within `bounds` that `fingers`, at most
/// [`MOST_FINGERS`], draw together: each draws those of its keys in their order, and nothing else.
pub fn search_together(
    vocabulary: &Vocabulary,
    fingers: &[Emissions],
    cost_weight: f32,
    limit: usize,
    bounds: Bounds,
) -> Vec<Found> {
    let is_nothing = fingers.iter().any(|emissions| emissions.frames() == 0);
    if vocabulary.is_empty() || fingers.is_empty() || is_nothing || limit == 0 {
        return Vec::new();
    }
    let mut search = Search {
        vocabulary,
        fingers: fingers.iter().map(Finger::new).collect(),
        cost_weight,
        limit,
        found: Vec::with_capacity(limit + 1),
        bounds,
    };
    let mut begun = Begun::default();
    for (progress, finger) in begun.fingers.iter_mut().zip(&search.fingers) {
        progress.whole = finger.reach[finger.width - 1].ln();
    }
    search.visit(vocabulary.root(), begun, 0);
    search.found
}

/// What one finger has drawn, and what it may have spelled with it.
struct Finger<'a> {
    emissions: &'a Emissions,
    /// Frames plus one.
    width: usize,
    /// `reach[stops * width + i]`: the probability that the first `i` frames spell the finger's
    /// keys in hand up to `stops`.
    reach: Vec<f32>,
    /// Scratch for [`Self::anew`].
    anew: Vec<f32>,
}

/// How far a finger has come with the keys in hand.
#[derive(Clone, Copy)]
struct Progress {
    /// Its keys among them.
    stops: usize,
    /// The last one.
    last: Option<u8>,
    /// Natural logarithm of the probability of everything that begins with its keys, and of just
    /// them.
    most: f32,
    whole: f32,
}

impl Default for Progress {
    fn default() -> Self {
        Self {
            stops: 0,
            last: None,
            most: 0.0,
            whole: 0.0,
        }
    }
}

/// The keys in hand.
#[derive(Clone, Copy, Default)]
struct Begun {
    path: WordPath,
    shares: Shares,
    fingers: [Progress; MOST_FINGERS],
}

/// How a finger draws one more key.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Stop {
    /// It goes there.
    New,
    /// It is there still.
    Held,
    /// It lifts and comes down there again.
    Again,
}

/// One more key, by one of the fingers.
#[derive(Clone, Copy)]
struct Branch {
    /// The most a word behind it can score.
    best: f32,
    unit: u8,
    finger: usize,
    stop: Stop,
    to: Place,
}

/// The most branches from one place: every key by each finger, and where one is already, both ways
/// to draw it once more.
const MOST_BRANCHES: usize = (UNIT_COUNT + 1) * MOST_FINGERS;

struct Search<'a> {
    vocabulary: &'a Vocabulary,
    fingers: Vec<Finger<'a>>,
    cost_weight: f32,
    limit: usize,
    found: Vec<Found>,
    /// What is left of them.
    bounds: Bounds,
}

impl<'a> Finger<'a> {
    fn new(emissions: &'a Emissions) -> Self {
        let width = emissions.frames() + 1;
        let mut reach = vec![0.0; (MAX_KEYS + 1) * width];
        // Nothing is spelled yet as long as every frame so far is blank.
        let mut nothing = 1.0;
        reach[0] = nothing;
        for (slot, blank) in reach[1..].iter_mut().zip(emissions.blanks()) {
            nothing *= blank;
            *slot = nothing;
        }
        Self {
            emissions,
            width,
            reach,
            anew: vec![0.0; width - 1],
        }
    }

    /// The probability of everything that begins with the first `stops` keys in hand and `unit`:
    /// no word can have more.
    fn most(&mut self, stops: usize, unit: u8, stop: Stop) -> f32 {
        if stop == Stop::Again {
            self.fill_anew(stops);
        }
        let before = match stop {
            Stop::Again => &self.anew[..],
            _ => &self.reach[stops * self.width..][..self.width - 1],
        };
        before
            .iter()
            .zip(self.emissions.key(unit))
            .map(|(reach, meant)| reach * meant)
            .sum()
    }

    /// Fills the reach of the first `stops` keys in hand plus `unit`; the probability that all the
    /// finger drew spells just them.
    fn extend(&mut self, stops: usize, unit: u8, stop: Stop) -> f32 {
        if stop == Stop::Again {
            self.fill_anew(stops);
        }
        let (before, after) = self.reach.split_at_mut((stops + 1) * self.width);
        let before = match stop {
            Stop::Again => &self.anew[..],
            _ => &before[stops * self.width..][..self.width - 1],
        };
        let (first, after) = after[..self.width].split_at_mut(1);
        let (mut on_key, mut past_key) = (0.0f32, 0.0f32);
        first[0] = 0.0;
        for touch in self.emissions.touches() {
            // No key goes on past a lift.
            past_key += on_key;
            on_key = 0.0;
            for (((slot, reach), meant), blank) in after[touch.clone()]
                .iter_mut()
                .zip(&before[touch.clone()])
                .zip(&self.emissions.key(unit)[touch.clone()])
                .zip(&self.emissions.blanks()[touch])
            {
                past_key = (past_key + on_key) * blank;
                on_key = (on_key + reach) * meant;
                *slot = on_key + past_key;
            }
        }
        after[self.width - 2]
    }

    /// The reach of the first `stops` keys for one more that is drawn by a later touch than they
    /// were: what they had reached when it began, as long as it means nothing.
    fn fill_anew(&mut self, stops: usize) {
        let before = &self.reach[stops * self.width..][..self.width];
        for touch in self.emissions.touches() {
            let mut reach = before[touch.start];
            for frame in touch {
                self.anew[frame] = reach;
                reach *= self.emissions.blanks()[frame];
            }
        }
    }
}

impl Search<'_> {
    /// Searches the words that go on from `place`, which the keys in hand (`depth` of them) lead
    /// to.
    fn visit(&mut self, place: Place, begun: Begun, depth: usize) {
        let frames = self.fingers.iter().map(|finger| finger.width - 1).sum();
        let Some(left) = self.bounds.frames.checked_sub(frames) else {
            return;
        };
        if depth == MAX_KEYS {
            return;
        }
        self.bounds.frames = left;
        // The best branch first: it raises the bar for the others.
        let mut branches = [Branch {
            best: f32::NEG_INFINITY,
            unit: 0,
            finger: 0,
            stop: Stop::New,
            to: place,
        }; MOST_BRANCHES];
        let mut count = 0;
        for step in self.vocabulary.steps(place) {
            for index in 0..self.fingers.len() {
                let progress = begun.fingers[index];
                let stops: &[Stop] = if progress.last == Some(step.unit) {
                    &[Stop::Held, Stop::Again]
                } else {
                    &[Stop::New]
                };
                for &stop in stops {
                    let most = match stop {
                        Stop::Held => progress.most,
                        _ => self.fingers[index]
                            .most(progress.stops, step.unit, stop)
                            .ln(),
                    };
                    let best = begun.others(index) + most - self.cost_weight * step.lowest_cost;
                    if best > self.bar() {
                        branches[count] = Branch {
                            best,
                            unit: step.unit,
                            finger: index,
                            stop,
                            to: step.to,
                        };
                        count += 1;
                    }
                }
            }
        }
        let branches = &mut branches[..count];
        branches.sort_unstable_by(|a, b| b.best.total_cmp(&a.best));
        for &mut branch in branches {
            if branch.best <= self.bar() {
                break;
            }
            let begun = self.extend(begun, depth, &branch);
            let spelled: f32 = begun.fingers[..self.fingers.len()]
                .iter()
                .fold(0.0, |sum, progress| sum + progress.whole);
            for (word, cost) in self.vocabulary.words_at(branch.to) {
                let score = spelled - self.cost_weight * cost;
                // Not `<=`: a path that cannot spell the word has no score.
                if score > self.bar() {
                    self.take(Found {
                        word,
                        path: begun.path,
                        shares: begun.shares,
                        spelled,
                        cost,
                        score,
                    });
                }
            }
            self.visit(branch.to, begun, depth + 1);
        }
    }

    /// The keys in hand plus that of `branch`.
    fn extend(&mut self, mut begun: Begun, depth: usize, branch: &Branch) -> Begun {
        let Branch {
            unit, finger, stop, ..
        } = *branch;
        begun.path = begun.path.with(depth, unit);
        begun.shares = begun.shares.with(depth, finger, stop == Stop::Held);
        if stop != Stop::Held {
            let progress = &mut begun.fingers[finger];
            progress.most = self.fingers[finger].most(progress.stops, unit, stop).ln();
            progress.whole = self.fingers[finger].extend(progress.stops, unit, stop).ln();
            progress.stops += 1;
            progress.last = Some(unit);
        }
        begun
    }

    /// Takes a word into the result. Of the ways two fingers may share a word's keys, the best one
    /// stays.
    fn take(&mut self, new: Found) {
        if let Some(other) = self.found.iter().position(|found| found.word == new.word) {
            if self.found[other].score >= new.score {
                return;
            }
            self.found.remove(other);
        }
        let at = self.found.partition_point(|found| found.score >= new.score);
        self.found.insert(at, new);
        self.found.truncate(self.limit);
    }

    /// The score a word must beat to enter the result.
    fn bar(&self) -> f32 {
        match self.found.get(self.limit - 1) {
            Some(last) => last.score.max(self.bounds.lowest),
            None => self.bounds.lowest,
        }
    }
}

impl Begun {
    /// The most the fingers but `index` can have spelled, as a logarithm.
    fn others(&self, index: usize) -> f32 {
        let others = self.fingers.iter().enumerate();
        others
            .filter(|&(other, _)| other != index)
            .fold(0.0, |sum, (_, progress)| sum + progress.most)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vocabulary::tests::vocabulary;

    const NONE: Bounds = Bounds {
        lowest: f32::NEG_INFINITY,
        frames: usize::MAX,
    };

    /// Numbers that look random and are the same every time.
    struct Numbers(u64);

    impl Numbers {
        fn next(&mut self) -> f32 {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 40) as f32 / (1u64 << 24) as f32
        }

        fn word(&mut self, letters: &[u8]) -> String {
            let length = 2 + (self.next() * 6.0) as usize;
            (0..length)
                .map(|_| char::from(letters[(self.next() * letters.len() as f32) as usize]))
                .collect()
        }
    }

    fn emissions(numbers: &mut Numbers, frames: usize) -> Emissions {
        let mut scores: Vec<Vec<f32>> = (0..frames)
            .map(|_| {
                (0..=UNIT_COUNT)
                    .map(|_| numbers.next().powi(6) + 1e-4)
                    .collect()
            })
            .collect();
        for frame in &mut scores {
            let total: f32 = frame.iter().sum();
            frame.iter_mut().for_each(|score| *score /= total);
        }
        let keys = (0..UNIT_COUNT).flat_map(|unit| {
            scores
                .iter()
                .map(move |frame| frame[unit])
                .collect::<Vec<_>>()
        });
        Emissions::new(
            frames,
            keys.collect(),
            scores.iter().map(|frame| frame[UNIT_COUNT]).collect(),
        )
    }

    /// The probability that the frames spell `path`, by the definition: every
    /// way to lay its keys over the frames, blanks between and around them.
    fn spelled(path: &WordPath, emissions: &Emissions) -> f32 {
        let states = 2 * path.len() + 1;
        let on = |state: usize, frame: usize| {
            if state.is_multiple_of(2) {
                emissions.blanks()[frame]
            } else {
                emissions.key(path.unit(state / 2))[frame]
            }
        };
        let mut row = vec![0.0f64; states];
        (row[0], row[1]) = (f64::from(on(0, 0)), f64::from(on(1, 0)));
        for frame in 1..emissions.frames() {
            row = (0..states)
                .map(|state| {
                    let skip = if state % 2 == 1 && state > 1 {
                        row[state - 2]
                    } else {
                        0.0
                    };
                    let step = if state > 0 { row[state - 1] } else { 0.0 };
                    (row[state] + step + skip) * f64::from(on(state, frame))
                })
                .collect();
        }
        (row[states - 1] + row[states - 2]) as f32
    }

    #[test]
    fn the_search_finds_what_trying_every_word_finds() {
        let mut numbers = Numbers(7);
        for round in 0..20 {
            let list: Vec<(String, f32)> = (0..400)
                .map(|_| {
                    (
                        numbers.word(b"abcdeo"),
                        (numbers.next() * 20_000.0).floor() / 2048.0,
                    )
                })
                .collect();
            let words = vocabulary(
                &list
                    .iter()
                    .filter(|(word, _)| WordPath::of_letters(word).is_some())
                    .map(|(word, cost)| (word.as_str(), *cost))
                    .collect::<Vec<_>>(),
            );
            let emissions = emissions(&mut numbers, 12);
            let weight = 0.2 + numbers.next();

            let mut tried: Vec<(String, f32)> = Vec::new();
            for (word, cost) in &list {
                let Some(path) = WordPath::of_letters(word) else {
                    continue;
                };
                let score = spelled(&path, &emissions).ln() - weight * cost;
                match tried.iter_mut().find(|(other, _)| other == word) {
                    Some((_, best)) => *best = best.max(score),
                    None => tried.push((word.clone(), score)),
                }
            }
            tried.sort_by(|a, b| b.1.total_cmp(&a.1));

            let found = search(&words, &emissions, weight, 10, NONE);
            assert_eq!(found.len(), 10);
            for (found, (word, score)) in found.iter().zip(&tried) {
                assert_eq!(&words.text(found.word, &found.path), word, "round {round}");
                assert!(
                    (found.score - score).abs() < 1e-3,
                    "round {round}: {} {score}",
                    found.score
                );
            }
        }
    }

    #[test]
    fn a_search_within_bounds_leaves_out_the_least_likely_words() {
        let mut numbers = Numbers(3);
        let list: Vec<String> = (0..300).map(|_| numbers.word(b"abcdeo")).collect();
        let words: Vec<(&str, f32)> = list
            .iter()
            .filter(|word| WordPath::of_letters(word).is_some())
            .map(|word| (word.as_str(), 5.0))
            .collect();
        let words = vocabulary(&words);
        let emissions = emissions(&mut numbers, 12);
        let within = |lowest, frames| {
            let bounds = Bounds { lowest, frames };
            search(&words, &emissions, 1.0, 20, bounds)
        };
        let all = within(f32::NEG_INFINITY, usize::MAX);
        assert_eq!(all.len(), 20);
        assert_eq!(within(all[7].score, usize::MAX), all[..7]);
        // From the beginning alone no word of several letters is reached.
        assert!(within(f32::NEG_INFINITY, 12).is_empty());
        let some = within(f32::NEG_INFINITY, 60 * 12);
        assert_eq!(some[0], all[0]);
        assert!(some.len() == 20 && some != all);
    }

    /// The probability that a finger draws just `keys`, by the definition: each on some frames of
    /// one touch, blanks between them; one with `again` is the key before it once more, in a later
    /// touch.
    fn drawn(keys: &[(u8, bool)], emissions: &Emissions) -> f64 {
        /// Keys begun, whether the finger is on the last one, and whether it was in this touch.
        type State = (usize, bool, bool);
        let mut ways: Vec<(State, f64)> = vec![((0, false, false), 1.0)];
        for touch in emissions.touches() {
            for ((_, is_on, was_here), _) in &mut ways {
                (*is_on, *was_here) = (false, false);
            }
            for frame in touch {
                let on = |key: usize| f64::from(emissions.key(keys[key].0)[frame]);
                let blank = f64::from(emissions.blanks()[frame]);
                let mut next: Vec<(State, f64)> = Vec::new();
                let mut add =
                    |state: State, way: f64| match next.iter_mut().find(|to| to.0 == state) {
                        Some((_, sum)) => *sum += way,
                        None => next.push((state, way)),
                    };
                for &((begun, is_on, was_here), way) in &ways {
                    add((begun, false, was_here), way * blank);
                    if is_on {
                        add((begun, true, true), way * on(begun - 1));
                    }
                    if begun < keys.len() && !(keys[begun].1 && was_here) {
                        add((begun + 1, true, true), way * on(begun));
                    }
                }
                ways = next;
            }
        }
        ways.iter()
            .filter(|((begun, ..), _)| *begun == keys.len())
            .fold(0.0, |sum, (_, way)| sum + way)
    }

    /// The best logarithm of the probability that two fingers draw `path`, over every way to share
    /// its keys: a finger that is on a key already may stay there for the next one of the same.
    fn drawn_by_two(path: &WordPath, fingers: &[Emissions; 2]) -> f32 {
        let mut ways: Vec<[Vec<(u8, bool)>; 2]> = vec![Default::default()];
        for unit in path.units() {
            let mut next = Vec::new();
            for way in ways {
                for finger in 0..2 {
                    let is_there = way[finger].last().is_some_and(|key| key.0 == unit);
                    if is_there {
                        next.push(way.clone());
                    }
                    let mut way = way.clone();
                    way[finger].push((unit, is_there));
                    next.push(way);
                }
            }
            ways = next;
        }
        ways.iter()
            .map(|way| (drawn(&way[0], &fingers[0]).ln() + drawn(&way[1], &fingers[1]).ln()) as f32)
            .fold(f32::NEG_INFINITY, f32::max)
    }

    #[test]
    fn two_fingers_find_what_trying_every_word_and_every_way_to_share_its_keys_finds() {
        let mut numbers = Numbers(11);
        for round in 0..6 {
            let list: Vec<(String, f32)> = (0..60)
                .map(|_| {
                    (
                        numbers.word(b"abc"),
                        (numbers.next() * 8_000.0).floor() / 2048.0,
                    )
                })
                .filter(|(word, _)| WordPath::of_letters(word).is_some())
                .collect();
            let list: std::collections::BTreeMap<String, f32> = list.into_iter().collect();
            let words = vocabulary(
                &list
                    .iter()
                    .map(|(word, cost)| (word.as_str(), *cost))
                    .collect::<Vec<_>>(),
            );
            // One lifts once, the other one draws in one touch.
            let fingers = [
                emissions(&mut numbers, 3).then(&emissions(&mut numbers, 3)),
                emissions(&mut numbers, 5),
            ];
            let weight = 0.2 + numbers.next();
            let mut tried: Vec<(&String, f32)> = list
                .iter()
                .map(|(word, cost)| {
                    let path = WordPath::of_letters(word).unwrap();
                    (word, drawn_by_two(&path, &fingers) - weight * cost)
                })
                .collect();
            tried.sort_by(|a, b| b.1.total_cmp(&a.1));

            let found = search_together(&words, &fingers, weight, 10, NONE);
            assert_eq!(found.len(), 10);
            for (found, (word, score)) in found.iter().zip(tried) {
                assert_eq!(&words.text(found.word, &found.path), word, "round {round}");
                assert!(
                    (found.score - score).abs() < 1e-3,
                    "round {round}: {} {score}",
                    found.score
                );
            }
        }
    }

    /// Frames in which a finger is on the keys of `letters`, one after the other, for certain.
    fn on(letters: &str) -> Emissions {
        let frames = letters.len();
        let mut keys = vec![0.001; UNIT_COUNT * frames];
        for (frame, letter) in letters.bytes().enumerate() {
            keys[usize::from(letter - b'a') * frames + frame] = 0.9;
        }
        Emissions::new(frames, keys, vec![0.05; frames])
    }

    #[test]
    fn a_finger_that_is_on_a_key_still_types_it_again() {
        let words = vocabulary(&[("papa", 1.0)]);
        let found = search_together(&words, &[on("a"), on("p")], 1.0, 1, NONE);
        let shares = found[0].shares;
        let of = |key: usize| (shares.finger(key), shares.is_held(key));
        assert_eq!(
            [0, 1, 2, 3].map(of),
            [(1, false), (0, false), (1, true), (0, true)]
        );
        // One that came down twice typed it twice.
        let found = search_together(&words, &[on("a"), on("p").then(&on("p"))], 1.0, 1, NONE);
        assert!(!found[0].shares.is_held(2));
    }

    #[test]
    fn what_a_finger_drew_speaks_against_a_word_without_it() {
        let words = vocabulary(&[("at", 1.0), ("hat", 1.0)]);
        let found = search_together(&words, &[on("at"), on("h")], 1.0, 5, NONE);
        let texts = [0, 1].map(|index| words.text(found[index].word, &found[index].path));
        assert_eq!(texts, ["hat", "at"]);
        // `h` at 0.9, and nothing at 0.05.
        let less = found[0].spelled - found[1].spelled;
        assert!((less - (0.9f32 / 0.05).ln()).abs() < 1e-3, "{less}");
    }

    #[test]
    fn a_layout_without_a_words_key_cannot_spell_it() {
        let words = vocabulary(&[("ab", 1.0), ("ac", 1.0)]);
        let mut keys = vec![0.0; UNIT_COUNT * 4];
        keys[..8].fill(0.25);
        let found = search(&words, &Emissions::new(4, keys, vec![0.5; 4]), 1.0, 5, NONE);
        assert_eq!(found.len(), 1);
        assert_eq!(words.text(found[0].word, &found[0].path), "ab");
    }

    #[test]
    fn nothing_to_search_finds_nothing() {
        let emissions = Emissions::new(2, vec![0.5; UNIT_COUNT * 2], vec![0.5; 2]);
        assert!(search(&Vocabulary::default(), &emissions, 1.0, 5, NONE).is_empty());
        assert!(search(&vocabulary(&[("ab", 1.0)]), &emissions, 1.0, 0, NONE).is_empty());
    }
}
