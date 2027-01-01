//! §67 — a space typed in a TL / POJ buffer ends a syllable and, by all
//! appearances, a word: no syllable spans it, a word that does is less likely
//! than the words either side, the input after it is read as the next word, and
//! the space goes with the word it ended.
//!
//! Fixture mirrors production around `taigi an`: 代言 `tāi-giân` is spelled by
//! the same letters with a syllable that runs over the space, 也是 `iā sī` is a
//! bundled phrase whose own reading parts its words there, 阿姨 `a-î` is a word
//! of two syllables whose letters are also the one syllable of 愛 `ài`, 隙
//! `khiah` is what 去 + 矣 would fuse into, 去啊 `khì--ah` the two as one entry,
//! and 起案 `khí-àn` a rare word spelled like 去 + 安. Every production syllable
//! that is a strict prefix of one of these is in the inventory.

use composing::api::{CommitScript, Engine};
use composing::{requests, Applied, Intent, Phase};
use lexicon::{CustomEntry, LearnedEntry};
use protos::engine::effect::Kind;
use protos::engine::{AppConfig, CandidateMessage, ComposingResponse};
use test_support::{engine_install_lock, write_temp};

use crate::common::{
    build_dictionary_fst, build_dictionary_fst_tl_toned, build_syllables_fst, build_tkdb_v4,
    cell_with_hanji, commit_text, config, continuous_engine, custom, empty_association_bin,
    fetch_at_pos_response, fetch_cells, install_lexicon, pick_of, Cell, Fetch, Row,
};

fn install_fixture() {
    install_with(build_dictionary_fst);
}

fn install_with(build_fst: fn(&[Row]) -> std::path::PathBuf) {
    let row = |toneless_key, hanji, tl, syll, freq| Row {
        toneless_key,
        hanji,
        tl,
        syll,
        freq,
    };
    let rows = [
        row("tai", "台", "tâi", 1, 9_000),
        row("tai", "代", "tāi", 1, 2_000),
        row("gi", "語", "gí", 1, 3_000),
        row("an", "安", "an", 1, 4_000),
        row("taigi", "台語", "tâi-gí", 2, 6_000),
        row("taigian", "代言", "tāi-giân", 2, 500),
        row("ia", "也", "iā", 1, 20_000),
        row("si", "是", "sī", 1, 90_000),
        row("iasi", "也是", "iā sī", 2, 12_000),
        row("a", "阿", "a", 1, 5_000),
        row("ai", "愛", "ài", 1, 40_000),
        row("ai", "阿姨", "a-î", 2, 300),
        row("khi", "去", "khì", 1, 38_000),
        row("ah", "矣", "ah", 1, 20_000),
        row("khiah", "隙", "khiah", 1, 100),
        row("khiah", "去啊", "khì--ah", 2, 1),
        row("khian", "起案", "khí-àn", 2, 9),
    ];
    let syllables = build_syllables_fst(&[
        "ta1", "tai5", "tai7", "gi2", "gia5", "gian5", "a1", "an1", "ai3", "i5", "ia7", "si7",
        "khi3", "khia7", "khiah4", "ah4",
    ]);
    install_lexicon(
        &build_fst(&rows),
        &write_temp("dictionary.bin", &build_tkdb_v4(&rows)),
        &write_temp("association.bin", &empty_association_bin()),
        &syllables,
    );
}

/// The list without its literal romanization row.
fn fetch(raw: &str, mode: &str) -> Vec<Cell> {
    let mut cells = fetch_cells(&config(mode), raw, Fetch::default());
    if !cells.is_empty() {
        cells.remove(0);
    }
    cells
}

fn hanji(cells: &[Cell]) -> Vec<&str> {
    cells.iter().filter_map(|cell| cell.0.as_deref()).collect()
}

fn canonical<'a>(cells: &'a [Cell], word: &str) -> Vec<&'a str> {
    cells
        .iter()
        .filter(|cell| cell.0.as_deref() == Some(word))
        .map(|cell| cell.3.as_str())
        .collect()
}

