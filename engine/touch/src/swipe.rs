//! From a swipe to the words it may mean.

use crate::alignment::{Aligner, Fit};
use crate::geometry::{evenly_in_time, without_long_rests, Sample};
use crate::keyboard::Keyboard;
use crate::network::{Emissions, Network, Waves};
use crate::reading::{ranked, Reading};
use crate::search::{search, Bounds, Found};
use crate::taps::Costs;
use crate::vocabulary::{Vocabulary, WordPath};

/// Words the search hands on to be ranked with everything known about them.
pub const SHORTLIST: usize = 60;
/// How much a word's cost counts in the search, against the network's own
/// judgement.
pub(crate) const SEARCH_COST_WEIGHT: f32 = 0.8;
/// How far the words of a swipe are searched: a finger waits for the answer. However little it is
/// like any word, it means one.
pub(crate) const BOUNDS: Bounds = Bounds {
    lowest: f32::NEG_INFINITY,
    frames: 500_000,
};

/// What speaks against a word, each by its weight. Fitted to the bundled
/// network by softmax regression, so the scores are on the scale of natural
/// logarithms and make probabilities: on 6,555 recorded English swipes (How We
/// Swipe, MIT licence) and 16,000 swipes of Taigi words put together from
/// pieces of such recordings (`docs/engine/touch.md`).
pub(crate) mod weight {
    /// The network's −ln p that the path spells the word's keys.
    pub const SPELLED: f32 = 0.337;
    /// The parts of the word's [`Fit`](crate::alignment::Fit).
    pub const WAY: f32 = 0.186;
    pub const START: f32 = 0.331;
    pub const END: f32 = 0.717;
    /// Its −ln p among all words.
    pub const COST: f32 = 0.589;
    /// Each key: every further one gives the path another chance to miss.
    pub const KEY: f32 = -1.009;
    /// What the word before adds to its ln p.
    pub const GAIN: f32 = -0.758;
}

/// A word the user has just taken back must be this much better than the
/// others to come first again, in nats.
const TAKEN_BACK: f32 = 3.0;

/// How likely a reading must be to be shown beside the first two.
const WORTH_SHOWING: f32 = 0.01;

/// A word a swipe may mean, with all that speaks for and against it.
#[derive(Clone, Debug, PartialEq)]
pub struct Candidate {
    /// What it writes.
    pub text: String,
    /// The keys it stops on.
    pub path: WordPath,
    /// Natural logarithm of the network's probability that the path spells its
    /// keys.
    pub spelled: f32,
    /// How the path runs along its keys.
    pub fit: Fit,
    /// Negative natural logarithm of its probability among all words.
    pub cost: f32,
    /// What else speaks against it when both thumbs drew it ([`crate::thumbs`]); 0 for one finger.
    pub together: f32,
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
            + self.together
    }
}

/// A swipe with its long rests cut down, and what the network read in it.
pub(crate) struct Swipe {
    samples: Vec<Sample>,
    waves: Waves,
}

impl Swipe {
    /// None for a touch that did not move.
    pub(crate) fn read(network: &Network, keyboard: &Keyboard, samples: &[Sample]) -> Option<Self> {
        if !samples.iter().any(|sample| sample.at != samples[0].at) {
            return None;
        }
        let samples = without_long_rests(samples);
        let path: Vec<_> = evenly_in_time(&samples, network.points())
            .into_iter()
            .map(|point| keyboard.share(point))
            .collect();
        let waves = network.read(&path);
        Some(Self { samples, waves })
    }

    /// Which of the keys on `keyboard` it means when.
    pub(crate) fn emissions(&self, keyboard: &Keyboard) -> Emissions {
        let keys: Vec<_> = keyboard
            .keys()
            .map(|(unit, centre)| (unit, keyboard.share(centre)))
            .collect();
        self.waves.emissions(&keys)
    }

    /// The same as a swipe on `keyboard`.
    pub(crate) fn on<'a>(&self, keyboard: &'a Keyboard) -> Drawn<'a> {
        Drawn {
            emissions: self.emissions(keyboard),
            aligner: Aligner::new(keyboard, &self.samples),
        }
    }
}

/// A swipe as it is compared with words.
pub struct Drawn<'a> {
    emissions: Emissions,
    aligner: Aligner<'a>,
}

impl<'a> Drawn<'a> {
    /// Has `network` read `samples` on `keyboard`. None for a touch that did not move.
    pub fn read(network: &Network, keyboard: &'a Keyboard, samples: &[Sample]) -> Option<Self> {
        Swipe::read(network, keyboard, samples).map(|swipe| swipe.on(keyboard))
    }

