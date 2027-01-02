//! The English words typing teaches, through `process_request`: what the user
//! has typed or chosen is read from then on like a listed word, and a change
//! another process makes to the file arrives with the next `PrepareTouch`.
//! Its own process: the touch and user-data handles are process-wide.
#![cfg(feature = "user-data")]

mod common;

use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use common::touch::{ask, config, files, readings, swipe, tapped, taps};
use common::{roundtrip, user_data, user_data_stores};
use protos::engine::{
    request, response, touch_request, touch_response, user_data_request, AppConfig, ErrorCode,
    LearnWord, OpenUserData, ReadTaps, ResetUserData, TouchRequest, UserDataJournal, WordFinish,
};
use userdata::{JournalMode, LearnedEnglishStore, LEARNED_ENGLISH_FILE};
use WordFinish::{Chosen, TakenBack, Typed, Written};

/// The reader and an empty store, one test at a time.
fn ready() -> MutexGuard<'static, ()> {
    static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());
    let turn = ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner);
    let opened = user_data(user_data_request::Method::Open(OpenUserData {
        directory: directory().display().to_string(),
        journal: UserDataJournal::Delete as i32,
        learns_english: true,
        ..OpenUserData::default()
    }));
    assert_eq!(opened.error, ErrorCode::Ok as i32);
    prepare();
    user_data(user_data_request::Method::Reset(ResetUserData {
        learned_english: true,
        ..ResetUserData::default()
    }));
    turn
}

fn directory() -> &'static std::path::Path {
    static DIRECTORY: OnceLock<tempfile::TempDir> = OnceLock::new();
    DIRECTORY
        .get_or_init(|| tempfile::tempdir().unwrap())
        .path()
}

fn prepare() {
    let answer = ask("english", 0, Some(touch_request::Method::Prepare(files())));
    assert_eq!(answer.error, ErrorCode::Ok as i32);
}

/// Waits for what the store's worker has in hand, and for the words as the file has them then.
fn settle() {
    let stores = user_data_stores();
    stores.learned_english.as_ref().unwrap().open_blocking();
}

fn learning(word: ReadTaps, finish: WordFinish) -> touch_request::Method {
    touch_request::Method::LearnWord(LearnWord {
        word: Some(word),
        finish: finish as i32,
        ..LearnWord::default()
    })
}

fn finish(word: &str, finish: WordFinish) {
    let answer = ask("english", 0, Some(learning(taps(word, 0.0), finish)));
    let Some(response::Payload::Touch(touch)) = answer.payload else {
        panic!("learning answered {answer:?}");
    };
    assert!(matches!(
        touch.result,
        Some(touch_response::Result::LearnWordResult(_))
    ));
    settle();
}

fn is_word(text: &str) -> bool {
    tapped(taps(text, 0.0)).is_word
}

#[test]
fn a_word_typed_twice_is_read_from_then_on_like_a_listed_one() {
    let _turn = ready();
    finish("kwame", Typed);
    assert!(!is_word("kwame"));
    assert_ne!(readings("english", 0, swipe("kwame"))[0].text, "kwame");

    finish("kwame", Typed);
    assert!(is_word("kwame"));
    assert_eq!(tapped(taps("kwam", 0.0)).readings[0].text, "kwame");
    assert_eq!(tapped(taps("kwsme", 0.0)).correction, "kwame");
    assert_eq!(readings("english", 0, swipe("kwame"))[0].text, "kwame");
}

#[test]
fn a_chosen_word_is_kept_at_once_and_no_longer_changed() {
    let _turn = ready();
    assert_eq!(tapped(taps("teh", 0.0)).correction, "the");
    finish("teh", Typed);
    finish("teh", Written);
    finish("teh", Typed);
    assert_eq!(tapped(taps("teh", 0.0)).correction, "the");

    finish("teh", Chosen);
    assert_eq!(tapped(taps("teh", 0.0)).correction, "");
}

#[test]
fn a_correction_taken_back_twice_is_no_longer_made() {
    let _turn = ready();
    finish("teh", TakenBack);
    assert_eq!(tapped(taps("teh", 0.0)).correction, "the");
    finish("teh", TakenBack);
    assert_eq!(tapped(taps("teh", 0.0)).correction, "");
}

#[test]
fn an_accented_word_is_learned_with_its_accent() {
    let _turn = ready();
    let word = ReadTaps {
        typed: "zo\u{eb}".to_owned(),
        ..taps("zoe", 0.0)
    };
    for _ in 0..2 {
        ask("english", 0, Some(learning(word.clone(), Typed)));
    }
    settle();
    assert_eq!(tapped(taps("zoe", 0.0)).correction, "zo\u{eb}");
    assert_eq!(readings("english", 0, swipe("zoe"))[0].text, "zo\u{eb}");
}

#[test]
fn nothing_is_learned_while_learning_is_paused_nor_from_what_no_word_is() {
    let _turn = ready();
    let paused = AppConfig {
        learning_paused: true,
        ..config("english")
    };
    let method = Some(learning(taps("kwame", 0.0), Chosen));
    let answer = roundtrip(paused, 0, request::Payload::Touch(TouchRequest { method }));
    assert_eq!(answer.error, ErrorCode::Ok as i32);
    finish("kwame4", Chosen);
    // Longer than any word.
    finish("kwamekwamekwamekwamekwame", Chosen);
    let stores = user_data_stores();
    let learned = stores.learned_english.as_ref().unwrap().words();
    assert!(learned.words.is_empty(), "{learned:?}");
}

#[test]
fn what_cannot_be_learned_from_is_refused() {
    let _turn = ready();
    let refused = ErrorCode::FailInvariant as i32;
    let error = |mode, method| ask(mode, 0, Some(method)).error;
    assert_eq!(error("tl", learning(taps("kwame", 0.0), Typed)), refused);
    let empty = touch_request::Method::LearnWord(LearnWord::default());
    assert_eq!(error("english", empty), refused);
    let nowhere = ReadTaps {
        x: Vec::new(),
        ..taps("kwame", 0.0)
    };
    assert_eq!(error("english", learning(nowhere, Typed)), refused);
}

/// The app forgets a word while the keyboard has the same file open.
#[test]
fn what_another_process_changes_arrives_with_the_next_preparation() {
    let _turn = ready();
    finish("kwame", Chosen);
    let path = directory().join(LEARNED_ENGLISH_FILE);
    let app = LearnedEnglishStore::new(path, JournalMode::Delete, 100, 100);
    app.open_blocking();
    app.delete_all().unwrap();
    assert!(is_word("kwame"));

    prepare();
    let deadline = Instant::now() + Duration::from_secs(10);
    while is_word("kwame") {
        assert!(Instant::now() < deadline, "the word is still read");
        std::thread::yield_now();
    }
}