fn output(hanji_first: bool) -> AppConfig {
    AppConfig {
        is_hanji_first: hanji_first,
        ..config("tl")
    }
}

/// The listed row for `word`, as a tap on its cell sends it.
fn listed(engine: &mut Engine, cfg: &AppConfig, word: &str) -> CandidateMessage {
    let response = requests::apply(Fetch::default().intent(), engine, cfg);
    let rows = response.continuous.expect("continuous").candidates;
    rows.iter()
        .find(|row| row.hanji.as_deref() == Some(word))
        .cloned()
        .unwrap_or_else(|| panic!("no {word}; got {rows:?}"))
}

fn pick(engine: &mut Engine, cfg: &AppConfig, word: &str) -> Applied {
    let row = listed(engine, cfg, word);
    engine.apply_learning(pick_of(&row, CommitScript::Lead), cfg)
}

fn backspace(engine: &mut Engine, cfg: &AppConfig) -> ComposingResponse {
    engine.apply(Intent::DeleteBackward, cfg)
}

fn preedit(response: &ComposingResponse) -> Option<&str> {
    response
        .effect
        .iter()
        .find_map(|effect| match effect.kind.as_ref() {
            Some(Kind::UpdatePreedit(preedit)) => Some(preedit.display.as_str()),
            _ => None,
        })
}

/// The pending raw tail; `None` when idle.
fn tail(engine: &Engine) -> Option<String> {
    match engine.snapshot_state().phase {
        Phase::Continuous { raw, .. } => Some(raw),
        _ => None,
    }
}

// INVARIANT_TL_POJ_WORD_SPACE (behavioral-invariants.md §67)
#[test]
fn a_typed_space_ends_a_word_and_opens_the_next() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        let literal = &fetch_cells(&config(mode), "taigi an", Fetch::default())[0];
        assert_eq!((literal.0.as_ref(), literal.1.as_str()), (None, "taigi an"));

        let cells = fetch("taigi an", mode);
        let first = (Some("台語安".into()), "tâi-gí an".into());
        assert_eq!((cells[0].0.clone(), cells[0].1.clone()), first, "{mode}");
        assert_eq!(cells[0].3, "tâi-gí an", "{mode}: canonical TL");
        let words = hanji(&cells);
        assert!(
            words.contains(&"台語") && words.contains(&"台"),
            "{words:?}"
        );
        assert!(
            !words.contains(&"代言"),
            "{mode}: spans the space; {words:?}"
        );
        // The same letters without it.
        assert!(hanji(&fetch("taigian", mode)).contains(&"代言"), "{mode}");
    }
}

// INVARIANT_TL_POJ_WORD_SPACE (behavioral-invariants.md §67)
#[test]
fn no_syllable_runs_over_a_space_though_a_word_may() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        // 台語 spelled syllable by syllable is still that word.
        for raw in ["taigi", "tai gi"] {
            assert_eq!(canonical(&fetch(raw, mode), "台語"), ["tâi-gí"], "{raw}");
        }
        // 代言 ends a syllable after `tai`, none after `taigi`.
        assert!(hanji(&fetch("tai gian", mode)).contains(&"代言"), "{mode}");
        assert!(!hanji(&fetch("taigi an", mode)).contains(&"代言"), "{mode}");
        // 也是 writes a space of its own where the user did, and the neutral
        // syllable of 去啊 opens there; 隙 would be one syllable over it.
        assert_eq!(canonical(&fetch("ia si", mode), "也是"), ["iā sī"]);
        let khi_ah = fetch("khi ah", mode);
        assert_eq!(canonical(&khi_ah, "去矣"), ["khì ah"]);
        assert_eq!(canonical(&khi_ah, "去啊"), ["khì--ah"]);
        assert!(canonical(&khi_ah, "隙").is_empty(), "{khi_ah:?}");
        // The word a space ends may have several syllables, which a `-` closing
        // `ai` as one syllable refuses (§52).
        assert!(hanji(&fetch("ai an", mode)).contains(&"阿姨"), "{mode}");
        assert!(!hanji(&fetch("ai-an", mode)).contains(&"阿姨"), "{mode}");
    }
}

