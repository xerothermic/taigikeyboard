//! From a swipe to the words it may mean.

use crate::alignment::{Aligner, Fit};
use crate::geometry::{evenly_in_time, Sample};
use crate::keyboard::Keyboard;
use crate::network::Network;
use crate::search::{search, Found};
use crate::vocabulary::{Vocabulary, WordId, WordPath};

/// Words the search hands on to be ranked with everything known about them.
pub const SHORTLIST: usize = 60;
/// How much a word's cost counts in the search, against the network's own
/// judgement.
const SEARCH_COST_WEIGHT: f32 = 0.8;

/// What speaks against a word, each by its weight. Fitted by softmax
/// regression, so the scores are on the scale of natural logarithms and make
/// probabilities: on 9,000 recorded English swipes (How We Swipe, MIT licence)
/// and 8,000 swipes of Taigi words put together from pieces of such
/// recordings (`docs/engine/touch.md`).
mod weight {
    /// The network's −ln p that the path spells the word's keys.
    pub const SPELLED: f32 = 0.305;
    /// The parts of the word's [`Fit`](crate::alignment::Fit).
    pub const WAY: f32 = 0.356;
    pub const START: f32 = 1.694;
    pub const END: f32 = 1.048;
    /// Its −ln p among all words.
    pub const COST: f32 = 0.623;
    /// Each key: every further one gives the path another chance to miss.
    pub const KEY: f32 = -1.099;
    /// What the word before adds to its ln p.
    pub const GAIN: f32 = -0.902;
}

/// A word the user has just taken back must be this much better than the
/// others to come first again, in nats.
const TAKEN_BACK: f32 = 3.0;

/// A word a swipe may mean, with all that speaks for and against it.
#[derive(Clone, Debug, PartialEq)]
pub struct Candidate {
    /// What it writes.
    pub text: String,
    /// The word.
    pub word: WordId,
    /// The keys it stops on.
    pub path: WordPath,
    /// Natural logarithm of the network's probability that the path spells its
    /// keys.
    pub spelled: f32,
    /// How the path runs along its keys.
    pub fit: Fit,
    /// Negative natural logarithm of its probability among all words.
    pub cost: f32,
}

impl Candidate {
    /// What speaks against it, the word before aside.
    pub fn cost_alone(&self) -> f32 {
        weight::SPELLED * -self.spelled
            + weight::WAY * self.fit.way
            + weight::START * self.fit.start
            + weight::END * self.fit.end
            + weight::COST * self.cost
            + weight::KEY * self.path.len() as f32
    }
}

/// The words of `vocabulary` that `samples` may mean, best first as far as the
/// swipe alone tells, at most `limit`. Empty for a touch that did not move.
pub fn candidates(
    network: &Network,
    keyboard: &Keyboard,
    samples: &[Sample],
    vocabulary: &Vocabulary,
    limit: usize,
) -> Vec<Candidate> {
    let moved = samples.iter().any(|sample| sample.at != samples[0].at);
    if !moved {
        return Vec::new();
    }
    let path: Vec<_> = evenly_in_time(samples, network.points())
        .into_iter()
        .map(|point| keyboard.share(point))
        .collect();
    let keys: Vec<_> = keyboard
        .keys()
        .map(|(unit, centre)| (unit, keyboard.share(centre)))
        .collect();
    let emissions = network.read(&path, &keys);
    let mut aligner = Aligner::new(keyboard, samples);
    let mut candidates: Vec<Candidate> = search(vocabulary, &emissions, SEARCH_COST_WEIGHT, limit)
        .into_iter()
        .filter_map(
            |Found {
                 word,
                 path,
                 spelled,
                 cost,
                 ..
             }| {
                let fit = aligner.fit(&path)?;
                Some(Candidate {
                    text: vocabulary.text(word, &path),
                    word,
                    path,
                    spelled,
                    fit,
                    cost,
                })
            },
        )
        .collect();
    candidates.sort_by(|a, b| a.cost_alone().total_cmp(&b.cost_alone()));
    candidates
}

