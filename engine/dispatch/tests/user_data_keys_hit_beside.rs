//! Keys hit beside the ones meant, by a user the engine knows (§71): letters
//! that have served them before stay, and a pick of the spelling that stands in
//! counts for the word that was picked. Its own process: the user-data handle
//! is process-wide.
#![cfg(feature = "user-data")]

mod common;

use common::keys::{listed, pick, prepare, write};
use common::{open_user_data, production_lexicon_ready, user_data, user_data_stores};
use protos::engine::{user_data_request, ErrorCode, FetchAtPos, SaveCustomEntry};

// trace: 辦理 `pān-lí` is a much commoner word than 班機 `pan-ki`, and `l` is
// the key right of `k`, which was hit at its far end.
#[test]
fn letters_that_served_the_user_before_stay() {
    if !production_lexicon_ready() {
        return;
    }
    let directory = tempfile::tempdir().unwrap();
    open_user_data(directory.path());
    assert_eq!(prepare().error, ErrorCode::Ok as i32);
    let far_end = &[(3, 0.8)];

    let list = listed("panki", far_end);
    let first = &list.candidates[0];
    assert_eq!(
        (first.hanji.as_deref(), first.buffer_index),
        (Some("辦理"), 1)
    );
    pick(first, Some(list.alternative_raws[0].clone()));
    let counted = user_data_stores().frequency.all_rows().expect("rows");
    let counted: Vec<_> = counted
        .iter()
        .map(|row| {
            (
                row.word.as_str(),
                row.tl.as_str(),
                row.count,
                row.abbrev_count,
            )
        })
        .collect();
    assert_eq!(counted, [("辦理", "pān-lí", 1, 0)], "nothing of the slip");

    write("panki");
    let plain = common::keys::list(FetchAtPos::default()).1.candidates;
    let own = plain
        .iter()
        .find(|row| row.hanji.as_deref() == Some("班機"));
    pick(own.expect("班機"), None);
    let list = listed("panki", far_end);
    let first = &list.candidates[0];
    assert_eq!(
        (first.hanji.as_deref(), first.buffer_index),
        (Some("班機"), 0)
    );
    let offered = list.candidates.iter().find(|row| row.buffer_index > 0);
    assert_eq!(offered.expect("a row").hanji.as_deref(), Some("辦理"));

    user_data(user_data_request::Method::SaveCustomEntry(
        SaveCustomEntry {
            id: None,
            roman: "raigi".to_owned(),
            hanji: "來去".to_owned(),
        },
    ));
    let list = listed("raigi", &[(0, 0.45)]);
    let first = &list.candidates[0];
    assert_eq!(
        (first.hanji.as_deref(), first.buffer_index),
        (Some("來去"), 0)
    );
}
