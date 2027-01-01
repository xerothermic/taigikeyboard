//! §68 alternative readings over the production lexicon: the last word of the
//! pending input read as a swipe over it can be. Hermetic layer tests:
//! `continuous_alternatives.rs`.

use std::collections::HashSet;

use protos::engine::{AppConfig, CandidateDisplayMode, CandidateMessage};

use crate::common::{
    config_with_sources, default_source_toggles, fetch_at_pos_response, production_lexicon_ready,
    Fetch,
};

/// `mode` with a fresh install's sources.
fn fresh_install(mode: &str) -> AppConfig {
    config_with_sources(mode, default_source_toggles())
}

fn listed(cfg: &AppConfig, raw: &str, alternatives: &[&str]) -> Vec<CandidateMessage> {
    let fetch = Fetch {
        literal_roman_candidate_disabled: true,
        alternative_raws: alternatives.iter().map(ToString::to_string).collect(),
        ..Fetch::default()
    };
    fetch_at_pos_response(cfg, raw, fetch)
        .continuous
        .expect("continuous")
        .candidates
}

#[test]
fn each_reading_of_a_swiped_word_lists_its_words_near_the_top() {
    if !production_lexicon_ready() {
        eprintln!("production artifacts absent — run `make dict`; skipping.");
        return;
    }
    // trace: `dictionary.csv` counts 茶 tê 3,426, 酒 tsiú 4,471 and 水 tsuí
    // 18,181, each the first word of its key behind 啉 lim; 投機 `tâu-ki` and
    // 豆枝 `tāu-ki` are all that `tauki` spells.
    for (mode, raw, alternatives, leading) in [
        (
            "tl",
            "lim te",
            ["lim tsiu", "lim tsui"],
            [(0, "啉茶"), (1, "啉酒"), (0, "林"), (2, "啉水")],
        ),
        (
            "poj",
            "lim te",
            ["lim chiu", "lim chui"],
            [(0, "啉茶"), (1, "啉酒"), (0, "林"), (2, "啉水")],
        ),
        (
            "tl",
            "taigi",
            ["tauki", "taigi"],
            [(0, "台語"), (0, "臺語"), (1, "投機"), (0, "台")],
        ),
    ] {
        let cfg = AppConfig {
            is_hanji_first: true,
            ..fresh_install(mode)
        };
        let rows = listed(&cfg, raw, &alternatives);
        let words: Vec<(u32, &str)> = rows
            .iter()
            .map(|row| (row.buffer_index, row.hanji.as_deref().unwrap_or_default()))
            .collect();
        assert_eq!(words[..4], leading, "{mode} {raw}");
    }
}

// A swiped word, then a tone that no word of its reading has: the word of the
// other reading comes ahead of the pieces the text breaks up into.
#[test]
fn a_whole_reading_leads_a_tail_no_word_reads() {
    if !production_lexicon_ready() {
        return;
    }
    // trace: no word of `dictionary.csv` is read `tshiau8`; 食 tsia̍h, at 6,371
    // in `dictionary.bin`, is the cheapest `tsiah8`, and 車 at 7,622 the
    // cheapest `tshia`.
    let cfg = AppConfig {
        is_hanji_first: true,
        ..fresh_install("tl")
    };
    let rows = listed(&cfg, "tshiau8", &["tsiah8"]);
    let words: Vec<(u32, &str, u32)> = rows
        .iter()
        .map(|row| {
            (
                row.buffer_index,
                row.hanji.as_deref().unwrap_or_default(),
                row.consumed_span_end,
            )
        })
        .collect();
    assert_eq!(words[..2], [(1, "食", 6), (0, "車", 5)]);
}

/// What a row's cell shows in any display: its Hanji (the word, or what stands
/// for it) and its romanization.
fn cell(row: &CandidateMessage) -> (Option<&str>, &str) {
    (row.hanji.as_deref(), &row.roman)
}

