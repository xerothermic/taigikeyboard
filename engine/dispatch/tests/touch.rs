//! Typing by touch through `process_request`, against the shipped dictionary
//! and network: the word before decides between words that look alike, whether
//! it comes from the document (English), the pending text or the last commit.

mod common;

use std::sync::{Mutex, OnceLock, PoisonError};

use common::touch::{
    ask, config, files, readings, swipe, tapped, taps, thumbs, words, Half, NOW_MS,
};
use common::{composing, production_lexicon_ready, roundtrip};
use protos::engine::{
    composing_request, next_word_request, request, touch_request, DecisionInput, ErrorCode,
    NextWordRequest, ReadSwipe, ReadTaps, Reset, ResetAll, SetOwnWords, Start, TouchReading,
    WordSelected,
};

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

/// Each word by how many touches drew it and its first reading; letters tapped have none.
fn drawn(mode: &str, generation: u64, request: ReadSwipe) -> Vec<(u32, String)> {
    let first = |readings: &[TouchReading]| {
        let first = readings.first();
        first.map_or_else(String::new, |reading| reading.text.clone())
    };
    words(mode, generation, request)
        .iter()
        .map(|word| (word.touches, first(&word.readings)))
        .collect()
}

#[test]
fn both_thumbs_write_one_word() {
    if !ready() {
        return;
    }
    let dont = thumbs(&[(Half::Left, 0.0, "dt"), (Half::Right, 0.05, "on")]);
    let found = words("english", 0, dont.clone());
    assert_eq!((found.len(), found[0].touches), (1, 2));
    let texts: Vec<&str> = found[0]
        .readings
        .iter()
        .map(|word| &word.text[..])
        .collect();
    assert_eq!(
        texts,
        ["don't", "dint"],
        "the next best is shown however unlikely"
    );
    assert!(readings("english", 0, dont.clone()).is_empty());
    let to = ReadSwipe {
        taken_back: vec!["to".to_owned()],
        limit: 1,
        ..thumbs(&[(Half::Left, 0.0, "to")])
    };
    assert_eq!(drawn("english", 0, to), [(1, "too".to_owned())]);

    let hero = [
        (Half::Right, 0.0, "h"),
        (Half::Left, 0.06, "er"),
        (Half::Right, 0.2, "o"),
    ];
    assert_eq!(drawn("english", 0, thumbs(&hero)), [(3, "hero".to_owned())]);
    for (mode, left, right, word) in [
        ("tl", (0.0, "tsa"), (0.14, "ih"), "tsiah"),
        ("poj", (0.0, "ca"), (0.03, "hih"), "chiah"),
    ] {
        let strokes = [
            (Half::Left, left.0, left.1),
            (Half::Right, right.0, right.1),
        ];
        let found = drawn(mode, 9_300, thumbs(&strokes));
        assert_eq!(found, [(2, word.to_owned())]);
    }
}

#[test]
fn a_word_of_both_thumbs_follows_what_stands_before_it() {
    if !ready() {
        return;
    }
    let after = |previous: &str, standing: u32, text: &str, touches: &[(Half, f32, &str)]| {
        let mut request = thumbs(touches);
        request.previous_word = previous.to_owned();
        let thumbs = request.thumbs.as_mut().unwrap();
        (thumbs.standing, thumbs.standing_text) = (standing, text.to_owned());
        drawn("english", 0, request).pop().unwrap()
    };
    // `to` after nothing and `too` after `way`, whether that is drawn with it or not.
    let to = [(Half::Left, 0.0, "to")];
    assert_eq!(after("", 0, "", &to), (1, "to".to_owned()));
    assert_eq!(after("way", 0, "", &to), (1, "too".to_owned()));
    let two = [(Half::Left, 0.0, "the"), (Half::Left, 0.9, "to")];
    assert_eq!(after("way", 1, "the", &two), (1, "to".to_owned()));
    assert_eq!(after("", 1, "way", &two), (1, "too".to_owned()));
}

/// As `a_taigi_swipe_knows_the_pending_word`, the right thumb's part of `png` read as `pin` already.
#[test]
fn a_taigi_word_of_both_thumbs_follows_what_is_before_the_letters_it_replaces() {
    if !ready() {
        return;
    }
    let _alone = COMPOSITION.lock().unwrap_or_else(PoisonError::into_inner);
    let after = |generation: u64, pending: &str| {
        let text = format!("{pending}pin");
        for method in [
            composing_request::Method::Reset(Reset::default()),
            composing_request::Method::Start(Start { text }),
        ] {
            composing(config("tl"), generation, method, None);
        }
        let mut png = thumbs(&[(Half::Right, 0.0, "pn"), (Half::Left, 0.3, "g")]);
        let thumbs = png.thumbs.as_mut().unwrap();
        (thumbs.standing, thumbs.standing_text) = (1, "pin".to_owned());
        let found = words("tl", generation, png);
        assert_eq!(found[0].touches, 2, "{found:?}");
        probability(&found[0].readings, "png")
    };
    let (alone, eaten) = (after(9_301, ""), after(9_302, "tsiah "));
    assert!(eaten > alone, "{eaten} {alone}");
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
