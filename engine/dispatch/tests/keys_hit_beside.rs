//! Keys hit beside the ones meant, through the whole engine (§71,
//! `FetchAtPos.pending_word`): the list of the letters as typed stays what it
//! is unless another spelling is far likelier, and then that one's comes first
//! and is picked with the string the answer names.

mod common;

use std::sync::{Mutex, MutexGuard, PoisonError};

use common::keys::{list, listed, pick, prepare, pressed, write};
use common::production_lexicon_ready;
use protos::engine::{
    pending_word, CandidateMessage, CommitOutcome, ComposingResponse, ErrorCode, FetchAtPos,
    PendingWord,
};

/// `r` hit almost on the line between it and `t`.
const NEAR_T: &[(usize, f32)] = &[(0, 0.45)];

/// Waits for the other tests, whose composition is the same. Without the
/// dictionary there is nothing to test.
fn ready() -> Option<MutexGuard<'static, ()>> {
    static COMPOSITION: Mutex<bool> = Mutex::new(false);
    static TURN: Mutex<()> = Mutex::new(());
    let turn = TURN.lock().unwrap_or_else(PoisonError::into_inner);
    if !production_lexicon_ready() {
        return None;
    }
    let mut is_prepared = COMPOSITION.lock().unwrap();
    if !*is_prepared {
        // A fetch does not wait for the words: until they are there, the
        // letters stand as they are.
        write("raigi");
        assert_eq!(asked(Some(pressed("raigi", NEAR_T))), asked(None));
        assert_eq!(prepare().error, ErrorCode::Ok as i32);
        *is_prepared = true;
    }
    Some(turn)
}

fn asked(pending_word: Option<PendingWord>) -> ComposingResponse {
    list(FetchAtPos {
        pending_word,
        ..FetchAtPos::default()
    })
    .0
}

// INVARIANT_KEYS_HIT_BESIDE (§71): 台語 `tâi-gí` is meant, and leads.
#[test]
fn a_far_likelier_spelling_takes_the_place_of_the_letters() {
    let Some(_turn) = ready() else { return };
    let list = listed("raigi", NEAR_T);
    assert_eq!(list.alternative_raws[0], "taigi");
    let first = &list.candidates[0];
    assert_eq!(
        (first.hanji.as_deref(), &*first.canonical_tl),
        (Some("台語"), "tâi-gí")
    );
    assert_eq!((first.buffer_index, first.consumed_span_end), (1, 5));

    let picked = pick(first, Some(list.alternative_raws[0].clone()));
    let commit = picked.commit.expect("a commit");
    assert_eq!(commit.outcome(), CommitOutcome::Finalized);
    assert_eq!(commit.document_text, "台語");
}

// The rows of a request's own alternatives keep their numbers, and the letters
// as typed stay what is written: in the preedit, and first in the list where
// they are shown there (§34).
#[test]
fn what_was_typed_keeps_its_place() {
    let Some(_turn) = ready() else { return };
    write("raigi");
    let (response, list) = list(FetchAtPos {
        alternative_raws: vec!["tauki".to_owned()],
        pending_word: Some(pressed("raigi", NEAR_T)),
        ..FetchAtPos::default()
    });
    assert_eq!(response.preedit.expect("preedit").raw_input, "raigi");
    assert_eq!(list.alternative_raws[..2], ["tauki", "taigi"]);
    let row = |index: usize| {
        let row = &list.candidates[index];
        (row.buffer_index, row.display_text.as_str())
    };
    assert_eq!(row(0), (0, "raigi"));
    assert_eq!(row(1), (2, "台語"));
    let other = list.candidates.iter().find(|row| row.buffer_index == 1);
    assert_eq!(other.expect("a row").canonical_tl, "tâu-ki");
}

// trace: 講 is `kóng`. `john` has no candidate, and is not 150 times as likely
// to have been meant as that with its `h` hit a third of a key to the left.
#[test]
fn letters_without_a_candidate_lead_where_others_are_only_offered() {
    let Some(_turn) = ready() else { return };
    write("john");
    let plain = asked(None).continuous.expect("a list").candidates;
    let shown_first = plain.first().map(|row| &*row.display_text);
    assert_eq!((plain.len(), shown_first), (1, Some("john")));

    let list = listed("john", &[(2, -0.3)]);
    let row = |index: usize| {
        let row = &list.candidates[index];
        (row.buffer_index, row.hanji.as_deref(), &*row.display_text)
    };
    assert_eq!(row(0), (0, None, "john"));
    assert_eq!(row(1), (1, Some("講"), "講"));
    let picked = pick(&list.candidates[0], None);
    assert_eq!(picked.commit.expect("a commit").document_text, "john");
}

