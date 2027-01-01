//! §68 — `FetchAtPos.alternative_raws`: the pending input with its last word
//! read otherwise, as a swiped word is. The list stays the tail's own, and the
//! best rows that read the whole of an alternative are set into it.
//!
//! Fixture mirrors production around a swipe across t, a, i, g and i: 台語
//! `tâi-gí`, 代誌 `tāi-tsì` and 投機 `tâu-ki`. Every production syllable that
//! is a strict prefix of one of these is in the inventory.

use composing::api::{CommitScript, Engine};
use composing::{requests, UserRows};
use lexicon::LearnedEntry;
use protos::engine::{AppConfig, CandidateDisplayMode, CandidateMessage, CellScript, FetchAtPos};
use test_support::{engine_install_lock, write_temp};

use crate::common::{
    build_dictionary_fst, build_syllables_fst, build_tkdb_v4, config, continuous_engine, custom,
    empty_association_bin, fetch_at_pos_response, install_lexicon, pick_of, selected,
    wire_fetch_at_pos_response, Fetch, Row, NOW_MS,
};

pub(crate) fn install_fixture() {
    let row = |toneless_key, hanji, tl, syll, freq| Row {
        toneless_key,
        hanji,
        tl,
        syll,
        freq,
    };
    let rows = [
        row("tai", "台", "tâi", 1, 9_000),
        row("tai", "大", "tāi", 1, 5_000),
        row("tai", "代", "tāi", 1, 2_000),
        row("gi", "語", "gí", 1, 3_000),
        row("tsi", "志", "tsì", 1, 700),
        row("tau", "投", "tâu", 1, 800),
        row("ki", "機", "ki", 1, 900),
        row("an", "安", "an", 1, 4_000),
        row("ang", "紅", "âng", 1, 7_000),
        row("taigi", "台語", "tâi-gí", 2, 6_000),
        row("taigi", "臺語", "tâi-gí", 2, 3_000),
        row("taitsi", "代誌", "tāi-tsì", 2, 8_000),
        row("taitsi", "大志", "tāi-tsì", 2, 200),
        row("tauki", "投機", "tâu-ki", 2, 400),
    ];
    let syllables = build_syllables_fst(&[
        "ta1", "tai5", "tai7", "tau5", "gi2", "tsi3", "ki1", "a1", "an1", "ang5",
    ]);
    install_lexicon(
        &build_dictionary_fst(&rows),
        &write_temp("dictionary.bin", &build_tkdb_v4(&rows)),
        &write_temp("association.bin", &empty_association_bin()),
        &syllables,
    );
}

fn fetch(alternatives: &[&str]) -> Fetch {
    Fetch {
        alternative_raws: alternatives.iter().map(ToString::to_string).collect(),
        ..Fetch::default()
    }
}

fn listed(cfg: &AppConfig, raw: &str, fetch: Fetch) -> Vec<CandidateMessage> {
    fetch_at_pos_response(cfg, raw, fetch)
        .continuous
        .expect("continuous")
        .candidates
}

/// Each row as the buffer it reads, what its cell commits, and how much of
/// that buffer it consumes.
fn cells(rows: &[CandidateMessage]) -> Vec<(u32, &str, u32)> {
    rows.iter()
        .map(|row| {
            let text = row.hanji.as_deref().unwrap_or(&row.roman);
            (row.buffer_index, text, row.consumed_span_end)
        })
        .collect()
}

// INVARIANT_ALTERNATIVE_READINGS (behavioral-invariants.md §68)
#[test]
fn the_best_rows_of_the_alternatives_join_the_list() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        let taitsi = if mode == "poj" { "taichi" } else { "taitsi" };
        let rows = listed(&config(mode), "taigi", fetch(&[taitsi, "tauki"]));
        assert_eq!(
            cells(&rows),
            [
                (0, "taigi", 5),
                (0, "台語", 5),
                (0, "臺語", 5),
                // Ranked by the length of its own buffer: 代誌 reads all six
                // letters of it, which is past the end of the tail.
                (1, "代誌", 6),
                (0, "台", 3),
                (2, "投機", 5),
                (0, "大", 3),
                (1, "大志", 6),
                (0, "代", 3),
            ],
            "{mode}"
        );
        assert_eq!(rows[3].canonical_tl, "tāi-tsì", "{mode}");
    }
}

