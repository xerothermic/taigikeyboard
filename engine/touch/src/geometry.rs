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
    fn the_length_is_that_of_the_line() {
        let corner = [(0.0, 0.0), (3.0, 0.0), (3.0, 4.0)].map(|(x, y)| Point { x, y });
        assert_eq!(length(corner), 7.0);
        assert_eq!(length([]), 0.0);
    }
}
