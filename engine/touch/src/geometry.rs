//! Points and the paths fingers draw.

/// A position, in key widths (`Keyboard::point`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    /// To the right.
    pub x: f32,
    /// Downwards.
    pub y: f32,
}

impl Point {
    /// The square of the distance to `other`.
    pub fn distance_squared(self, other: Self) -> f32 {
        let (x, y) = (self.x - other.x, self.y - other.y);
        x * x + y * y
    }

    /// The distance to `other`.
    pub fn distance(self, other: Self) -> f32 {
        self.distance_squared(other).sqrt()
    }

    /// The point `share` of the way to `other`.
    fn towards(self, other: Self, share: f32) -> Self {
        Self {
            x: self.x + (other.x - self.x) * share,
            y: self.y + (other.y - self.y) * share,
        }
    }
}

/// One touch sample: where and when.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sample {
    /// Where the finger was.
    pub at: Point,
    /// Seconds on any clock that runs forward.
    pub time: f32,
}

/// The length of the line through `points`.
pub fn length(points: impl IntoIterator<Item = Point>) -> f32 {
    let mut points = points.into_iter();
    let Some(mut last) = points.next() else {
        return 0.0;
    };
    let mut total = 0.0;
    for point in points {
        total += last.distance(point);
        last = point;
    }
    total
}

/// How far a resting finger strays from where it came to rest, in key widths.
const REST_RADIUS: f32 = 0.25;
/// The longest rest that is part of drawing a word, as a share of the time the finger moves.
const LONGEST_REST: f32 = 0.2;

/// `samples` with every rest cut down to the longest one that is part of drawing a word: a finger
/// that stays longer waits for its user, who looks for a key or at the words offered.
/// `samples` must not be empty.
pub fn without_long_rests(samples: &[Sample]) -> Vec<Sample> {
    let duration = |&(from, to): &(usize, usize)| samples[to].time - samples[from].time;
    let mut rests = rests(samples);
    rests.sort_by(|one, other| duration(other).total_cmp(&duration(one)));
    // A rest is long beside the time that is left without it and the longer ones.
    let mut moving = samples[samples.len() - 1].time - samples[0].time;
    rests.retain(|rest| {
        let left = moving - duration(rest);
        let is_long = duration(rest) > LONGEST_REST * left;
        if is_long {
            moving = left;
        }
        is_long
    });

    let mut cut = vec![samples[0]];
    let (mut index, mut time) = (0, samples[0].time);
    while index + 1 < samples.len() {
        let rest = rests.iter().find(|(from, _)| *from == index);
        let next = rest.map_or(index + 1, |&(_, to)| to);
        time += if rest.is_some() {
            LONGEST_REST * moving
        } else {
            samples[next].time - samples[index].time
        };
        cut.push(Sample {
            at: samples[next].at,
            time,
        });
        index = next;
    }
    cut
}

/// The first and the last sample of each stretch on which the finger stays about where it began.
fn rests(samples: &[Sample]) -> Vec<(usize, usize)> {
    let mut rests = Vec::new();
    let mut from = 0;
    while from + 1 < samples.len() {
        let stays = samples[from + 1..]
            .iter()
            .take_while(|sample| sample.at.distance(samples[from].at) <= REST_RADIUS)
            .count();
        if stays > 0 {
            rests.push((from, from + stays));
        }
        from += stays.max(1);
    }
    rests
}

/// `count` points spaced evenly in time along `samples`, both ends included: where the finger
/// slowed down they lie close together. `samples` must not be empty.
pub fn evenly_in_time(samples: &[Sample], count: usize) -> Vec<Point> {
    let (first, last) = (samples[0], samples[samples.len() - 1]);
    if last.time <= first.time {
        return evenly_along(samples, count);
    }
    let mut next = 1;
    (0..count)
        .map(|index| {
            if index + 1 == count {
                return last.at;
            }
            let time = first.time + (last.time - first.time) * index as f32 / (count - 1) as f32;
            while next + 1 < samples.len() && samples[next].time <= time {
                next += 1;
            }
            let (from, to) = (samples[next - 1], samples[next]);
            let share = if to.time > from.time {
                (time - from.time) / (to.time - from.time)
            } else {
                1.0
            };
            from.at.towards(to.at, share.clamp(0.0, 1.0))
        })
        .collect()
}

/// `count` points spaced evenly along the line through `samples`, both ends included.
/// `samples` must not be empty.
pub fn evenly_along(samples: &[Sample], count: usize) -> Vec<Point> {
    stations(samples, count)
        .into_iter()
        .map(|station| station.at)
        .collect()
}

