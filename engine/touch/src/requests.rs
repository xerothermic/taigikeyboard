//! The wire form of swipes and key presses.

use protos::engine::{
    LetterKey, ReadSwipe, ReadTaps, SwipeReadings, SwipedWord, TapReadings, ThumbTouches,
    TouchReading,
};

use crate::error::TouchError;
use crate::geometry::{Point, Sample};
use crate::keyboard::{plain_letter, unit_of_key, unit_of_letter, Key, Keyboard};
use crate::mixed::Swiped;
use crate::reading::Reading;
use crate::taps::{Tap, MOST_TAPS};
use crate::thumbs::{Drawn, Touch};

/// More samples than any swipe has: ten seconds of them.
const MOST_SAMPLES: usize = 1_200;
/// More touches than anybody draws a word with: every way to cut them into words is tried.
const MOST_TOUCHES: usize = 8;

/// The layout of `keys`.
fn keyboard(keys: &[LetterKey]) -> Result<Keyboard, TouchError> {
    Keyboard::new(&letter_keys(keys)).ok_or(TouchError::Malformed("no letter keys"))
}

/// `keys` without those that type no letter.
fn letter_keys(keys: &[LetterKey]) -> Vec<Key> {
    keys.iter()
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
        .collect()
}

/// The layout and the path of a swipe.
pub fn swipe(request: &ReadSwipe) -> Result<(Keyboard, Vec<Sample>), TouchError> {
    let keyboard = keyboard(&request.keys)?;
    let samples = samples(&keyboard, [&request.x, &request.y, &request.time])?;
    Ok((keyboard, samples))
}

/// What both thumbs drew.
pub fn thumbs(request: &ReadSwipe, thumbs: &ThumbTouches) -> Result<Drawn, TouchError> {
    let keyboard = keyboard(&request.keys)?;
    let touches = thumbs
        .touches
        .iter()
        .map(|touch| {
            let samples = samples(&keyboard, [&touch.x, &touch.y, &touch.time])?;
            if samples.is_empty() {
                return Err(TouchError::Malformed("a touch without samples"));
            }
            let half = usize::from(touch.is_right);
            Ok(Touch { half, samples })
        })
        .collect::<Result<Vec<_>, _>>()?;
    let standing = thumbs.standing as usize;
    if touches.len() > MOST_TOUCHES || standing > touches.len() {
        return Err(TouchError::Malformed("too many touches"));
    }
    let halves = [&thumbs.left_keys, &thumbs.right_keys];
    Ok(Drawn {
        halves: halves.map(|keys| keyboard.with_only(&letter_keys(keys))),
        keyboard,
        touches,
        standing,
    })
}

/// The samples of a touch, on the scale of `keyboard`: where it was and when.
fn samples(keyboard: &Keyboard, [x, y, time]: [&[f32]; 3]) -> Result<Vec<Sample>, TouchError> {
    let count = x.len();
    if y.len() != count || time.len() != count {
        return Err(TouchError::Malformed(
            "samples without a position or a time",
        ));
    }
    if count > MOST_SAMPLES {
        return Err(TouchError::Malformed("too many samples"));
    }
    let samples: Vec<Sample> = (0..count)
        .map(|index| Sample {
            at: keyboard.point(x[index], y[index]),
            time: time[index],
        })
        .collect();
    if samples.iter().any(|sample| {
        !(sample.at.x.is_finite() && sample.at.y.is_finite() && sample.time.is_finite())
    }) {
        return Err(TouchError::Malformed("a sample that is nowhere"));
    }
    Ok(samples)
}

/// The layout and the key presses of a word. No press for a word that is not read: one with
/// another character than letters a-z, digits and apostrophes, or longer than any word.
pub fn taps(request: &ReadTaps) -> Result<(Keyboard, Vec<Tap>), TouchError> {
    presses(request, Some)
}

/// The same of its letters alone, with no press for the digits and the hyphens among them.
pub fn taps_of_letters(request: &ReadTaps) -> Result<(Keyboard, Vec<Tap>), TouchError> {
    presses(request, |letter| {
        Some(letter).filter(|&letter| !letter.is_ascii_digit() && letter != '-')
    })
}

/// The same with accented letters as presses of their plain keys.
pub fn taps_of_any_letters(request: &ReadTaps) -> Result<(Keyboard, Vec<Tap>), TouchError> {
    presses(request, plain_letter)
}