    /// The words of `vocabularies` that it may mean, best first as far as the swipe alone tells,
    /// at most `limit`.
    pub fn candidates(&mut self, vocabularies: &[&Vocabulary], limit: usize) -> Vec<Candidate> {
        let mut candidates = Vec::with_capacity(limit);
        for vocabulary in vocabularies {
            for found in search(
                vocabulary,
                &self.emissions,
                SEARCH_COST_WEIGHT,
                limit,
                BOUNDS,
            ) {
                let Found {
                    word,
                    path,
                    spelled,
                    cost,
                    ..
                } = found;
                let Some(fit) = self.aligner.fit(&path) else {
                    continue;
                };
                candidates.push(Candidate {
                    text: vocabulary.text(word, &path),
                    path,
                    spelled,
                    fit,
                    cost,
                    together: 0.0,
                });
            }
        }
        best(candidates, limit)
    }
}

/// The `limit` best of `candidates`, best first.
pub(crate) fn best(mut candidates: Vec<Candidate>, limit: usize) -> Vec<Candidate> {
    candidates.sort_by(|a, b| a.cost_alone().total_cmp(&b.cost_alone()));
    candidates.truncate(limit);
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

/// Ranks `candidates` once more with the word before, likeliest first. `gains`
/// is what that adds to the ln p of each of the [`contenders`], in their order,
/// or empty where nothing is known; `taken_back` are words the user has just
/// deleted after a swipe.
pub fn rank(candidates: Vec<Candidate>, gains: &[f32], taken_back: &[String]) -> Vec<Reading> {
    // One word found by two paths (POJ's `oo`, with and without its key) is one reading.
    ranked(weigh(candidates, gains, taken_back))
}

/// What [`rank`] ranks: each word with what speaks against it, as −ln p up to a constant that is
/// the same for every word of a swipe.
pub fn weigh(candidates: Vec<Candidate>, gains: &[f32], taken_back: &[String]) -> Costs {
    candidates
        .into_iter()
        .enumerate()
        .map(|(index, candidate)| {
            let gain = gains.get(index).copied().unwrap_or(0.0);
            let refused = taken_back
                .iter()
                .any(|word| word.eq_ignore_ascii_case(&candidate.text));
            let cost = candidate.cost_alone()
                + weight::GAIN * gain
                + if refused { TAKEN_BACK } else { 0.0 };
            (cost, candidate.text)
        })
        .collect()
}

/// Of all that a swipe may mean, `readings` with the likeliest first, what is
/// worth showing, at most `limit`: the first `always`, those likely enough, and
/// the first one again with an `h` more or less (`tsi` and `tshi`, `then` and
/// `ten`), however unlikely. That key lies on the way between many others, and
/// the network can be far too sure of what a finger meant that came past it.
pub fn worth_showing(mut readings: Vec<Reading>, always: usize, limit: usize) -> Vec<Reading> {
    let Some(first) = readings.first() else {
        return readings;
    };
    let twin = readings
        .iter()
        .position(|reading| differ_by_an_h(&first.text, &reading.text));
    let shown = readings
        .iter()
        .take(limit)
        .enumerate()
        .take_while(|(index, reading)| *index < always || reading.probability >= WORTH_SHOWING)
        .count();
    match twin {
        Some(twin) if twin >= shown && limit > 2 => {
            let twin = readings.swap_remove(twin);
            readings.truncate(shown.min(limit - 1));
            readings.push(twin);
        }
        _ => readings.truncate(shown),
    }
    readings
}

/// Whether one word is the other with an `h` more between two of its letters.
fn differ_by_an_h(one: &str, other: &str) -> bool {
    let (one, other) = (one.as_bytes(), other.as_bytes());
    let (short, long) = if one.len() < other.len() {
        (one, other)
    } else {
        (other, one)
    };
    long.len() == short.len() + 1
        && (1..short.len()).any(|at| {
            long[at] == b'h' && long[..at] == short[..at] && long[at + 1..] == short[at..]
        })
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::geometry::Point;
    use crate::keyboard::tests::qwerty;
    use crate::keyboard::unit_of_letter;
    use crate::network::tests::shipped;
    use crate::vocabulary::tests::vocabulary;

    /// A finger that slows down at each of `keys` and is fastest halfway between two.
    pub(crate) fn drawn(keyboard: &Keyboard, keys: &str) -> Vec<Sample> {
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

    fn candidates(
        network: &Network,
        keyboard: &Keyboard,
        samples: &[Sample],
        vocabularies: &[&Vocabulary],
        limit: usize,
    ) -> Vec<Candidate> {
        Drawn::read(network, keyboard, samples)
            .map_or_else(Vec::new, |mut drawn| drawn.candidates(vocabularies, limit))
    }

    fn read(keys: &str, words: &Vocabulary, gains: &[f32], taken_back: &[String]) -> Vec<Reading> {
        let keyboard = qwerty();
        let samples = drawn(&keyboard, keys);
        let found = candidates(&shipped(), &keyboard, &samples, &[words], SHORTLIST);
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
    fn words_of_every_vocabulary_are_found() {
        let keyboard = qwerty();
        let (words, own) = (
            vocabulary(&[("to", 5.0), ("world", 9.0)]),
            vocabulary(&[("Tove", 9.0)]),
        );
        let samples = drawn(&keyboard, "tove");
        let found = candidates(&shipped(), &keyboard, &samples, &[&words, &own], SHORTLIST);
        assert_eq!(found[0].text, "Tove");
        assert!(found.iter().any(|candidate| candidate.text == "to"));
        let best = candidates(&shipped(), &keyboard, &samples, &[&words, &own], 1);
        assert_eq!(best, found[..1]);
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
            assert!(candidates(&shipped(), &keyboard, samples, &[&words], SHORTLIST).is_empty());
        }
        assert!(rank(Vec::new(), &[], &[]).is_empty());
    }

    fn shown(readings: &[(&str, f32)], limit: usize) -> Vec<String> {
        shown_always(2, readings, limit)
    }

    fn shown_always(always: usize, readings: &[(&str, f32)], limit: usize) -> Vec<String> {
        let readings = readings
            .iter()
            .map(|&(text, probability)| Reading {
                text: text.to_owned(),
                probability,
            })
            .collect();
        worth_showing(readings, always, limit)
            .into_iter()
            .map(|reading| reading.text)
            .collect()
    }

    #[test]
    fn the_next_best_word_is_shown_however_unlikely_and_others_when_likely() {
        let unsure = [("tau", 0.5), ("tai", 0.3), ("tsau", 0.15), ("tsai", 0.005)];
        assert_eq!(shown(&unsure, 5), ["tau", "tai", "tsau"]);
        assert_eq!(shown(&unsure, 2), ["tau", "tai"]);
        assert_eq!(shown(&unsure, 1), ["tau"]);
        assert!(shown(&unsure, 0).is_empty());
        let sure = [("taigi", 0.98), ("taiki", 0.005), ("taihi", 0.002)];
        assert_eq!(shown(&sure, 5), ["taigi", "taiki"]);
        assert_eq!(shown(&sure[..1], 5), ["taigi"]);
        assert!(shown(&[], 5).is_empty());
    }

    #[test]
    fn where_room_is_dear_a_word_read_with_certainty_stands_alone() {
        let sure = [("taigi", 0.98), ("taiki", 0.005), ("taihi", 0.002)];
        assert_eq!(shown_always(1, &sure, 5), ["taigi"]);
        let unsure = [("tau", 0.5), ("tai", 0.3), ("tsau", 0.15), ("tsai", 0.005)];
        assert_eq!(shown_always(1, &unsure, 5), ["tau", "tai", "tsau"]);
        let past_h = [("tsi", 0.985), ("tsu", 0.005), ("tshi", 0.003)];
        assert_eq!(shown_always(1, &past_h, 5), ["tsi", "tshi"]);
    }

    /// As a finger drawn past `h` on its way from `s` to `i` was read.
    #[test]
    fn the_word_with_an_h_more_or_less_is_shown_however_unlikely() {
        let past_h = [
            ("tsi", 0.4),
            ("tsu", 0.3),
            ("tsiu", 0.1),
            ("tsii", 0.08),
            ("tsui", 0.06),
            ("tshi", 0.01),
        ];
        assert_eq!(shown(&past_h, 5), ["tsi", "tsu", "tsiu", "tsii", "tshi"]);
        assert_eq!(shown(&past_h, 3), ["tsi", "tsu", "tshi"]);
        assert_eq!(shown(&past_h, 2), ["tsi", "tsu"]);
        let sure = [
            ("then", 0.97),
            ("they", 0.01),
            ("the", 0.006),
            ("ten", 0.005),
        ];
        assert_eq!(shown(&sure, 5), ["then", "they", "ten"]);
        // Among the others already.
        let likely = [("pah", 0.6), ("phah", 0.3), ("poah", 0.1)];
        assert_eq!(shown(&likely, 5), ["pah", "phah", "poah"]);
    }

    #[test]
    fn an_h_at_either_end_is_not_passed_on_the_way() {
        for (one, other, is_twin) in [
            ("tsi", "tshi", true),
            ("phah", "pah", true),
            ("khahah", "khaah", true),
            ("ta", "tah", false),
            ("am", "ham", false),
            ("tsi", "tsui", false),
            ("tshi", "tshi", false),
            ("h", "", false),
            ("h", "hh", false),
            ("café", "chafé", true),
            ("é", "h", false),
        ] {
            assert_eq!(differ_by_an_h(one, other), is_twin, "{one} {other}");
            assert_eq!(differ_by_an_h(other, one), is_twin, "{other} {one}");
        }
    }

    #[test]
    fn a_word_reached_by_two_paths_is_one_reading() {
        let keyboard = qwerty();
        let words = vocabulary(&[("to", 5.0)]);
        let found = candidates(
            &shipped(),
            &keyboard,
            &drawn(&keyboard, "to"),
            &[&words],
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
            &[&words],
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
