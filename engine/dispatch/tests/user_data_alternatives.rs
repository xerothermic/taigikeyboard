//! The user's data on the other readings of a swiped word (§68): with the
//! stores open, one `FetchAtPos` ranks every reading with the picks, the
//! custom words and the learned phrases filed under it. Its own process: the
//! user-data handle is process-wide.
#![cfg(feature = "user-data")]

mod common;

use common::{open_user_data, production_lexicon_ready, tl_config};

use protos::engine::{composing_request, CandidateMessage, FetchAtPos, Start};
use userdata::{CustomDictionaryRow, JournalMode, UserDataPaths, UserDataStores};

const GENERATION: u64 = 3;
const NOW_MS: i64 = 1_800_000_000_000;

/// The list for the open composition read as `alternatives` too.
fn listed(alternatives: &[&str]) -> Vec<CandidateMessage> {
    let fetch = composing_request::Method::FetchAtPos(FetchAtPos {
        now_ms: NOW_MS,
        alternative_raws: alternatives.iter().map(ToString::to_string).collect(),
        ..FetchAtPos::default()
    });
    common::composing(tl_config(true), GENERATION, fetch, None)
        .continuous
        .expect("candidates")
        .candidates
}

/// The Hanji of the rows that read the buffer `index`.
fn hanji_of(rows: &[CandidateMessage], index: u32) -> Vec<&str> {
    rows.iter()
        .filter(|row| row.buffer_index == index)
        .filter_map(|row| row.hanji.as_deref())
        .collect()
}

#[test]
fn the_users_data_ranks_every_reading() {
    if !production_lexicon_ready() {
        return;
    }
    let start = composing_request::Method::Start(Start {
        text: "taigi".to_owned(),
    });
    common::composing(tl_config(true), GENERATION, start, None);
    // trace: 投機 `tâu-ki` and 豆枝 `tāu-ki` are the dictionary's words for
    // `tauki`, and 大二 `tāi-jī` its one word for `taiji`.
    let readings = ["tauki", "taiji"];
    let neutral = listed(&readings);
    assert_eq!(hanji_of(&neutral, 1), ["投機", "豆枝"]);
    assert_eq!(hanji_of(&neutral, 2)[0], "大二");

    let directory = tempfile::tempdir().unwrap();
    let stores = UserDataStores::at(
        UserDataPaths::in_directory(directory.path()),
        JournalMode::Delete,
    );
    stores.open_blocking();
    for _ in 0..3 {
        stores.frequency.record("豆枝", "tāu-ki");
    }
    stores
        .custom_dictionary
        .upsert(&CustomDictionaryRow::new("Tâu Kî", "投奇"))
        .unwrap();
    stores.learned_phrases.learn_phrase("大姊", "tāi-jí");
    // Flush the queued writes before the engine opens the same files.
    stores.frequency.all_rows();
    stores.learned_phrases.all_rows();
    drop(stores);
    open_user_data(directory.path());

    let ranked = listed(&readings);
    assert_eq!(hanji_of(&ranked, 1), ["豆枝", "投奇", "投機"]);
    assert!(hanji_of(&ranked, 2).contains(&"大姊"), "{ranked:?}");
    // None of it is the tail's: its list is the one it has on its own.
    let own = listed(&[]);
    let own_rows: Vec<&CandidateMessage> =
        ranked.iter().filter(|row| row.buffer_index == 0).collect();
    assert_eq!(own_rows, own.iter().collect::<Vec<_>>());
}
