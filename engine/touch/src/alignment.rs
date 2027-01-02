//! How well a path runs along a word's keys: the finger must pass them in order, close to each,
//! and head for the next one in between.

use crate::geometry::{length, stations, Point, Sample};
use crate::keyboard::{Keyboard, UNIT_COUNT};
use crate::vocabulary::WordPath;

/// Distance between the points a path is aligned at, in key widths, and how many there are at
/// least and at most.
const SPACING: f32 = 0.3;
const POINTS: std::ops::RangeInclusive<usize> = 8..=160;
/// The direction at a point is taken from this far before it to this far after, in key widths.
const DIRECTION_REACH: f32 = 0.25;

/// How far a path usually misses a key it stops on, runs beside the line between two keys, and
/// begins and ends from the first and the last key: standard deviations in key widths.
const MISS: f32 = 0.28;
const DRIFT: f32 = 0.35;
const START: f32 = 0.25;
const END: Point = Point { x: 0.45, y: 0.38 };

/// What missing a key, running beside the line to the next and heading elsewhere count against
/// each other; the latter two by the key width travelled.
const MISS_WEIGHT: f32 = 1.30;
const DRIFT_WEIGHT: f32 = 0.18;
const HEADING_WEIGHT: f32 = 1.56;

/// A path ready to be compared with words.
pub struct Aligner<'a> {
    keyboard: &'a Keyboard,
    points: Vec<Point>,
    /// When the finger came to each point.
    times: Vec<f32>,
    /// The direction of travel at every point, of length one.
    headings: Vec<Point>,
    /// Distance between two points.
    spacing: f32,
    /// By unit, what passing the key at each point costs; filled when first needed.
    misses: Vec<Option<Box<[f32]>>>,
    /// By pair of units, what travelling from the first point to each point costs on the way
    /// from the one key to the other; filled when first needed.
    ways: Vec<Option<Box<[f32]>>>,
    /// Scratch: the lowest cost of standing at each point with the keys so far behind.
    row: Vec<f32>,
}

/// How a path fits a word's keys; lower is better.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Fit {
    /// What the best alignment of the path with the keys between its ends costs.
    pub way: f32,
    /// How far from the first key the path begins.
    pub start: f32,
    /// How far from the last key it ends.
    pub end: f32,
}

impl<'a> Aligner<'a> {
    /// The aligner of the path `samples`, which must not be empty.
    pub fn new(keyboard: &'a Keyboard, samples: &[Sample]) -> Self {
        let total = length(samples.iter().map(|sample| sample.at));
        let count = ((total / SPACING).ceil() as usize + 1).clamp(*POINTS.start(), *POINTS.end());
        let (points, times): (Vec<_>, Vec<_>) = stations(samples, count)
            .into_iter()
            .map(|station| (station.at, station.time))
            .unzip();
        let spacing = total / (count - 1) as f32;
        let reach = ((DIRECTION_REACH / spacing.max(1e-3)).round() as usize).max(1);
        let headings = (0..count)
            .map(|index| {
                let (from, to) = (
                    points[index.saturating_sub(reach)],
                    points[(index + reach).min(count - 1)],
                );
                let length = from.distance(to).max(1e-6);
                Point {
                    x: (to.x - from.x) / length,
                    y: (to.y - from.y) / length,
                }
            })
            .collect();
        Self {
            keyboard,
            headings,
            spacing,
            misses: vec![None; UNIT_COUNT],
            ways: vec![None; UNIT_COUNT * UNIT_COUNT],
            row: vec![0.0; count],
            points,
            times,
        }
    }

    /// How the path fits `word`; None when the layout lacks one of its keys.
    pub fn fit(&mut self, word: &WordPath) -> Option<Fit> {
        let (first, last) = (word.unit(0), word.unit(word.len() - 1));
        let (start, end) = (self.keyboard.centre(first)?, self.keyboard.centre(last)?);
        let (begins, ends) = (self.points[0], self.points[self.points.len() - 1]);
        let (x, y) = (ends.x - end.x, ends.y - end.y);
        let fit = Fit {
            way: 0.0,
            start: robust(begins.distance_squared(start) / (2.0 * START * START)),
            end: robust(x * x / (2.0 * END.x * END.x) + y * y / (2.0 * END.y * END.y)),
        };

        Some(Fit {
            way: self.align(word, |_, _, _| ())?,
            ..fit
        })
    }

    /// When the finger came to each key of `word`, and when it left it again; None when the layout
    /// lacks one.
    pub fn times(&mut self, word: &WordPath) -> Option<Vec<(f32, f32)>> {
        /// The finger is at a key as long as it is this near to where it passes it, in key widths.
        const NEAR: f32 = 0.5;
        let count = self.points.len();
        let mut left_from = vec![0; word.len().max(2) * count];
        self.align(word, |index, point, from| {
            left_from[index * count + point] = from
        })?;
        let mut passes = vec![count - 1; word.len()];
        for index in (1..word.len()).rev() {
            passes[index - 1] = left_from[index * count + passes[index]];
        }
        let is_away =
            |from: usize, point: &Point| point.distance_squared(self.points[from]) > NEAR * NEAR;
        Some(
            passes
                .into_iter()
                .enumerate()
                .map(|(index, pass)| {
                    let arrived = if index == 0 {
                        0
                    } else if index + 1 == word.len() {
                        self.points[..pass]
                            .iter()
                            .rposition(|point| is_away(pass, point))
                            .map_or(0, |away| away + 1)
                    } else {
                        pass
                    };
                    let left = self.points[pass..]
                        .iter()
                        .position(|point| is_away(pass, point))
                        .map_or(count - 1, |away| pass + away);
                    (self.times[arrived], self.times[left])
                })
                .collect(),
        )
    }