// Each space a word runs over costs it 2 nats (`lattice::cost::WORD_SPACE_COST`).
// trace (`−ln p / letters^0.2`): 起案 14.082 / 5^0.2 = 10.207, cheaper than
// 去 + 安 = 4.687 + 7.044 = 11.731 and dearer with the 2; 台語 5.570 + 2 stays
// ahead of 台 + 語 = 5.844 + 7.293. What opens at the space pays nothing: 也是
// 5.299 < 也 + 是 = 5.642 + 4.333, and 去啊 11.373 > 去 + 矣 = 4.687 + 5.642.
#[test]
fn a_typed_space_makes_two_words_likelier_than_one() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        for (raw, word, reading) in [
            ("khi-an", "起案", "khí-àn"),
            ("khi an", "去安", "khì an"),
            ("tai gi", "台語", "tâi-gí"),
            ("ia si", "也是", "iā sī"),
            ("khi ah", "去矣", "khì ah"),
        ] {
            let first = &fetch(raw, mode)[0];
            assert_eq!(
                (first.0.as_deref(), first.3.as_str()),
                (Some(word), reading),
                "{mode} {raw:?}"
            );
        }
        assert!(hanji(&fetch("khi an", mode)).contains(&"起案"), "{mode}");
    }
}

// trace: `taigi ` is 6 bytes, so 台語 leaves `an`, as it does of `taigian`.
#[test]
fn a_partial_pick_takes_the_space_that_ended_its_word() {
    let _lock = engine_install_lock();
    install_fixture();
    for (hanji_first, mid, written) in [
        (true, "台語an", "台語安"),
        (false, "tâi-gí an", "tâi-gí an"),
    ] {
        let cfg = output(hanji_first);
        for raw in ["taigi an", "taigi   an", "taigian"] {
            let mut engine = continuous_engine(&cfg, raw);
            let first = pick(&mut engine, &cfg, "台語");
            assert_eq!(preedit(&first.response), Some(mid), "{raw:?}");
            assert_eq!(tail(&engine).as_deref(), Some("an"), "{raw:?}");
            let last = pick(&mut engine, &cfg, "安");
            assert_eq!(commit_text(&last.response).as_deref(), Some(written));
            assert_eq!(tail(&engine), None, "{raw:?}");
        }
        // The whole-sentence row writes the same in one pick.
        let mut engine = continuous_engine(&cfg, "taigi an");
        let whole = pick(&mut engine, &cfg, "台語安");
        assert_eq!(commit_text(&whole.response).as_deref(), Some(written));
    }
}

// Enter writes what was typed; what it teaches NextWord is the words alone.
#[test]
fn enter_writes_the_spaces_as_typed() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(false);
    for (raw, written, learned, earns_auto_space) in [
        ("taigi an", "taigi an", "taigi an", true),
        ("tai5-gi2 an", "tâi-gí an", "tâi-gí an", true),
        ("taigi  an", "taigi  an", "taigi  an", true),
        // The trailing space is there already.
        ("taigi ", "taigi ", "taigi", false),
        (" taigi", " taigi", "taigi", true),
    ] {
        let mut engine = continuous_engine(&cfg, raw);
        let response = engine.apply(Intent::CommitRaw, &cfg);
        assert_eq!(commit_text(&response).as_deref(), Some(written), "{raw:?}");
        let commit = response.commit.as_ref().expect("commit resolution");
        assert_eq!(commit.earns_auto_space, earns_auto_space, "{raw:?}");
        let word = response
            .effect
            .iter()
            .find_map(|effect| match &effect.kind {
                Some(Kind::NextWordWordSelected(word)) => {
                    Some((word.text.as_str(), word.roman.as_str()))
                }
                _ => None,
            });
        assert_eq!(word, Some((learned, learned)), "{raw:?}");
    }
    // After a pick the tail still reads apart from it.
    let mut engine = continuous_engine(&cfg, "taigi an");
    pick(&mut engine, &cfg, "台語");
    let response = engine.apply(Intent::CommitRaw, &cfg);
    assert_eq!(commit_text(&response).as_deref(), Some("tâi-gí an"));
}

