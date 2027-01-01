//! Finds the words a path most likely spells: an exact search of the vocabulary that leaves a
//! branch as soon as no word in it can enter the result any more.

use crate::keyboard::UNIT_COUNT;
use crate::network::Emissions;
use crate::vocabulary::{Place, Vocabulary, WordId, WordPath, MAX_KEYS};

/// A word found for a path.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Found {
    /// The word.
    pub word: WordId,
    /// The keys it stops on.
    pub path: WordPath,
    /// Natural logarithm of the probability that the path spells them.
    pub spelled: f32,
    /// The word's cost in the vocabulary.
    pub cost: f32,
    /// `spelled` less the weighted cost: what the words are ranked by here.
    pub score: f32,
}

/// The `limit` best words of `vocabulary`, best first. `cost_weight` says how much a word's cost
/// counts against how well the path spells it.
pub fn search(
    vocabulary: &Vocabulary,
    emissions: &Emissions,
    cost_weight: f32,
    limit: usize,
) -> Vec<Found> {
    if vocabulary.is_empty() || emissions.frames() == 0 || limit == 0 {
        return Vec::new();
    }
    let width = emissions.frames() + 1;
    let mut search = Search {
        vocabulary,
        emissions,
        cost_weight,
        limit,
        width,
        reach: vec![0.0; (MAX_KEYS + 1) * width],
        found: Vec::with_capacity(limit + 1),
    };
    // Nothing is spelled yet as long as every frame so far is blank.
    let mut nothing = 1.0;
    search.reach[0] = nothing;
    for (slot, blank) in search.reach[1..].iter_mut().zip(emissions.blanks()) {
        nothing *= blank;
        *slot = nothing;
    }
    search.visit(vocabulary.root(), WordPath::default(), 0);
    search.found
}

struct Search<'a> {
    vocabulary: &'a Vocabulary,
    emissions: &'a Emissions,
    cost_weight: f32,
    limit: usize,
    /// Frames plus one.
    width: usize,
    /// `reach[depth * width + i]`: the probability that the path's first `i` frames spell the
    /// keys in hand up to `depth`.
    reach: Vec<f32>,
    found: Vec<Found>,
}

impl Search<'_> {
    /// Searches the words that go on from `place`, which `keys` (`depth` of them) lead to.
    fn visit(&mut self, place: Place, keys: WordPath, depth: usize) {
        if depth == MAX_KEYS {
            return;
        }
        // The best branch first: it raises the bar for the others.
        let mut branches = [(f32::NEG_INFINITY, 0u8, place); UNIT_COUNT];
        let mut count = 0;
        let before = &self.reach[depth * self.width..][..self.width - 1];
        for step in self.vocabulary.steps(place) {
            let meant = self.emissions.key(step.unit);
            // The probability of everything that begins with these keys: no word can have more.
            let most: f32 = before
                .iter()
                .zip(meant)
                .map(|(reach, meant)| reach * meant)
                .sum();
            let best = most.ln() - self.cost_weight * step.lowest_cost;
            if best > self.bar() {
                branches[count] = (best, step.unit, step.to);
                count += 1;
            }
        }
        let branches = &mut branches[..count];
        branches.sort_unstable_by(|a, b| b.0.total_cmp(&a.0));
        for &mut (best, unit, to) in branches {
            if best <= self.bar() {
                break;
            }
            let keys = keys.with(depth, unit);
            let spelled = self.extend(unit, depth).ln();
            for (word, cost) in self.vocabulary.words_at(to) {
                let score = spelled - self.cost_weight * cost;
                // Not `<=`: a path that cannot spell the word has no score.
                if score > self.bar() {
                    let at = self.found.partition_point(|found| found.score >= score);
                    self.found.insert(
                        at,
                        Found {
                            word,
                            path: keys,
                            spelled,
                            cost,
                            score,
                        },
                    );
                    self.found.truncate(self.limit);
                }
            }
            self.visit(to, keys, depth + 1);
        }
    }

    /// Fills the reach of the keys in hand plus `unit`; the probability that the whole path
    /// spells just them.
    fn extend(&mut self, unit: u8, depth: usize) -> f32 {
        let (before, after) = self.reach.split_at_mut((depth + 1) * self.width);
        let before = &before[depth * self.width..];
        let after = &mut after[..self.width];
        let (mut on_key, mut past_key) = (0.0f32, 0.0f32);
        after[0] = 0.0;
        for (((slot, reach), meant), blank) in after[1..]
            .iter_mut()
            .zip(before)
            .zip(self.emissions.key(unit))
            .zip(self.emissions.blanks())
        {
            past_key = (past_key + on_key) * blank;
            on_key = (on_key + reach) * meant;
            *slot = on_key + past_key;
        }
        after[self.width - 1]
    }

    /// The score a word must beat to enter the result.
    fn bar(&self) -> f32 {
        if self.found.len() < self.limit {
            f32::NEG_INFINITY
        } else {
            self.found[self.limit - 1].score
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vocabulary::tests::vocabulary;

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

            let found = search(&words, &emissions, weight, 10);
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
    fn a_layout_without_a_words_key_cannot_spell_it() {
        let words = vocabulary(&[("ab", 1.0), ("ac", 1.0)]);
        let mut keys = vec![0.0; UNIT_COUNT * 4];
        keys[..8].fill(0.25);
        let found = search(&words, &Emissions::new(4, keys, vec![0.5; 4]), 1.0, 5);
        assert_eq!(found.len(), 1);
        assert_eq!(words.text(found[0].word, &found[0].path), "ab");
    }

    #[test]
    fn nothing_to_search_finds_nothing() {
        let emissions = Emissions::new(2, vec![0.5; UNIT_COUNT * 2], vec![0.5; 2]);
        assert!(search(&Vocabulary::default(), &emissions, 1.0, 5).is_empty());
        assert!(search(&vocabulary(&[("ab", 1.0)]), &emissions, 1.0, 0).is_empty());
    }
}