    /// The lowest cost of the way along the keys of `word`. `passed(index, point, from)` is told
    /// for each key after the first and each point the finger may have come to it at, where it
    /// left the key before.
    fn align(
        &mut self,
        word: &WordPath,
        mut passed: impl FnMut(usize, usize, usize),
    ) -> Option<f32> {
        self.row.fill(f32::INFINITY);
        self.row[0] = 0.0;
        // A way that means one key goes from it to it.
        for index in 1..word.len().max(2) {
            let (from, to) = (word.unit(index - 1), word.unit(index.min(word.len() - 1)));
            self.prepare(from, to)?;
            let way = self.ways[usize::from(from) * UNIT_COUNT + usize::from(to)].as_deref()?;
            let miss = self.misses[usize::from(to)].as_deref()?;
            // The lowest cost of having left the previous key at any point up to this one.
            let (mut left, mut left_at) = (f32::INFINITY, 0);
            for (point, ((slot, way), miss)) in self.row.iter_mut().zip(way).zip(miss).enumerate() {
                let here = *slot - way;
                if here < left {
                    (left, left_at) = (here, point);
                }
                passed(index, point, left_at);
                // The last key is where the path ends, which `end` judges.
                *slot = left + way + if index + 1 < word.len() { *miss } else { 0.0 };
            }
        }
        Some(self.row[self.row.len() - 1])
    }

    /// Fills the tables `fit` reads for the way between two keys.
    fn prepare(&mut self, from: u8, to: u8) -> Option<()> {
        let (a, b) = (self.keyboard.centre(from)?, self.keyboard.centre(to)?);
        if self.misses[usize::from(to)].is_none() {
            let miss = self
                .points
                .iter()
                .map(|point| MISS_WEIGHT * robust(point.distance_squared(b) / (2.0 * MISS * MISS)));
            self.misses[usize::from(to)] = Some(miss.collect());
        }
        let way = &mut self.ways[usize::from(from) * UNIT_COUNT + usize::from(to)];
        if way.is_none() {
            let line = Point {
                x: b.x - a.x,
                y: b.y - a.y,
            };
            let length_squared = (line.x * line.x + line.y * line.y).max(1e-6);
            let length = length_squared.sqrt();
            let mut total = 0.0;
            let costs = self.points.iter().zip(&self.headings).enumerate().map(
                |(index, (point, heading))| {
                    if index == 0 {
                        return 0.0;
                    }
                    let along = (point.x - a.x) * line.x + (point.y - a.y) * line.y;
                    let share = (along / length_squared).clamp(0.0, 1.0);
                    let nearest = Point {
                        x: a.x + share * line.x,
                        y: a.y + share * line.y,
                    };
                    let drift = robust(point.distance_squared(nearest) / (2.0 * DRIFT * DRIFT));
                    let ahead = (heading.x * line.x + heading.y * line.y) / length;
                    total += self.spacing * (DRIFT_WEIGHT * drift + HEADING_WEIGHT * (1.0 - ahead));
                    total
                },
            );
            *way = Some(costs.collect());
        }
        Some(())
    }
}