#[test]
fn the_literal_row_writes_the_words_without_the_outer_spaces() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(true);
    for (raw, written) in [
        ("taigi an", "taigi an"),
        ("taigi ", "taigi"),
        (" taigi", "taigi"),
    ] {
        let mut engine = continuous_engine(&cfg, raw);
        let response = requests::apply(Fetch::default().intent(), &mut engine, &cfg);
        let literal = &response.continuous.expect("continuous").candidates[0];
        assert_eq!(literal.hanji, None, "{raw:?}");
        let committed = engine.apply(pick_of(literal, CommitScript::Lead), &cfg);
        assert_eq!(commit_text(&committed).as_deref(), Some(written), "{raw:?}");
        assert_eq!(tail(&engine), None, "{raw:?}: the whole buffer is consumed");
    }
}

#[test]
fn backspace_crosses_the_space_one_keystroke_at_a_time() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(false);
    let mut engine = continuous_engine(&cfg, "taigi an");
    for expected in ["taigi a", "taigi ", "taigi", "taig"] {
        backspace(&mut engine, &cfg);
        assert_eq!(tail(&engine).as_deref(), Some(expected));
    }
    // The space ends the word; without it the word grows again.
    assert!(!hanji(&fetch("taigi ", "tl")).contains(&"代言"));
    assert!(hanji(&fetch("taigi", "tl")).contains(&"代言"));

    // Past the tail the pick itself comes undone: the word is pending again
    // with its space, and the same pick finishes it.
    let mut engine = continuous_engine(&cfg, "taigi an");
    pick(&mut engine, &cfg, "台語");
    for shown in ["tâi-gí a", "tâi-gí", "taigi "] {
        let response = backspace(&mut engine, &cfg);
        assert_eq!(preedit(&response), Some(shown));
    }
    assert_eq!(tail(&engine).as_deref(), Some("taigi "));
    let again = pick(&mut engine, &cfg, "台語");
    assert_eq!(commit_text(&again.response).as_deref(), Some("tâi-gí"));
}

// The word after a pick is deleted and another typed behind a space: that space
// is the one between the two, an annotated pick adds none of its own.
#[test]
fn a_space_typed_behind_a_pick_is_not_doubled() {
    let _lock = engine_install_lock();
    install_fixture();
    for (both, hanji_first, written) in [
        (false, false, "tâi-gí an"),
        (false, true, "台語 an"),
        (true, false, "tâi-gí (台語) an"),
        (true, true, "台語 (tâi-gí) an"),
    ] {
        let cfg = AppConfig {
            output_both_scripts: both,
            ..output(hanji_first)
        };
        let mut engine = continuous_engine(&cfg, "taigi a");
        pick(&mut engine, &cfg, "台語");
        backspace(&mut engine, &cfg);
        let typed = engine.apply(Intent::Append { ch: " an".into() }, &cfg);
        assert_eq!(preedit(&typed), Some(written));
        let committed = engine.apply(Intent::CommitRaw, &cfg);
        assert_eq!(commit_text(&committed).as_deref(), Some(written));
    }
}

#[test]
fn a_space_typed_in_one_step_with_the_next_word_reads_the_same() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(true);
    let mut engine = continuous_engine(&cfg, "taigi");
    let response = engine.apply(Intent::Append { ch: " an".into() }, &cfg);
    assert_eq!(preedit(&response), Some("taigi an"));
    let appended = requests::apply(Fetch::default().intent(), &mut engine, &cfg);
    let typed = fetch_at_pos_response(&cfg, "taigi an", Fetch::default());
    assert_eq!(appended.continuous, typed.continuous);
}

