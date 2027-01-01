//! A pick of a swiped word's other reading through the whole engine (§69,
//! `CommitContinuous.pending_raw`): it counts and teaches what any pick does,
//! and a string typing could not have made fails the request and changes
//! nothing. Its own process: the user-data handle is process-wide.
#![cfg(feature = "user-data")]

mod common;

use common::{open_user_data, production_lexicon_ready, tl_config, user_data_stores};

use protos::engine::{
    composing_request, request, CandidateMessage, CommitContinuous, CommitOutcome, CommitScript,
    ComposingRequest, ComposingResponse, ErrorCode, FetchAtPos, ReplacePending, Response, Start,
};

const GENERATION: u64 = 3;
const OTHER_READING: &str = "tauki";

fn composing(method: composing_request::Method) -> ComposingResponse {
    common::composing(tl_config(true), GENERATION, method, None)
}

fn answered(method: composing_request::Method) -> Response {
    common::roundtrip(
        tl_config(true),
        GENERATION,
        request::Payload::Composing(ComposingRequest {
            method: Some(method),
            ..ComposingRequest::default()
        }),
    )
}

/// The open composition's tail, and its list with [`OTHER_READING`]'s.
fn listed() -> (String, Vec<CandidateMessage>) {
    let response = composing(composing_request::Method::FetchAtPos(FetchAtPos {
        alternative_raws: vec![OTHER_READING.to_owned()],
        ..FetchAtPos::default()
    }));
    (
        response.preedit.expect("preedit").raw_input,
        response.continuous.expect("candidates").candidates,
    )
}

/// The pick of the row of `hanji` that reads the buffer `index`.
fn pick_of(hanji: &str, index: u32, pending_raw: Option<&str>) -> composing_request::Method {
    let (_, rows) = listed();
    let row = rows
        .iter()
        .find(|row| row.hanji.as_deref() == Some(hanji) && row.buffer_index == index)
        .unwrap_or_else(|| panic!("{hanji} in {rows:?}"));
    composing_request::Method::CommitContinuous(CommitContinuous {
        canonical_text: row.display_text.clone(),
        association_tl: row.canonical_tl.clone(),
        hanji: row.hanji.clone(),
        consumed_bytes: row.consumed_span_end,
        syllable_count: row.syllable_count,
        script: CommitScript::Lead as i32,
        roman: row.roman.clone(),
        pending_raw: pending_raw.map(str::to_owned),
    })
}

fn outcome(response: &ComposingResponse) -> CommitOutcome {
    response.commit.as_ref().expect("a commit").outcome()
}

// trace: 投機 `tâu-ki` is the dictionary's word for `tauki`. 安 `an` is picked
// first, with the space that ends it, so the two picks teach 安投機.
#[test]
fn a_pick_of_another_reading_counts_and_teaches() {
    if !production_lexicon_ready() {
        return;
    }
    let directory = tempfile::tempdir().unwrap();
    open_user_data(directory.path());
    composing(composing_request::Method::Start(Start {
        text: "an taigi".to_owned(),
    }));
    let nailed = composing(pick_of("安", 0, None));
    assert_eq!(outcome(&nailed), CommitOutcome::Nailed);

    for refused in [
        composing_request::Method::ReplacePending(ReplacePending {
            raw: "投機".to_owned(),
        }),
        pick_of("投機", 1, Some("投機")),
    ] {
        let response = answered(refused);
        assert_eq!(response.error, ErrorCode::FailInvariant as i32);
        assert!(response.payload.is_none());
        assert_eq!(listed().0, "taigi");
    }

    let finalized = composing(pick_of("投機", 1, Some(OTHER_READING)));
    assert_eq!(outcome(&finalized), CommitOutcome::Finalized);
    let stores = user_data_stores();
    let counted: Vec<(String, String, i64, i64)> = stores
        .frequency
        .all_rows()
        .expect("frequency rows")
        .into_iter()
        .map(|row| (row.word, row.tl, row.count, row.abbrev_count))
        .collect();
    let once = |word: &str, tl: &str| (word.to_owned(), tl.to_owned(), 1, 0);
    assert_eq!(counted.len(), 2, "{counted:?}");
    assert!(counted.contains(&once("安", "an")), "{counted:?}");
    assert!(counted.contains(&once("投機", "tâu-ki")), "{counted:?}");
    let learned = stores.learned_phrases.all_rows().expect("learned phrases");
    assert!(
        learned.iter().any(|phrase| phrase.hanji == "安投機"),
        "{learned:?}"
    );
}