// Nothing of the response changes for entries no list is made of, and an entry
// that is read keeps the number it was sent under.
#[test]
fn an_entry_that_reads_nothing_changes_nothing() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let alone = fetch_at_pos_response(&cfg, "taigi", Fetch::default());
    for nothing in [
        &["taigi"][..],
        &["", "台語", "tai語", "tai.gi", "ㄉㄞ"],
        // Letters the dictionary has no word for.
        &["zzz"],
        // The beginning of 投機, which is no word itself.
        &["tauk"],
    ] {
        assert_eq!(
            fetch_at_pos_response(&cfg, "taigi", fetch(nothing)),
            alone,
            "{nothing:?}"
        );
    }

    let rows = listed(&cfg, "taigi", fetch(&["", "taigi", "tauki"]));
    assert!(cells(&rows).contains(&(3, "投機", 5)), "{rows:?}");
}

// An alternative lists the rows that read all of it, and neither its literal
// nor a word it only begins.
#[test]
fn an_alternative_lists_its_whole_readings_only() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let alone = listed(&cfg, "an", Fetch::default());
    assert_eq!(cells(&alone), [(0, "an", 2), (0, "安", 2), (0, "紅", 2)]);

    let of_alternative = |alternative: &str| -> Vec<String> {
        listed(&cfg, "taigi", fetch(&[alternative]))
            .into_iter()
            .filter(|row| row.buffer_index == 1)
            .map(|row| row.hanji.unwrap_or(row.roman))
            .collect()
    };
    assert_eq!(of_alternative("an"), ["安"]);
    // No word of its own: the sentence the walk reads in it.
    assert_eq!(of_alternative("anki"), ["安機"]);
}

// The words in front of the swiped one are the same in every reading, and so
// is what the user taught about them.
#[test]
fn every_reading_shares_the_words_in_front() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let sentences = |fetch: Fetch| -> Vec<(u32, String)> {
        listed(&cfg, "an taigi", fetch)
            .into_iter()
            .filter(|row| row.syllable_count == 3)
            .filter_map(|row| Some((row.buffer_index, row.hanji?)))
            .collect()
    };
    let others = || fetch(&["an taitsi", "an tauki"]);
    assert_eq!(
        sentences(others()),
        [
            (0, "安台語".to_owned()),
            (1, "安代誌".to_owned()),
            (2, "安投機".to_owned()),
        ]
    );
    assert_eq!(
        sentences(Fetch {
            edge_custom: vec![custom("an", "俺")],
            ..others()
        }),
        [
            (0, "俺台語".to_owned()),
            (1, "俺代誌".to_owned()),
            (2, "俺投機".to_owned()),
        ]
    );
}

// The user's rows rank and name an alternative's words as they do the tail's.
#[test]
fn the_users_rows_reach_an_alternative() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let of_alternative = |rows: Fetch| -> Vec<String> {
        listed(
            &cfg,
            "taigi",
            Fetch {
                now_ms: NOW_MS,
                alternative_raws: vec!["taitsi".to_owned()],
                ..rows
            },
        )
        .into_iter()
        .filter(|row| row.buffer_index == 1)
        .filter_map(|row| row.hanji)
        .collect()
    };
    assert_eq!(of_alternative(Fetch::default()), ["代誌", "大志"]);
    // A picked homophone.
    assert_eq!(
        of_alternative(Fetch {
            frequency: vec![selected("大志", "tāi-tsì", 5, 60_000)],
            ..Fetch::default()
        }),
        ["大志", "代誌"]
    );
    // A custom word and a learned phrase, filed under the alternative's key.
    assert_eq!(
        of_alternative(Fetch {
            edge_custom: vec![custom("tāi-tsì", "大製")],
            ..Fetch::default()
        }),
        ["大製", "代誌", "大志"]
    );
    assert_eq!(
        of_alternative(Fetch {
            edge_learned: vec![LearnedEntry {
                hanji: "大四".to_owned(),
                canonical_tl: "tāi-tsì".to_owned(),
            }],
            ..Fetch::default()
        }),
        ["代誌", "大志", "大四"]
    );
}