#[test]
fn a_tone_digit_pins_the_word_it_was_typed_in() {
    let _lock = engine_install_lock();
    // A fully toned word is looked up by its toned key.
    install_with(build_dictionary_fst_tl_toned);
    assert_eq!(fetch("tai5gi2 an", "tl")[0].3, "tâi-gí an");
    assert_eq!(canonical(&fetch("tai5 gi2", "tl"), "台語"), ["tâi-gí"]);
    assert_eq!(canonical(&fetch("ia7 si7", "tl"), "也是"), ["iā sī"]);
    assert!(canonical(&fetch("ia5 si7", "tl"), "也是").is_empty());
    // A digit right after the space belongs to no syllable: it pins nothing in
    // the word before it, and stays pending after that word is picked.
    let taiwan = fetch("tai5", "tl");
    assert!(hanji(&taiwan).contains(&"台") && !hanji(&taiwan).contains(&"代"));
    assert!(hanji(&fetch("tai 5", "tl")).contains(&"代"));
    let cfg = output(false);
    let mut engine = continuous_engine(&cfg, "tai 5");
    pick(&mut engine, &cfg, "台");
    assert_eq!(tail(&engine).as_deref(), Some("5"));

    // A partly toned one by its toneless key, and the pin reads the digit.
    install_fixture();
    for mode in ["tl", "poj"] {
        assert_eq!(fetch("tai5gi an", mode)[0].3, "tâi-gí an", "{mode}");
        assert_eq!(canonical(&fetch("ia si7", mode), "也是"), ["iā sī"]);
        assert!(
            canonical(&fetch("ia si5", mode), "也是").is_empty(),
            "{mode}"
        );
    }
}

#[test]
fn a_buffer_with_a_space_abbreviates_nothing() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        assert!(hanji(&fetch("tg", mode)).contains(&"台語"), "{mode}");
        for raw in ["t g", " tg", "tg "] {
            assert!(
                !hanji(&fetch(raw, mode)).contains(&"台語"),
                "{mode} {raw:?}"
            );
        }
    }
    // The tail a pick leaves has no space of its own.
    let cfg = output(false);
    let mut engine = continuous_engine(&cfg, "ia tg");
    pick(&mut engine, &cfg, "也");
    assert_eq!(listed(&mut engine, &cfg, "台語").canonical_tl, "tâi-gí");
}

// A `-` typed beside the space joins what the space would part (§52, §55).
#[test]
fn a_hyphen_beside_the_space_is_the_separator() {
    let _lock = engine_install_lock();
    install_fixture();
    for mode in ["tl", "poj"] {
        for raw in ["tai -gi", "tai- gi", "tai - gi"] {
            let cells = fetch(raw, mode);
            let taigi = cell_with_hanji(&cells, "台語");
            assert_eq!((&*taigi.1, &*taigi.3), ("tâi-gí", "tâi-gí"), "{raw:?}");
        }
        let khi_ah = fetch("khi --ah", mode);
        assert_eq!(canonical(&khi_ah, "去啊"), ["khì--ah"], "{mode}");
        assert!(canonical(&khi_ah, "隙").is_empty(), "{mode}");
    }
    let cfg = output(false);
    for (raw, rest) in [("khi --ah", "--ah"), ("khi-- ah", "-- ah")] {
        let mut engine = continuous_engine(&cfg, raw);
        pick(&mut engine, &cfg, "去");
        assert_eq!(tail(&engine).as_deref(), Some(rest), "{raw:?}");
        let last = pick(&mut engine, &cfg, "矣");
        assert_eq!(commit_text(&last.response).as_deref(), Some("khì--ah"));
    }
}

