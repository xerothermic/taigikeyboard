//! The wire form of a swipe.

use protos::engine::{ReadSwipe, SwipeReading, SwipeReadings};

use crate::error::TouchError;
use crate::geometry::Sample;
use crate::keyboard::{unit_of_key, Key, Keyboard};
use crate::swipe::Reading;

/// More samples than any swipe has: ten seconds of them.
const MOST_SAMPLES: usize = 1_200;

/// The layout and the path of a swipe. Keys that type no letter are passed over.
pub fn swipe(request: &ReadSwipe) -> Result<(Keyboard, Vec<Sample>), TouchError> {
    let keys: Vec<Key> = request
        .keys
        .iter()
        .filter_map(|key| {
            let unit = unit_of_key(&key.text)?;
            Some(Key {
                unit,
                x: key.x,
                y: key.y,
                width: key.width,
                height: key.height,
            })
        })
        .collect();
    let keyboard = Keyboard::new(&keys).ok_or(TouchError::MalformedSwipe("no letter keys"))?;
    let count = request.x.len();
    if request.y.len() != count || request.time.len() != count {
        return Err(TouchError::MalformedSwipe(
            "samples without a position or a time",
        ));
    }
    if count > MOST_SAMPLES {
        return Err(TouchError::MalformedSwipe("too many samples"));
    }
    let samples: Vec<Sample> = (0..count)
        .map(|index| Sample {
            at: keyboard.point(request.x[index], request.y[index]),
            time: request.time[index],
        })
        .collect();
    if samples.iter().any(|sample| {
        !(sample.at.x.is_finite() && sample.at.y.is_finite() && sample.time.is_finite())
    }) {
        return Err(TouchError::MalformedSwipe("a sample that is nowhere"));
    }
    Ok((keyboard, samples))
}

/// The answer to a swipe.
pub fn readings(readings: Vec<Reading>) -> SwipeReadings {
    SwipeReadings {
        readings: readings
            .into_iter()
            .map(|Reading { text, probability }| SwipeReading { text, probability })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use protos::engine::LetterKey;

    fn key(text: &str, x: f32) -> LetterKey {
        LetterKey {
            text: text.to_owned(),
            x,
            y: 0.0,
            width: 10.0,
            height: 10.0,
        }
    }

    fn request() -> ReadSwipe {
        ReadSwipe {
            keys: vec![
                key("q", 0.0),
                key("W", 10.0),
                key("-", 20.0),
                key("o\u{0358}", 30.0),
            ],
            x: vec![5.0, 15.0],
            y: vec![5.0, 5.0],
            time: vec![1.0, 1.1],
            ..Default::default()
        }
    }

    #[test]
    fn a_swipe_is_read_in_key_widths() {
        let (keyboard, samples) = swipe(&request()).unwrap();
        let units: Vec<u8> = keyboard.keys().map(|(unit, _)| unit).collect();
        assert_eq!(units, [16, 22, crate::keyboard::O_DOT]);
        assert_eq!(
            (samples[1].at.x, samples[1].at.y, samples[1].time),
            (1.5, 0.5, 1.1)
        );
    }

    #[test]
    fn a_swipe_that_makes_no_sense_is_refused() {
        let refused = |change: fn(&mut ReadSwipe)| {
            let mut request = request();
            change(&mut request);
            matches!(swipe(&request), Err(TouchError::MalformedSwipe(_)))
        };
        assert!(refused(|request| request.keys.clear()));
        assert!(refused(|request| request.y.truncate(1)));
        assert!(refused(|request| request.time.clear()));
        assert!(refused(|request| request.x[0] = f32::NAN));
        assert!(refused(|request| request.time[1] = f32::INFINITY));
        assert!(refused(|request| {
            for axis in [&mut request.x, &mut request.y, &mut request.time] {
                axis.resize(MOST_SAMPLES + 1, 0.0);
            }
        }));
    }
}
