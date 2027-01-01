//! Typing by touch through `process_request`, against the shipped dictionary
//! and network: the word before decides between words that look alike, whether
//! it comes from the document (English), the pending text or the last commit.

mod common;

use std::sync::{Mutex, OnceLock, PoisonError};

use common::{composing, production_lexicon_ready, roundtrip, tl_config};
use protos::engine::{
    composing_request, next_word_request, request, response, touch_request, touch_response,
    AppConfig, DecisionInput, ErrorCode, LetterKey, NextWordRequest, PrepareTouch, ReadSwipe,
    ReadTaps, Reset, ResetAll, SetOwnWords, Start, TapReadings, TouchReading, TouchRequest,
    WordSelected,
};

const NOW_MS: i64 = 1_800_000_000_000;
const WORDS: &str =
    "he\t5000\nhello\t900\nhero\t300\nto\t9000\ntoo\t2000\ntomorrow\t400\nthe\t9000\n\
    don't\t700\ndint\t2\n";

fn config(mode: &str) -> AppConfig {
    AppConfig {
        input_mode: mode.to_owned(),
        ..tl_config(true)
    }
}

fn ask(
    mode: &str,
    generation: u64,
    method: Option<touch_request::Method>,
) -> protos::engine::Response {
    roundtrip(
        config(mode),
        generation,
        request::Payload::Touch(TouchRequest { method }),
    )
}