#[test]
fn several_leading_and_trailing_spaces_are_one_boundary() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(true);
    for raw in ["taigi   an", " taigi an", "taigi an ", "  taigi  an  "] {
        let mut engine = continuous_engine(&cfg, raw);
        let whole = pick(&mut engine, &cfg, "台語安");
        assert_eq!(commit_text(&whole.response).as_deref(), Some("台語安"));
        assert_eq!(tail(&engine), None, "{raw:?}: the whole buffer is consumed");
    }
    // Spaces alone compose, and offer nothing.
    let mut engine = continuous_engine(&cfg, " ");
    assert_eq!(tail(&engine).as_deref(), Some(" "));
    let response = requests::apply(Fetch::default().intent(), &mut engine, &cfg);
    assert!(response
        .continuous
        .expect("continuous")
        .candidates
        .is_empty());
}

#[test]
fn each_word_keeps_the_capitals_typed_in_it() {
    let _lock = engine_install_lock();
    install_fixture();
    for (raw, roman) in [
        ("Taigi an", "Tâi-gí an"),
        ("Taigi An", "Tâi-gí An"),
        ("taigi An", "tâi-gí An"),
        ("TAIGI AN", "TÂI-GÍ AN"),
    ] {
        let cells = fetch(raw, "tl");
        let whole = cell_with_hanji(&cells, "台語安");
        assert_eq!(whole.1, roman, "{raw:?}");
        assert_eq!(whole.3.to_lowercase(), "tâi-gí an", "{raw:?}");
    }
    assert_eq!(cell_with_hanji(&fetch("Ia Si", "tl"), "也是").1, "Iā Sī");
}

// A learned phrase and a custom entry come back where a syllable of theirs ends
// at every typed space, and a space at the end of the buffer extends neither.
#[test]
fn user_rows_answer_where_their_syllables_end_at_the_spaces() {
    let _lock = engine_install_lock();
    install_fixture();
    let learned = |raw: &str| {
        let fetch = Fetch {
            learned: vec![LearnedEntry {
                hanji: "台語案".into(),
                canonical_tl: "tâi-gí an".into(),
            }],
            ..Default::default()
        };
        canonical(&fetch_cells(&config("tl"), raw, fetch), "台語案").len()
    };
    assert_eq!(["taigi an", "taigian"].map(learned), [1, 1]);
    assert_eq!(["tai gi an", "tai gian"].map(learned), [1, 1]);
    assert_eq!(["taig ian", "taigia n"].map(learned), [0, 0]);

    let custom_rows = |raw: &str, entry: CustomEntry| {
        let word = entry.hanji.clone().expect("hanji");
        let fetch = Fetch {
            custom: vec![entry],
            ..Default::default()
        };
        canonical(&fetch_cells(&config("tl"), raw, fetch), &word).len()
    };
    let gian = || custom("Tâi Giân", "代言人");
    assert_eq!(custom_rows("tai gian", gian()), 1);
    assert_eq!(custom_rows("taigian", gian()), 1);
    assert_eq!(custom_rows("taigi an", gian()), 0);
    // `taigi` may still grow into the entry; `taigi ` has ended.
    assert_eq!(custom_rows("taigi", gian()), 1);
    assert_eq!(custom_rows("taigi ", gian()), 0);
    // A word the syllabifier cannot read is matched whole.
    let phone = || custom("iPhone", "蘋果手機仔");
    assert_eq!(custom_rows("iphone ", phone()), 1);
    assert_eq!(custom_rows("ipho ", phone()), 0);
}

// Two words the user typed apart are learned apart; the space is no explicit
// separator, so 台 + 語 still counts for the dictionary's 台語 (§50).
#[test]
fn a_composition_learns_the_space_typed_between_two_picks() {
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(true);
    for (raw, reading) in [("tai gi", "tâi gí"), ("taigi", "tâi-gí")] {
        let mut engine = continuous_engine(&cfg, raw);
        pick(&mut engine, &cfg, "台");
        let last = pick(&mut engine, &cfg, "語");
        let composition = last.learning.composition.expect("two picks");
        assert_eq!(composition.entry.hanji, "台語");
        assert_eq!(composition.entry.canonical_tl, reading, "{raw:?}");
        assert!(!composition.has_explicit_separator, "{raw:?}");
    }
}

