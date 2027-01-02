//! Requests to the touch reader, over the shipped network and a few English
//! words of these tests' own.

use std::sync::OnceLock;

use protos::engine::{
    request, response, touch_request, touch_response, AppConfig, LetterKey, PrepareTouch,
    ReadSwipe, ReadTaps, Response, TapReadings, TouchReading, TouchRequest,
};

use super::{roundtrip, tl_config};

pub const NOW_MS: i64 = 1_800_000_000_000;
const WORDS: &str =
    "he\t5000\nhello\t900\nhero\t300\nto\t9000\ntoo\t2000\ntomorrow\t400\nthe\t9000\n\
    don't\t700\ndint\t2\n";

pub fn config(mode: &str) -> AppConfig {
    AppConfig {
        input_mode: mode.to_owned(),
        ..tl_config(true)
    }
}

pub fn ask(mode: &str, generation: u64, method: Option<touch_request::Method>) -> Response {
    roundtrip(
        config(mode),
        generation,
        request::Payload::Touch(TouchRequest { method }),
    )
}

/// The data files of these tests: the shipped network, a handful of English
/// words, and one pair, `way too` (`touch::english` for the format).
pub fn files() -> PrepareTouch {
    static FOLDER: OnceLock<tempfile::TempDir> = OnceLock::new();
    let folder = FOLDER.get_or_init(|| {
        let folder = tempfile::tempdir().unwrap();
        let hash = b"way too".iter().fold(0x811C_9DC5u32, |hash, &byte| {
            (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193)
        });
        let mut pairs = b"TKBG".to_vec();
        for number in [1, 1, hash] {
            pairs.extend(number.to_le_bytes());
        }
        pairs.extend(6_000i16.to_le_bytes());
        std::fs::write(folder.path().join("words"), WORDS).unwrap();
        std::fs::write(folder.path().join("pairs"), pairs).unwrap();
        folder
    });
    let path = |name: &str| folder.path().join(name).display().to_string();
    PrepareTouch {
        network_path: concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../ios/Sources/TaigiKeyboard/Input/SwipeTyping/swipe_network.kvsw"
        )
        .to_owned(),
        english_words_path: path("words"),
        english_bigrams_path: path("pairs"),
    }
}

/// A swipe along `letters` on a phone's QWERTY, slower at each of them.
pub fn swipe(letters: &str) -> ReadSwipe {
    let mut keys = Vec::new();
    for (row, (text, inset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
        .into_iter()
        .enumerate()
    {
        for (column, letter) in text.chars().enumerate() {
            keys.push(LetterKey {
                text: letter.to_string(),
                x: (column as f32 + inset) * 39.0,
                y: row as f32 * 54.0,
                width: 39.0,
                height: 54.0,
            });
        }
    }
    let centre = |letter: char| {
        let key = keys
            .iter()
            .find(|key| key.text == letter.to_string())
            .unwrap();
        (key.x + key.width / 2.0, key.y + key.height / 2.0)
    };
    let stops: Vec<_> = letters.chars().map(centre).collect();
    let (mut x, mut y, mut time, mut start) = (Vec::new(), Vec::new(), Vec::new(), 50.0);
    for pair in stops.windows(2) {
        let way = (pair[1].0 - pair[0].0, pair[1].1 - pair[0].1);
        let duration = 0.09 + 0.022 * way.0.hypot(way.1) / 39.0;
        for step in 0..=12 {
            let share = step as f32 / 12.0;
            let along =
                share - 0.55 * (std::f32::consts::TAU * share).sin() / std::f32::consts::TAU;
            x.push(pair[0].0 + along * way.0);
            y.push(pair[0].1 + along * way.1);
            time.push(start + duration * share);
        }
        start += duration;
    }
    ReadSwipe {
        keys,
        x,
        y,
        time,
        limit: 5,
        now_ms: NOW_MS,
        ..ReadSwipe::default()
    }
}

pub fn readings(mode: &str, generation: u64, swipe: ReadSwipe) -> Vec<TouchReading> {
    let answer = ask(
        mode,
        generation,
        Some(touch_request::Method::ReadSwipe(swipe)),
    );
    match answer.payload {
        Some(response::Payload::Touch(touch)) => match touch.result {
            Some(touch_response::Result::SwipeReadings(found)) => found.readings,
            other => panic!("the swipe answered {other:?}"),
        },
        other => panic!("the swipe answered {other:?}"),
    }
}

/// `typed`, each letter hit `aside` key widths from the middle of its key.
pub fn taps(typed: &str, aside: f32) -> ReadTaps {
    let keys = swipe("to").keys;
    let (x, y) = typed
        .chars()
        .map(|letter| {
            let key = keys.iter().find(|key| key.text == letter.to_string());
            key.map_or((f32::NAN, f32::NAN), |key| {
                (key.x + (0.5 + aside) * key.width, key.y + key.height / 2.0)
            })
        })
        .unzip();
    ReadTaps {
        keys,
        typed: typed.to_owned(),
        x,
        y,
        limit: 3,
        ..ReadTaps::default()
    }
}

pub fn tapped(request: ReadTaps) -> TapReadings {
    let answer = ask("english", 0, Some(touch_request::Method::ReadTaps(request)));
    match answer.payload {
        Some(response::Payload::Touch(touch)) => match touch.result {
            Some(touch_response::Result::TapReadings(found)) => found,
            other => panic!("the keys answered {other:?}"),
        },
        other => panic!("the keys answered {other:?}"),
    }
}