/// The points of [`evenly_along`], each with the time the finger came there first.
pub fn stations(samples: &[Sample], count: usize) -> Vec<Sample> {
    let (first, last) = (samples[0], samples[samples.len() - 1]);
    let total = length(samples.iter().map(|sample| sample.at));
    if total <= 0.0 {
        return vec![first; count];
    }
    let mut points = Vec::with_capacity(count);
    let (mut segment, mut before) = (1, 0.0);
    for index in 0..count {
        if index + 1 == count {
            points.push(last);
            break;
        }
        let along = total * index as f32 / (count - 1) as f32;
        loop {
            let (from, to) = (samples[segment - 1], samples[segment]);
            let step = from.at.distance(to.at);
            if before + step >= along || segment + 1 == samples.len() {
                let share = if step > 0.0 {
                    (along - before) / step
                } else {
                    0.0
                };
                let share = share.clamp(0.0, 1.0);
                points.push(Sample {
                    at: from.at.towards(to.at, share),
                    time: from.time + (to.time - from.time) * share,
                });
                break;
            }
            before += step;
            segment += 1;
        }
    }
    points
}

#[cfg(test)]
mod tests {
    use super::*;

    fn samples(path: &[(f32, f32, f32)]) -> Vec<Sample> {
        path.iter()
            .map(|&(x, y, time)| Sample {
                at: Point { x, y },
                time,
            })
            .collect()
    }

    fn xs(points: &[Point]) -> Vec<f32> {
        points
            .iter()
            .map(|point| (point.x * 1000.0).round() / 1000.0)
            .collect()
    }

    #[test]
    fn points_lie_closer_together_where_the_finger_was_slower() {
        // One key width in the first second, three in the second one.
        let path = samples(&[(0.0, 0.0, 5.0), (1.0, 0.0, 6.0), (4.0, 0.0, 7.0)]);
        assert_eq!(xs(&evenly_in_time(&path, 5)), [0.0, 0.5, 1.0, 2.5, 4.0]);
        assert_eq!(xs(&evenly_along(&path, 5)), [0.0, 1.0, 2.0, 3.0, 4.0]);
    }

    #[test]
    fn a_path_without_time_is_spaced_by_length() {
        let path = samples(&[(0.0, 0.0, 2.0), (1.0, 0.0, 2.0), (4.0, 0.0, 2.0)]);
        assert_eq!(evenly_in_time(&path, 5), evenly_along(&path, 5));
    }

    #[test]
    fn samples_at_one_moment_or_place_do_no_harm() {
        let path = samples(&[
            (0.0, 0.0, 0.0),
            (1.0, 0.0, 1.0),
            (2.0, 0.0, 1.0),
            (2.0, 0.0, 2.0),
        ]);
        for points in [evenly_in_time(&path, 9), evenly_along(&path, 9)] {
            assert_eq!(points.len(), 9);
            assert!(points.iter().all(|point| point.x.is_finite()));
            assert_eq!((points[0].x, points[8].x), (0.0, 2.0));
        }
        let still = samples(&[(3.0, 1.0, 0.0), (3.0, 1.0, 1.0)]);
        assert_eq!(evenly_along(&still, 3), [Point { x: 3.0, y: 1.0 }; 3]);
    }

    #[test]
    fn a_long_rest_is_cut_down_and_a_short_one_stays() {
        // A second on the way to each of two keys, and a rest in between and at the end.
        let with_rests = |between: f32, last: f32| {
            samples(&[
                (0.0, 0.0, 3.0),
                (2.0, 0.0, 4.0),
                (2.1, 0.0, 4.0 + between / 2.0),
                (2.0, 0.1, 4.0 + between),
                (4.0, 0.0, 5.0 + between),
                (4.0, 0.1, 5.0 + between + last),
            ])
        };
        let times = |samples: &[Sample]| -> Vec<f32> {
            let times = samples.iter().map(|sample| sample.time - 3.0);
            times.map(|time| (time * 100.0).round() / 100.0).collect()
        };
        let short = with_rests(0.3, 0.3);
        assert_eq!(without_long_rests(&short), short);
        // Of two seconds of moving 0.4 are a fifth.
        assert_eq!(
            times(&without_long_rests(&with_rests(1.0, 9.0))),
            [0.0, 1.0, 1.4, 2.4, 2.8]
        );
        // A rest that is not cut counts as moving.
        assert_eq!(
            times(&without_long_rests(&with_rests(0.2, 1.0))),
            [0.0, 1.0, 1.1, 1.2, 2.2, 2.64]
        );
    }

    #[test]
    fn a_finger_that_only_rests_does_no_harm() {
        let still = samples(&[(3.0, 1.0, 0.0), (3.1, 1.0, 1.0), (3.0, 1.0, 2.0)]);
        let cut = without_long_rests(&still);
        assert!(cut.iter().all(|sample| sample.time == 0.0));
        let one = samples(&[(3.0, 1.0, 5.0)]);
        assert_eq!(without_long_rests(&one), one);
    }

    #[test]
    fn the_length_is_that_of_the_line() {
        let corner = [(0.0, 0.0), (3.0, 0.0), (3.0, 4.0)].map(|(x, y)| Point { x, y });
        assert_eq!(length(corner), 7.0);
        assert_eq!(length([]), 0.0);
    }
}