// Two rows are told apart by what the display shows of them: with one script
// to a cell, neither may come twice, whichever buffer it reads.
#[test]
fn no_cell_is_listed_twice() {
    let _lock = engine_install_lock();
    install_fixture();
    let shown = |display: CandidateDisplayMode| -> Vec<(u32, String)> {
        let cfg = AppConfig {
            candidate_display_mode: display as i32,
            ..config("tl")
        };
        listed(&cfg, "taigi", fetch(&["taitsi", "tai"]))
            .into_iter()
            .map(|row| {
                let text = match (row.cell_script(), row.hanji) {
                    (CellScript::Hanji, Some(hanji)) => hanji,
                    _ => row.roman,
                };
                (row.buffer_index, text)
            })
            .collect()
    };
    let cells = |cells: &[(u32, &str)]| -> Vec<(u32, String)> {
        cells
            .iter()
            .map(|&(index, text)| (index, text.to_owned()))
            .collect()
    };
    // 台 `tâi` is a front segment of the tail and a whole reading of `tai`: the
    // tail's comes first. 大 `tāi` is too, and `tai` lists it first.
    assert_eq!(
        shown(CandidateDisplayMode::RomanOnly),
        cells(&[
            (0, "taigi"),
            (0, "tâi-gí"),
            (1, "tāi-tsì"),
            (0, "tâi"),
            (2, "tāi"),
        ])
    );
    assert_eq!(
        shown(CandidateDisplayMode::Combined),
        cells(&[
            (0, "taigi"),
            (0, "台語"),
            (0, "tâi-gí"),
            (0, "臺語"),
            (1, "代誌"),
            (1, "tāi-tsì"),
            (0, "台"),
            (0, "tâi"),
            (2, "大"),
            (2, "tāi"),
            (0, "代"),
            (1, "大志"),
        ])
    );
}

// The user's rows are read once for the fetch: the edge keys and the words the
// dispatch layer asks for are those of every reading, each named once.
#[test]
fn every_reading_asks_for_the_users_rows_at_once() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let engine = continuous_engine(&cfg, "taigi");
    let alternatives = fetch(&["taitsi", "tauki"]).alternative_raws;
    let (keys, _) = requests::walker_edge_keys(&engine, &alternatives, &cfg).expect("composing");
    assert_eq!(
        keys,
        ["ta", "tai", "taigi", "gi", "taitsi", "tsi", "tau", "tauki", "ki"]
    );
    let words = requests::walker_edge_words(&engine, &alternatives, &UserRows::default(), &cfg);
    assert_eq!(
        words,
        [
            "台", "大", "代", "台語", "臺語", "語", "代誌", "大志", "志", "投", "投機", "機"
        ]
    );
}

// The alternatives read what is still pending: the tail behind the words
// picked already.
#[test]
fn a_picked_word_is_no_part_of_an_alternative() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = config("tl");
    let mut engine: Engine = continuous_engine(&cfg, "an taigi");
    let list = |engine: &mut Engine, fetch: Fetch| {
        requests::apply(fetch.intent(), engine, &cfg)
            .continuous
            .expect("continuous")
            .candidates
    };
    let an = list(&mut engine, Fetch::default())
        .into_iter()
        .find(|row| row.hanji.as_deref() == Some("安"))
        .expect("安");
    engine.apply(pick_of(&an, CommitScript::Lead), &cfg);
    let rows = list(&mut engine, fetch(&["tauki"]));
    assert_eq!(
        cells(&rows)[..4],
        [
            (0, "taigi", 5),
            (0, "台語", 5),
            (0, "臺語", 5),
            (1, "投機", 5)
        ]
    );
}

// The wire request, decoded as a platform's is.
#[test]
fn the_wire_request_carries_the_alternatives() {
    let _lock = engine_install_lock();
    install_fixture();
    let response = wire_fetch_at_pos_response(
        &config("tl"),
        "taigi",
        FetchAtPos {
            alternative_raws: vec!["tauki".to_owned()],
            ..FetchAtPos::default()
        },
    );
    let rows = response.continuous.expect("continuous").candidates;
    assert_eq!(cells(&rows)[3], (1, "投機", 5));
}