/// The data files of these tests: the shipped network, a handful of English
/// words, and one pair, `way too` (`touch::english` for the format).
fn files() -> PrepareTouch {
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

/// Prepares every mode once; the first caller also sees that no swipe is read
/// before that.
fn ready() -> bool {
    static READY: OnceLock<bool> = OnceLock::new();
    *READY.get_or_init(|| {
        if !production_lexicon_ready() {
            return false;
        }
        let early = ask(
            "english",
            0,
            Some(touch_request::Method::ReadSwipe(swipe("to"))),
        );
        assert_eq!(early.error, ErrorCode::FailInvariant as i32);
        for mode in ["english", "tl", "poj"] {
            let answer = ask(mode, 0, Some(touch_request::Method::Prepare(files())));
            assert_eq!(answer.error, ErrorCode::Ok as i32, "{mode}");
        }
        true
    })
}

/// A swipe along `letters` on a phone's QWERTY, slower at each of them.
fn swipe(letters: &str) -> ReadSwipe {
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

fn readings(mode: &str, generation: u64, swipe: ReadSwipe) -> Vec<TouchReading> {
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
fn taps(typed: &str, aside: f32) -> ReadTaps {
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

fn tapped(request: ReadTaps) -> TapReadings {
    let answer = ask("english", 0, Some(touch_request::Method::ReadTaps(request)));
    match answer.payload {
        Some(response::Payload::Touch(touch)) => match touch.result {
            Some(touch_response::Result::TapReadings(found)) => found,
            other => panic!("the keys answered {other:?}"),
        },
        other => panic!("the keys answered {other:?}"),
    }
}

fn probability(readings: &[TouchReading], text: &str) -> f32 {
    let of_text = readings.iter().find(|reading| reading.text == text);
    of_text.map_or(0.0, |reading| reading.probability)
}

#[test]
fn an_english_swipe_writes_a_word_of_the_list() {
    if !ready() {
        return;
    }
    for (letters, word) in [("helo", "hello"), ("dont", "don't"), ("the", "the")] {
        let found = readings("english", 0, swipe(letters));
        assert_eq!(found[0].text, word, "{found:?}");
        assert!(found[0].probability > 0.5, "{found:?}");
    }
}

#[test]
fn the_word_before_and_what_was_taken_back_change_the_order() {
    if !ready() {
        return;
    }
    let first = |change: fn(&mut ReadSwipe)| {
        let mut request = swipe("to");
        change(&mut request);
        readings("english", 0, request)[0].text.clone()
    };
    assert_eq!(first(|_| ()), "to");
    assert_eq!(first(|swipe| swipe.previous_word = "way".to_owned()), "too");
    assert_eq!(
        first(|swipe| swipe.taken_back = vec!["to".to_owned()]),
        "too"
    );
}

/// 拍 (`phah`) is offered when the finger seemed to write 百 (`pah`).
#[test]
fn a_taigi_word_comes_with_its_twin_that_has_an_h_more() {
    if !ready() {
        return;
    }
    for mode in ["tl", "poj"] {
        let found = readings(mode, 9_000, swipe("pah"));
        assert_eq!(found[0].text, "pah", "{found:?}");
        assert!(probability(&found, "phah") > 0.0, "{found:?}");
        assert!(found.len() <= 5);
    }
}

#[test]
fn no_more_readings_come_than_asked_for() {
    if !ready() {
        return;
    }
    let request = ReadSwipe {
        limit: 2,
        ..swipe("to")
    };
    assert_eq!(readings("tl", 9_000, request).len(), 2);
}

#[test]
fn tapped_keys_are_read_with_where_they_were_hit_and_the_word_before() {
    if !ready() {
        return;
    }
    // On the edge towards the next key: `r` for `e`, `u` for `o`.
    let missed = |typed: &str| tapped(taps(typed, -0.4)).correction;
    assert_eq!(missed("thr"), "the");
    assert_eq!(tapped(taps("dont", 0.0)).correction, "don't");
    assert_eq!(tapped(taps("hero", 0.0)).correction, "");
    let after = |previous: &str| {
        let request = ReadTaps {
            previous_word: previous.to_owned(),
            is_finished: true,
            ..taps("tok", 0.0)
        };
        probability(&tapped(request).readings, "too")
    };
    assert!(after("way") > 0.9 && after("") < 0.5);
}

#[test]
fn an_unfinished_word_is_answered_with_what_it_may_become() {
    if !ready() {
        return;
    }
    let begun = tapped(taps("he", 0.0));
    assert!(begun.readings.len() <= 3);
    assert!(probability(&begun.readings, "hello") > 0.05, "{begun:?}");
    assert_eq!(begun.correction, "");
    assert!(begun.is_word && !tapped(taps("hel", 0.0)).is_word);
    let finished = ReadTaps {
        is_finished: true,
        ..taps("he", 0.0)
    };
    assert!(probability(&tapped(finished).readings, "hello") < 0.01);
}

#[test]
fn a_space_finishes_a_word_only_where_it_may() {
    if !ready() {
        return;
    }
    let correction = |typed: &str, may_finish| {
        let request = ReadTaps {
            may_finish,
            ..taps(typed, 0.0)
        };
        tapped(request).correction
    };
    assert_eq!(correction("tomor", true), "tomorrow");
    assert_eq!(correction("tomor", false), "");
    // A word stays as it is, and a slip is mended either way.
    for may_finish in [true, false] {
        assert_eq!(correction("he", may_finish), "");
        assert_eq!(correction("dont", may_finish), "don't");
    }
}

/// The names of these contacts are in no list.
#[test]
fn the_users_own_words_are_read_like_any_other() {
    if !ready() {
        return;
    }
    let own = |words: &[&str]| {
        let words = words.iter().map(|word| (*word).to_owned()).collect();
        let method = touch_request::Method::SetOwnWords(SetOwnWords { words });
        assert_eq!(ask("english", 0, Some(method)).error, ErrorCode::Ok as i32);
    };
    own(&["Ragland Hebert"]);
    assert_eq!(tapped(taps("raglamd", 0.0)).correction, "Ragland");
    assert_eq!(readings("english", 0, swipe("hebert"))[0].text, "Hebert");
    own(&[]);
    assert_eq!(tapped(taps("raglamd", 0.0)).correction, "");
}

/// One composition and one next-word state serve the whole process.
static COMPOSITION: Mutex<()> = Mutex::new(());

/// 食 + 飯: `png` gains from a pending `tsiah`, not from a `tsiah-` it would
/// make one word with.
#[test]
fn a_taigi_swipe_knows_the_pending_word() {
    if !ready() {
        return;
    }
    let _alone = COMPOSITION.lock().unwrap_or_else(PoisonError::into_inner);
    let after = |generation: u64, pending: &str| {
        for method in [
            composing_request::Method::Reset(Reset::default()),
            composing_request::Method::Start(Start {
                text: pending.to_owned(),
            }),
        ] {
            composing(config("tl"), generation, method, None);
        }
        probability(&readings("tl", generation, swipe("png")), "png")
    };
    let alone = probability(&readings("tl", 9_100, swipe("png")), "png");
    let (eaten, hyphen) = (after(9_101, "tsiah"), after(9_102, "tsiah-"));
    assert!(eaten > alone, "{eaten} {alone}");
    assert_eq!(hyphen, alone);
    assert_eq!(after(9_103, "tsiah8"), eaten, "a tone changes nothing");
    assert_eq!(after(9_104, "guatsiah"), eaten, "the last word of a run");
}

#[test]
fn a_taigi_swipe_knows_the_last_committed_word() {
    if !ready() {
        return;
    }
    let _alone = COMPOSITION.lock().unwrap_or_else(PoisonError::into_inner);
    let reset = composing_request::Method::Reset(Reset::default());
    composing(config("tl"), 9_200, reset, None);
    let nextword = |method| {
        let payload = request::Payload::Nextword(NextWordRequest {
            method: Some(method),
        });
        assert_eq!(
            roundtrip(config("tl"), 0, payload).error,
            ErrorCode::Ok as i32
        );
    };
    let png = |now_ms: i64| {
        let request = ReadSwipe {
            now_ms,
            ..swipe("png")
        };
        probability(&readings("tl", 9_200, request), "png")
    };
    let input = Some(DecisionInput { now_ms: NOW_MS });
    nextword(next_word_request::Method::ResetAll(ResetAll { input }));
    let alone = png(NOW_MS);
    nextword(next_word_request::Method::WordSelected(WordSelected {
        text: "食".to_owned(),
        roman: "tsia\u{30d}h".to_owned(),
        input,
        ..WordSelected::default()
    }));
    assert!(png(NOW_MS + 1_000) > alone);
    assert_eq!(png(NOW_MS + 60_000), alone, "forgotten after a pause");
    nextword(next_word_request::Method::ResetAll(ResetAll { input }));
}

#[test]
fn what_has_no_swipes_is_refused() {
    if !ready() {
        return;
    }
    let error = |mode: &str, method| ask(mode, 0, method).error;
    let read = |request| Some(touch_request::Method::ReadSwipe(request));
    let refused = ErrorCode::FailInvariant as i32;
    assert_eq!(error("tps", read(swipe("to"))), refused);
    assert_eq!(error("tl", None), refused);
    assert_eq!(error("tl", read(ReadSwipe::default())), refused);
    let read = |request| Some(touch_request::Method::ReadTaps(request));
    assert_eq!(error("tl", read(taps("to", 0.0))), refused);
    let nowhere = ReadTaps {
        x: Vec::new(),
        ..taps("to", 0.0)
    };
    assert_eq!(error("english", read(nowhere)), refused);
    assert_eq!(
        error("tps", Some(touch_request::Method::Prepare(files()))),
        refused
    );
}