/// The cost of a squared error that forgives outliers: it grows with the logarithm.
fn robust(error: f32) -> f32 {
    (1.0 + error).ln()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keyboard::tests::qwerty;
    use crate::keyboard::unit_of_letter;

    /// A path through the centres of `keys`, a sample every tenth of the way.
    fn drawn(keyboard: &Keyboard, keys: &str) -> Vec<Sample> {
        let stops: Vec<Point> = keys.chars().map(|key| centre(keyboard, key)).collect();
        let mut samples = Vec::new();
        for pair in stops.windows(2) {
            for step in 0..=10 {
                let share = step as f32 / 10.0;
                samples.push(Sample {
                    at: Point {
                        x: pair[0].x + share * (pair[1].x - pair[0].x),
                        y: pair[0].y + share * (pair[1].y - pair[0].y),
                    },
                    time: samples.len() as f32 * 0.01,
                });
            }
        }
        samples
    }

    fn centre(keyboard: &Keyboard, key: char) -> Point {
        keyboard.centre(unit_of_letter(key).unwrap()).unwrap()
    }

    fn fit(keyboard: &Keyboard, samples: &[Sample], word: &str) -> Fit {
        let word = WordPath::of_letters(word).unwrap();
        Aligner::new(keyboard, samples).fit(&word).unwrap()
    }

    #[test]
    fn a_path_fits_the_word_it_was_drawn_for_best() {
        let keyboard = qwerty();
        let way =
            |drawn_for: &str, word: &str| fit(&keyboard, &drawn(&keyboard, drawn_for), word).way;
        for (word, others) in [
            ("helo", ["halo", "hero", "ho", "heko"]),
            ("taiuan", ["tan", "tain", "taian", "tauian"]),
        ] {
            let own = way(word, word);
            for other in others {
                assert!(
                    own < way(word, other),
                    "{word} {own} {other} {}",
                    way(word, other)
                );
            }
        }
        // `p` lies between `o` and nothing: leaving it out or adding it both cost.
        assert!(way("oi", "opi") > way("oi", "oi") + 1.0);
        assert!(way("opi", "oi") > way("opi", "opi") + 1.0);
    }

    #[test]
    fn the_ends_count_by_their_distance_to_the_first_and_last_key() {
        let keyboard = qwerty();
        let samples = drawn(&keyboard, "ad");
        let exact = fit(&keyboard, &samples, "ad");
        assert!(exact.start < 1e-6 && exact.end < 1e-6, "{exact:?}");
        let elsewhere = fit(&keyboard, &samples, "sf");
        let one_key = |deviation: f32| (1.0 + 1.0 / (2.0 * deviation * deviation)).ln();
        assert!((elsewhere.start - one_key(START)).abs() < 1e-4);
        assert!((elsewhere.end - one_key(END.x)).abs() < 1e-4);
    }

    #[test]
    fn a_word_with_a_key_the_layout_lacks_has_no_fit() {
        let keyboard = qwerty();
        let word = WordPath::of_letters_with_o_dot_key("hoo").unwrap();
        let samples = drawn(&keyboard, "ho");
        assert_eq!(Aligner::new(&keyboard, &samples).fit(&word), None);
    }

    #[test]
    fn the_times_are_those_the_finger_was_near_the_keys_at() {
        let keyboard = qwerty();
        // From `q` to `t` and back to `e`, a key width every five samples.
        let mut samples = Vec::new();
        for (from, to) in [('q', 't'), ('t', 'e')] {
            let (from, to) = (centre(&keyboard, from), centre(&keyboard, to));
            let count = (5.0 * from.distance(to)).round() as usize;
            for step in 0..count {
                let share = step as f32 / count as f32;
                samples.push(Sample {
                    at: Point {
                        x: from.x + share * (to.x - from.x),
                        y: from.y,
                    },
                    time: samples.len() as f32 * 0.01,
                });
            }
        }
        samples.push(Sample {
            at: centre(&keyboard, 'e'),
            time: samples.len() as f32 * 0.01,
        });
        let word = WordPath::of_letters("qte").unwrap();
        let times = Aligner::new(&keyboard, &samples).times(&word).unwrap();
        // `t` is four key widths away, `e` two more; half a key width is 0.025 s.
        let expected = [(0.0, 0.025), (0.2, 0.225), (0.275, 0.3)];
        for ((reached, left), (at, until)) in times.iter().zip(expected) {
            assert!((reached - at).abs() < 0.02, "{times:?}");
            assert!((left - until).abs() < 0.02, "{times:?}");
        }
        assert_eq!(times.len(), 3);
    }

    /// The cost of the way by its definition: the lowest over every way to lay the keys between
    /// the ends onto the points, in order.
    #[test]
    fn the_way_is_the_best_of_all_alignments() {
        let keyboard = qwerty();
        let samples = drawn(&keyboard, "sdre");
        for letters in ["se", "sre", "sdre", "erds", "sfre"] {
            let word = WordPath::of_letters(letters).unwrap();
            let mut aligner = Aligner::new(&keyboard, &samples);
            let found = aligner.fit(&word).unwrap().way;
            let count = aligner.points.len();
            let units: Vec<usize> = word.units().map(usize::from).collect();
            let leg = |index: usize, from: usize, to: usize| {
                let way = aligner.ways[units[index] * UNIT_COUNT + units[index + 1]].as_ref();
                way.map_or(f32::NAN, |way| way[to] - way[from])
            };
            let miss = |index: usize, point: usize| {
                aligner.misses[units[index]]
                    .as_ref()
                    .map_or(f32::NAN, |miss| miss[point])
            };
            // Lowest cost of the keys from `index` on, standing on key `index` at point `from`.
            fn rest(
                index: usize,
                from: usize,
                keys: usize,
                count: usize,
                leg: &dyn Fn(usize, usize, usize) -> f32,
                miss: &dyn Fn(usize, usize) -> f32,
            ) -> f32 {
                if index + 2 == keys {
                    return leg(index, from, count - 1);
                }
                (from..count)
                    .map(|to| {
                        leg(index, from, to)
                            + miss(index + 1, to)
                            + rest(index + 1, to, keys, count, leg, miss)
                    })
                    .fold(f32::INFINITY, f32::min)
            }
            let tried = rest(0, 0, units.len(), count, &leg, &miss);
            assert!((found - tried).abs() < 1e-3, "{letters}: {found} {tried}");
        }
    }
}