// trace: 台語 is `taigi`; `gua tsiah` is 我食, `kau3`, `tai5-gi2` and the
// abbreviation `tk` (§46) are Taigi as well. `taik` goes on to `tâi-kok`.
#[test]
fn letters_whose_keys_were_hit_in_the_middle_lead() {
    let Some(_turn) = ready() else { return };
    for typed in [
        "taigi",
        "guatsiah",
        "kau3",
        "tai5-gi2",
        "tk",
        "taik",
        "Taigi",
        "gua tsiah",
    ] {
        write(typed);
        let plain = asked(None).continuous.expect("a list").candidates;
        let list = asked(Some(pressed(typed, &[]))).continuous.expect("a list");
        assert_eq!(list.candidates[..2], plain[..2], "{typed}");
    }
}

#[test]
fn nothing_changes_where_nothing_is_to_be_put_right() {
    let Some(_turn) = ready() else { return };
    write("raigi");
    let plain = asked(None);
    assert!(plain
        .continuous
        .as_ref()
        .unwrap()
        .alternative_raws
        .is_empty());
    let not_asked_to = PendingWord {
        corrects_taigi: false,
        ..pressed("raigi", NEAR_T)
    };
    assert_eq!(asked(Some(not_asked_to)), plain);
    let of_another_text = pressed("raigu", NEAR_T);
    assert_eq!(asked(Some(of_another_text)), plain);
    assert_eq!(
        asked(Some(PendingWord {
            corrects_taigi: true,
            ..PendingWord::default()
        })),
        plain
    );
}

// A digit and a hyphen stay, and the spaces around the letters are not theirs.
#[test]
fn what_is_no_letter_stays() {
    let Some(_turn) = ready() else { return };
    let list = listed("rai5-gi2", NEAR_T);
    assert_eq!(list.alternative_raws[0], "tai5-gi2");
    assert_eq!(list.candidates[0].canonical_tl, "tâi-gí");

    write("raigi ");
    let list = asked(Some(pressed("raigi", NEAR_T)))
        .continuous
        .expect("a list");
    assert_eq!(list.alternative_raws[0], "taigi ");
}

// trace: `kap` is 佮, and the first letters of 枝仔冰 `ki-á-ping` (§46).
#[test]
fn a_spelling_that_stands_in_abbreviates_nothing() {
    let Some(_turn) = ready() else { return };
    let abbreviates = |row: &CandidateMessage| row.canonical_tl == "ki-á-ping";
    let typed = listed("kap", &[]);
    assert!(typed.candidates.iter().any(abbreviates));
    let list = listed("jap", &[(0, 0.45)]);
    assert_eq!(list.alternative_raws[0], "kap");
    assert_eq!(list.candidates[0].buffer_index, 1);
    assert!(!list.candidates.iter().any(abbreviates));
}

// 我 `guá` is the same in both spellings: what is behind it stays as typed, and
// with it its key presses.
#[test]
fn a_pick_of_the_front_leaves_the_rest_as_typed() {
    let Some(_turn) = ready() else { return };
    let list = listed("guaraigi", &[(3, 0.45)]);
    assert_eq!(list.alternative_raws[0], "guataigi");
    assert_eq!(list.candidates[0].buffer_index, 1);
    let front = list
        .candidates
        .iter()
        .find(|row| row.hanji.as_deref() == Some("我") && row.consumed_span_end == 3)
        .expect("我");
    assert_eq!(front.buffer_index, 0);
    let left = pick(front, None).preedit.expect("preedit").raw_input;
    assert_eq!(left, "raigi");
}

// Words of the dictionary that others are far more common than.
#[test]
fn keys_hit_in_their_middle_change_nothing() {
    let Some(_turn) = ready() else { return };
    for typed in ["siauluan", "soookang", "sainnsainn", "guasushi", "tv"] {
        write(typed);
        let careful = asked(Some(pressed(typed, &[])));
        assert_eq!(careful, asked(None), "{typed}");
    }
}

// `i` tapped, then `tshiau` swiped and the tone key 8: no word, but `tsiah8`,
// the other reading of the swipe, is 食 (§68).
#[test]
fn another_reading_of_a_swipe_still_leads() {
    let Some(_turn) = ready() else { return };
    let typed = "i tshiau8";
    let first = |pending_word| {
        write(typed);
        let (_, list) = list(FetchAtPos {
            literal_roman_candidate_disabled: true,
            alternative_raws: vec!["i tsiah8".to_owned()],
            pending_word,
            ..FetchAtPos::default()
        });
        list.candidates[0].clone()
    };
    let mut word = pressed(typed, &[(0, 0.4)]);
    let Some(pending_word::Origin::Typed(taps)) = &mut word.origin else {
        unreachable!("a word that was typed")
    };
    taps.x[1..].fill(f32::NAN);
    taps.y[1..].fill(f32::NAN);
    assert_eq!(first(Some(word)).display_text, first(None).display_text);
}