/// The key presses of a word, each character of it typed on the key `key_of` names, if any.
fn presses(
    request: &ReadTaps,
    key_of: fn(char) -> Option<char>,
) -> Result<(Keyboard, Vec<Tap>), TouchError> {
    let (keyboard, points) = points(request)?;
    let mut taps = Vec::with_capacity(points.len());
    for (letter, at) in request.typed.chars().zip(points) {
        let Some(letter) = key_of(letter) else {
            continue;
        };
        let unit = unit_of_letter(letter);
        match letter {
            '\'' | '\u{2019}' => continue,
            _ if unit.is_some() || letter.is_ascii_digit() => {}
            _ => return Ok((keyboard, Vec::new())),
        }
        taps.push(Tap { unit, at });
    }
    if taps.len() > MOST_TAPS {
        taps.clear();
    }
    Ok((keyboard, taps))
}

/// The layout, and for each character typed where the finger came down, if that is known.
pub fn points(request: &ReadTaps) -> Result<(Keyboard, Vec<Option<Point>>), TouchError> {
    let keyboard = if request.keys.is_empty() {
        Keyboard::of_a_phone()
    } else {
        keyboard(&request.keys)?
    };
    let count = request.typed.chars().count();
    if request.x.len() != count || request.y.len() != count {
        return Err(TouchError::Malformed("characters without a position"));
    }
    let points = request.x.iter().zip(&request.y);
    let points = points
        .map(|(&x, &y)| (x.is_finite() && y.is_finite()).then(|| keyboard.point(x, y)))
        .collect();
    Ok((keyboard, points))
}

/// The key presses of `letters` with nothing known of where they were.
pub fn untouched(letters: &str) -> ReadTaps {
    let nowhere = vec![f32::NAN; letters.chars().count()];
    ReadTaps {
        typed: letters.to_owned(),
        x: nowhere.clone(),
        y: nowhere,
        ..ReadTaps::default()
    }
}

/// The answer to a swipe.
pub fn swipe_readings(readings: Vec<Swiped>) -> SwipeReadings {
    SwipeReadings {
        readings: wire(readings),
        words: Vec::new(),
    }
}

/// The answer to what both thumbs drew: how many touches each word has, and what it may be.
pub fn swiped_words(words: impl Iterator<Item = (usize, Vec<Swiped>)>) -> SwipeReadings {
    let words = words.map(|(touches, readings)| SwipedWord {
        touches: touches as u32,
        readings: wire(readings),
    });
    SwipeReadings {
        readings: Vec::new(),
        words: words.collect(),
    }
}

/// What [`swipe_readings`] answered, sent back.
pub fn swiped(answer: &SwipeReadings) -> Vec<Swiped> {
    let words = answer.readings.iter().map(|word| Swiped {
        reading: Reading {
            text: word.text.clone(),
            probability: word.probability,
        },
        is_english: word.is_english,
    });
    words.collect()
}

/// The answer to key presses.
pub fn tap_readings(
    readings: Vec<Reading>,
    correction: Option<String>,
    is_word: bool,
) -> TapReadings {
    let readings = readings.into_iter().map(|reading| Swiped {
        reading,
        is_english: false,
    });
    TapReadings {
        readings: wire(readings),
        correction: correction.unwrap_or_default(),
        is_word,
    }
}