/// The first of `candidates` (best first), as far as the word before could
/// still put one in front: what it adds is bounded, so the others need not be
/// asked about.
pub fn contenders(candidates: &[Candidate]) -> &[Candidate] {
    /// What the largest gain is worth against the smallest, in nats.
    const REACH: f32 = -weight::GAIN * 12.0;
    let Some(first) = candidates.first() else {
        return candidates;
    };
    let bar = first.cost_alone() + REACH;
    &candidates[..candidates.partition_point(|candidate| candidate.cost_alone() <= bar)]
}

/// A word a swipe may mean.
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    /// What it writes.
    pub text: String,
    /// How likely it is what was meant, from 0 to 1.
    pub probability: f32,
}

/// Ranks `candidates` once more with the word before, likeliest first. `gains`
/// is what that adds to the ln p of each of the [`contenders`], in their order,
/// or empty where nothing is known; `taken_back` are words the user has just
/// deleted after a swipe.
pub fn rank(candidates: Vec<Candidate>, gains: &[f32], taken_back: &[String]) -> Vec<Reading> {
    let mut costs: Vec<(f32, String)> = Vec::with_capacity(candidates.len());
    for (index, candidate) in candidates.into_iter().enumerate() {
        let gain = gains.get(index).copied().unwrap_or(0.0);
        let refused = taken_back
            .iter()
            .any(|word| word.eq_ignore_ascii_case(&candidate.text));
        let cost =
            candidate.cost_alone() + weight::GAIN * gain + if refused { TAKEN_BACK } else { 0.0 };
        // One word found by two paths (POJ's `oo`, with and without its key) is one.
        match costs.iter_mut().find(|(_, text)| *text == candidate.text) {
            Some((lower, _)) => *lower = lower.min(cost),
            None => costs.push((cost, candidate.text)),
        }
    }
    costs.sort_by(|a, b| a.0.total_cmp(&b.0));
    let Some(&(lowest, _)) = costs.first() else {
        return Vec::new();
    };
    let total: f32 = costs.iter().map(|(cost, _)| (lowest - cost).exp()).sum();
    costs
        .into_iter()
        .map(|(cost, text)| Reading {
            text,
            probability: (lowest - cost).exp() / total,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geometry::Point;
    use crate::keyboard::tests::qwerty;
    use crate::keyboard::unit_of_letter;
    use crate::network::tests::shipped;
    use crate::vocabulary::tests::vocabulary;

    /// A finger that slows down at each of `keys` and is fastest halfway between two.
    fn drawn(keyboard: &Keyboard, keys: &str) -> Vec<Sample> {
        let stops: Vec<Point> = keys
            .chars()
            .map(|key| keyboard.centre(unit_of_letter(key).unwrap()).unwrap())
            .collect();
        let (mut samples, mut start) = (Vec::new(), 0.0);
        for pair in stops.windows(2) {
            let duration = 0.09 + 0.022 * pair[0].distance(pair[1]);
            for step in 0..12 {
                let time = step as f32 / 12.0;
                let share =
                    time - 0.55 * (std::f32::consts::TAU * time).sin() / std::f32::consts::TAU;
                samples.push(Sample {
                    at: Point {
                        x: pair[0].x + share * (pair[1].x - pair[0].x),
                        y: pair[0].y + share * (pair[1].y - pair[0].y),
                    },
                    time: start + duration * time,
                });
            }
            start += duration;
        }
        samples.push(Sample {
            at: stops[stops.len() - 1],
            time: start,
        });
        samples
    }

    fn read(keys: &str, words: &Vocabulary, gains: &[f32], taken_back: &[String]) -> Vec<Reading> {
        let keyboard = qwerty();
        let samples = drawn(&keyboard, keys);
        let found = candidates(&shipped(), &keyboard, &samples, words, SHORTLIST);
        rank(found, gains, taken_back)
    }

    #[test]
    fn a_drawn_word_is_read() {
        let list = [
            "hello", "hero", "halo", "jelly", "world", "would", "wild", "taiuan", "tauan", "don't",
            "dint",
        ];
        let words = vocabulary(&list.map(|word| (word, 9.0)));
        for (keys, word) in [
            ("helo", "hello"),
            ("world", "world"),
            ("taiuan", "taiuan"),
            ("dont", "don't"),
        ] {
            let readings = read(keys, &words, &[], &[]);
            assert_eq!(readings[0].text, word);
            assert!(readings[0].probability > 0.9, "{readings:?}");
            let total: f32 = readings.iter().map(|reading| reading.probability).sum();
            assert!((total - 1.0).abs() < 1e-3);
            assert!(readings
                .windows(2)
                .all(|two| two[0].probability >= two[1].probability));
        }
    }

    #[test]
    fn of_words_on_the_same_keys_the_commoner_one_comes_first_until_the_word_before_says_otherwise()
    {
        let words = vocabulary(&[("to", 4.0), ("too", 7.0)]);
        let alone = read("to", &words, &[], &[]);
        assert_eq!([&alone[0].text[..], &alone[1].text], ["to", "too"]);
        let after = read("to", &words, &[-3.0, 5.0], &[]);
        assert_eq!(after[0].text, "too");
    }

    #[test]
    fn a_word_just_taken_back_makes_way_for_the_next_best() {
        let words = vocabulary(&[("to", 5.0), ("too", 6.0)]);
        let again = read("to", &words, &[], &["To".to_owned()]);
        assert_eq!(again[0].text, "too");
    }

    #[test]
    fn a_touch_that_did_not_move_writes_nothing() {
        let keyboard = qwerty();
        let still = [Sample {
            at: Point { x: 1.0, y: 1.0 },
            time: 0.0,
        }; 5];
        let words = vocabulary(&[("to", 5.0)]);
        for samples in [&still[..], &still[..1], &[]] {
            assert!(candidates(&shipped(), &keyboard, samples, &words, SHORTLIST).is_empty());
        }
        assert!(rank(Vec::new(), &[], &[]).is_empty());
    }

    #[test]
    fn a_word_reached_by_two_paths_is_one_reading() {
        let keyboard = qwerty();
        let words = vocabulary(&[("to", 5.0)]);
        let found = candidates(
            &shipped(),
            &keyboard,
            &drawn(&keyboard, "to"),
            &words,
            SHORTLIST,
        );
        let candidate = |text: &str, cost: f32| Candidate {
            text: text.to_owned(),
            cost,
            ..found[0].clone()
        };
        let readings = rank(
            vec![
                candidate("hoo", 3.0),
                candidate("ho", 4.0),
                candidate("hoo", 5.0),
            ],
            &[],
            &[],
        );
        let texts: Vec<_> = readings.iter().map(|reading| &reading.text[..]).collect();
        assert_eq!(texts, ["hoo", "ho"]);
    }

    /// Those left out could not come first, whatever the word before.
    #[test]
    fn the_contenders_are_all_that_can_win() {
        let words = vocabulary(&[
            ("to", 1.0),
            ("too", 12.0),
            ("tp", 15.9),
            ("ro", 15.9),
            ("rip", 15.9),
        ]);
        let keyboard = qwerty();
        let found = candidates(
            &shipped(),
            &keyboard,
            &drawn(&keyboard, "to"),
            &words,
            SHORTLIST,
        );
        let contenders = contenders(&found).len();
        assert!(
            contenders < found.len(),
            "the list has a hopeless word: {found:?}"
        );
        for index in contenders..found.len() {
            let mut gains = vec![-3.0; found.len()];
            gains[index] = 9.0;
            assert_ne!(rank(found.clone(), &gains, &[])[0].text, found[index].text);
        }
    }
}