/// Whether every one of `some` is among `all`, in the same order.
fn in_order<T: PartialEq>(some: &[T], all: &[T]) -> bool {
    let mut all = all.iter();
    some.iter().all(|one| all.any(|other| other == one))
}

// Under every display, the merged list is the tail's own list and, for each
// alternative, at most three rows of the list it would have as the tail — all
// in their own order, each reading the whole of its buffer, no cell twice.
#[test]
fn a_merged_list_is_made_of_the_lists_of_its_buffers() {
    if !production_lexicon_ready() {
        return;
    }
    let inputs = [
        ("tl", "taigi", &["taiji", "tauki", "taki"][..]),
        ("tl", "si", &["su", "soo", "sui", "siu"]),
        ("tl", "gua be", &["gua beh", "gua bat", "gua ba"]),
        ("tl", "tsiah", &["tsia", "tshiah", "tsah", "siah"]),
        (
            "tl",
            "gua ai lim te",
            &["gua ai lim tsiu", "gua ai lim tsui"],
        ),
        ("tl", "honggua", &["hongua", "hoogua"]),
        ("tl", "tsit", &["tsih", "tshit", "tsiat", "tit"]),
        ("poj", "goa beh khi", &["goa beh khiā", "goa beh kiâⁿ"]),
        ("poj", "chiah png", &["chiah phang", "chiah pang"]),
    ];
    let displays = [
        ("hanji", CandidateDisplayMode::Unspecified, true),
        ("pairing", CandidateDisplayMode::Unspecified, false),
        ("romanization", CandidateDisplayMode::RomanOnly, true),
    ];
    for (mode, raw, alternatives) in inputs {
        for (display, candidate_display_mode, is_hanji_first) in displays {
            let cfg = AppConfig {
                candidate_display_mode: candidate_display_mode as i32,
                is_hanji_first,
                ..fresh_install(mode)
            };
            let merged = listed(&cfg, raw, alternatives);
            let own = listed(&cfg, raw, &[]);
            let of_buffer = |index: u32| -> Vec<(Option<&str>, &str)> {
                merged
                    .iter()
                    .filter(|row| row.buffer_index == index)
                    .map(cell)
                    .collect()
            };
            let case = format!("{mode} {raw:?} {display}");

            let own_rows = of_buffer(0);
            let own_cells: Vec<_> = own.iter().map(cell).collect();
            assert!(in_order(&own_rows, &own_cells), "{case}");
            assert_eq!(own_rows[0], own_cells[0], "{case}");

            let mut set_in = HashSet::new();
            for (index, alternative) in (1..).zip(alternatives) {
                let rows = of_buffer(index);
                let alone = listed(&cfg, alternative, &[]);
                let whole: Vec<_> = alone
                    .iter()
                    .filter(|row| row.consumed_span_end as usize == alternative.len())
                    .map(cell)
                    .collect();
                assert!(rows.len() <= 3, "{case} {alternative:?}: {rows:?}");
                assert!(
                    in_order(&rows, &whole),
                    "{case} {alternative:?}: {rows:?} of {whole:?}"
                );
                set_in.extend(rows);
            }
            assert!(!set_in.is_empty(), "{case}");

            // An own row is missing only where an alternative shows its cell.
            let told_by = |cell: &(Option<&str>, &str)| match display {
                "hanji" => cell.0.unwrap_or(cell.1).to_owned(),
                "romanization" => cell.1.to_owned(),
                _ => format!("{cell:?}"),
            };
            let shown: HashSet<String> = set_in.iter().map(told_by).collect();
            assert!(
                own_cells
                    .iter()
                    .filter(|cell| !own_rows.contains(cell))
                    .all(|cell| shown.contains(&told_by(cell))),
                "{case}"
            );
            assert!(
                own_rows.iter().all(|cell| !shown.contains(&told_by(cell))),
                "{case}"
            );
        }
    }
}