fn wire(readings: impl IntoIterator<Item = Swiped>) -> Vec<TouchReading> {
    let readings = readings.into_iter().map(|word| TouchReading {
        text: word.reading.text,
        probability: word.reading.probability,
        is_english: word.is_english,
    });
    readings.collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use protos::engine::ThumbTouch;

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
            matches!(swipe(&request), Err(TouchError::Malformed(_)))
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

    fn touch(is_right: bool, x: f32) -> ThumbTouch {
        ThumbTouch {
            is_right,
            x: vec![x; 2],
            y: vec![5.0; 2],
            time: vec![1.0, 1.1],
        }
    }

    fn both() -> ThumbTouches {
        ThumbTouches {
            left_keys: vec![key("q", 0.0), key("W", 10.0), key("-", 20.0)],
            right_keys: vec![key("o\u{0358}", 30.0)],
            touches: vec![touch(false, 5.0), touch(true, 35.0)],
            standing: 1,
            standing_text: "q".to_owned(),
        }
    }

    #[test]
    fn both_thumbs_are_read_on_the_scale_of_the_whole_keyboard() {
        let drawn = thumbs(&request(), &both()).unwrap();
        let units = |half: usize| drawn.halves[half].keys().map(|(unit, _)| unit);
        assert_eq!(units(0).collect::<Vec<_>>(), [16, 22]);
        assert_eq!(units(1).collect::<Vec<_>>(), [crate::keyboard::O_DOT]);
        let places: Vec<(usize, f32)> = drawn
            .touches
            .iter()
            .map(|touch| (touch.half, touch.samples[0].at.x))
            .collect();
        assert_eq!(places, [(0, 0.5), (1, 3.5)]);
        assert_eq!(drawn.standing, 1);
        let of_o_dot = drawn.halves[1].centre(crate::keyboard::O_DOT);
        assert_eq!(of_o_dot, drawn.keyboard.centre(crate::keyboard::O_DOT));
    }

    #[test]
    fn touches_that_make_no_sense_are_refused() {
        let refused = |change: fn(&mut ThumbTouches)| {
            let mut both = both();
            change(&mut both);
            matches!(thumbs(&request(), &both), Err(TouchError::Malformed(_)))
        };
        assert!(!refused(|_| ()));
        assert!(!refused(
            |both| both.touches = vec![touch(true, 5.0); MOST_TOUCHES]
        ));
        assert!(refused(
            |both| both.touches = vec![touch(true, 5.0); MOST_TOUCHES + 1]
        ));
        assert!(refused(|both| both.standing = 3));
        assert!(refused(|both| both.touches[1].time.clear()));
        assert!(refused(|both| both.touches[1].x[1] = f32::NAN));
        assert!(refused(|both| {
            let touch = &mut both.touches[0];
            for axis in [&mut touch.x, &mut touch.y, &mut touch.time] {
                axis.clear();
            }
        }));
    }

    #[test]
    fn words_of_both_languages_come_back_as_they_were_sent() {
        let word = |text: &str, probability, is_english| Swiped {
            reading: Reading {
                text: text.to_owned(),
                probability,
            },
            is_english,
        };
        let words = vec![word("tax", 0.5, true), word("tau", 0.25, false)];
        assert_eq!(swiped(&swipe_readings(words.clone())), words);
    }

    #[test]
    fn letters_nobody_saw_typed_were_hit_anywhere() {
        let (_, taps) = taps(&untouched("o\u{2019}no")).unwrap();
        assert_eq!(taps.len(), 3);
        assert!(taps.iter().all(|tap| tap.at.is_none()));
    }

    fn typed(text: &str) -> ReadTaps {
        let count = text.chars().count();
        ReadTaps {
            keys: request().keys,
            typed: text.to_owned(),
            x: vec![5.0; count],
            y: vec![f32::NAN; count],
            ..Default::default()
        }
    }

    #[test]
    fn a_word_is_read_by_its_letters_and_digits() {
        let (_, read) = taps(&ReadTaps {
            x: vec![5.0, 15.0, 0.0, f32::NAN],
            y: vec![5.0, 5.0, 0.0, f32::NAN],
            ..typed("qW\u{2019}3")
        })
        .unwrap();
        let units: Vec<Option<u8>> = read.iter().map(|tap| tap.unit).collect();
        assert_eq!(units, [Some(16), Some(22), None]);
        let at: Vec<Option<(f32, f32)>> = read
            .iter()
            .map(|tap| tap.at.map(|at| (at.x, at.y)))
            .collect();
        assert_eq!(at, [Some((0.5, 0.5)), Some((1.5, 0.5)), None]);
    }

    #[test]
    fn what_is_no_english_word_has_no_key_presses() {
        for text in ["well-known", "caf\u{e9}", "", &"q".repeat(MOST_TAPS + 1)] {
            assert!(taps(&typed(text)).unwrap().1.is_empty(), "{text}");
        }
        assert_eq!(
            taps(&typed(&"q".repeat(MOST_TAPS))).unwrap().1.len(),
            MOST_TAPS
        );
    }

    #[test]
    fn key_presses_that_make_no_sense_are_refused() {
        let refused = |change: fn(&mut ReadTaps)| {
            let mut request = typed("qw");
            change(&mut request);
            matches!(taps(&request), Err(TouchError::Malformed(_)))
        };
        assert!(refused(|request| request.keys = vec![key("-", 0.0)]));
        assert!(refused(|request| request.x.truncate(1)));
        assert!(refused(|request| request.y.clear()));
    }

    #[test]
    fn without_keys_the_letters_are_those_of_a_phone() {
        let (keyboard, read) = taps(&ReadTaps {
            keys: Vec::new(),
            ..typed("qw")
        })
        .unwrap();
        assert_eq!(keyboard.keys().count(), 26);
        assert_eq!(read.len(), 2);
    }
}