// A neutral-tone span ends with its word: 安 after `khì--ah ` opens none.
// trace: 去 + 矣 cost less than the one row 去啊 (`continuous_typed_boundary`).
#[test]
fn a_neutral_tone_span_does_not_cross_the_space() {
    let _lock = engine_install_lock();
    install_fixture();
    let cells = fetch("khi--ah an", "tl");
    assert_eq!(cells[0].1, "khì--ah an");
    let cfg = AppConfig {
        khinsiann_in_hanji: true,
        ..output(true)
    };
    let hanji_of_first = |raw: &str| {
        let cells = fetch_cells(&cfg, raw, Fetch::default());
        cells[1].0.clone().expect("hanji")
    };
    assert_eq!(hanji_of_first("khi--ah an"), "去--矣安");
    assert_eq!(hanji_of_first("khi --ah an"), "去--矣安");
}

/// How many letters of `typed` stand before each word end inside it: its
/// spaces, save those with a `-` beside them, which joins.
fn typed_word_ends(typed: &str) -> Vec<usize> {
    let letters = |text: &str| text.chars().filter(char::is_ascii_alphabetic).count();
    let joined = |at: usize| {
        typed[..at].trim_end().ends_with('-') || typed[at..].trim_start().starts_with('-')
    };
    typed
        .match_indices(' ')
        .filter(|&(at, _)| !joined(at))
        .map(|(at, _)| letters(&typed[..at]))
        .filter(|&end| end > 0 && end < letters(typed))
        .collect()
}

/// How many letters of `reading` stand before the end of each of its syllables.
fn syllable_ends(reading: &str) -> Vec<usize> {
    let syllables = reading.split([' ', '-']).filter(|s| !s.is_empty());
    syllables
        .scan(0, |end, syllable| {
            let (toneless, _) = phonetics::canonicalize_syllable(syllable)?;
            *end += toneless.len();
            Some(*end)
        })
        .collect()
}

// Every buffer of up to four of these pieces: a syllable of each row ends at
// every space typed in its span, the span never stops in front of a space, and
// picking the row leaves exactly the input after it.
#[test]
fn every_row_ends_a_syllable_at_each_typed_space() {
    const PIECES: [&str; 8] = ["tai", "gi", "ia", "si", "ah", "5", "-", " "];
    let _lock = engine_install_lock();
    install_fixture();
    let cfg = output(false);
    let mut buffers = vec![String::new()];
    let mut seen = 0;
    for _ in 0..4 {
        buffers = buffers
            .iter()
            .flat_map(|raw| PIECES.map(|piece| format!("{raw}{piece}")))
            .collect();
        for raw in &buffers {
            let engine = continuous_engine(&cfg, raw);
            let response = requests::apply(Fetch::default().intent(), &mut engine.clone(), &cfg);
            let rows = response.continuous.expect("continuous").candidates;
            for row in &rows {
                let (typed, rest) = raw.split_at(row.consumed_span_end as usize);
                // The literal row is the input itself, not a reading of it.
                if row.hanji.is_some() {
                    let ends = syllable_ends(&row.canonical_tl);
                    let typed_ends = typed_word_ends(typed);
                    assert!(
                        typed_ends.iter().all(|end| ends.contains(end)),
                        "{raw:?}: {row:?}"
                    );
                }
                assert!(!rest.starts_with(' '), "{raw:?}: {row:?}");
                let mut picked = engine.clone();
                picked.apply(pick_of(row, CommitScript::Lead), &cfg);
                let expected = (!rest.is_empty()).then(|| rest.to_owned());
                assert_eq!(tail(&picked), expected, "{raw:?}: {row:?}");
                seen += 1;
            }
        }
    }
    assert!(seen > 10_000, "only {seen} rows");
}
