//! §69 — a pending tail handed over whole, as a swipe keyboard gives the word
//! just swiped another of its readings: on its own (`ReplacePending`), or with
//! the pick of a row that reads it (`CommitContinuous.pending_raw`).
//!
//! The merged lists are of the fixture of `continuous_alternatives.rs`, the
//! Hanji conversions of the one of `tps_hanji_conversion.rs`.

use composing::api::{CaretDirection, ComposingLearning, ContinuousPick};
use composing::{requests, CommitScript, Engine, Intent, Phase};
use protos::engine::composing_request::Method;
use protos::engine::{
    AppConfig, Append, CandidateMessage, CommitContinuous, CommitOutcome,
    CommitScript as WireCommitScript, ComposingResponse, ConfirmCompositionThenInsert, FetchAtPos,
    ReplacePending,
};
use test_support::engine_install_lock;

use crate::common::{
    commit_text, config, config_converting, config_tl, continuous, continuous_engine, effect_kinds,
    ignored, req, resolution, send,
};
use crate::tps_hanji_conversion::{display, nailed, raw_input, step, tps_key};

fn handled(engine: &mut Engine, method: Method, cfg: &AppConfig) -> ComposingResponse {
    requests::handle(&req(method), engine, cfg).expect("composing request")
}

fn replace(engine: &mut Engine, raw: &str, cfg: &AppConfig) -> ComposingResponse {
    handled(
        engine,
        Method::ReplacePending(ReplacePending { raw: raw.into() }),
        cfg,
    )
}

/// A pick of `(hanji, tl)`, of one syllable, ending at `consumed_bytes` of
/// `pending_raw`, or of the pending tail without one.
fn pick(
    (hanji, tl): (&str, &str),
    consumed_bytes: usize,
    pending_raw: Option<&str>,
) -> ContinuousPick {
    ContinuousPick {
        canonical_text: hanji.into(),
        association_tl: tl.into(),
        hanji: Some(hanji.into()),
        consumed_bytes,
        syllable_count: 1,
        script: Some(CommitScript::Lead),
        roman: tl.into(),
        pending_raw: pending_raw.map(str::to_owned),
    }
}

/// The ordinary `CommitContinuous` of `pick`: of the pending tail.
fn of_the_tail(pick: ContinuousPick) -> Intent {
    Intent::CommitContinuous {
        canonical_text: pick.canonical_text,
        association_tl: pick.association_tl,
        hanji: pick.hanji,
        consumed_bytes: pick.consumed_bytes,
        syllable_count: pick.syllable_count,
        script: pick.script,
        roman: pick.roman,
    }
}

/// Deletes the pending tail with Backspace and types `raw` in one key event.
pub(crate) fn delete_and_type(
    engine: &mut Engine,
    raw: &str,
    cfg: &AppConfig,
) -> ComposingResponse {
    step(engine, CaretDirection::End, cfg);
    while !raw_input(&engine.snapshot(cfg)).is_empty() {
        engine.apply(Intent::DeleteBackward, cfg);
    }
    engine.apply(Intent::Append { ch: raw.into() }, cfg)
}

// INVARIANT_REPLACE_PENDING (behavioral-invariants.md §69)
// trace, the conversions: Space pins the unmarked tone, so `ㄐㄧㆵ ` is 這
// (tsit4) and `ㄒㄧ ` 詩 (si1); `ㄒㄧˋ` is 死 (si2).
#[test]
fn replacing_the_tail_leaves_what_typing_leaves() {
    let _lock = engine_install_lock();
    crate::tps_hanji_conversion::install_fixture_with(&[]);
    let converting = || config_converting("tps");
    for (cfg, typed, picked, replacement, shown) in [
        (config("tl"), "taigi", None, "taiji", "taiji"),
        // The picked word stays in front.
        (
            config("tl"),
            "an taigi",
            Some(pick(("安", "an"), 3, None)),
            "tauki",
            "an tauki",
        ),
        (config("poj"), "khin na", None, "khin5-na2", "khîn-ná"),
        (config("english"), "hallo", None, "hello", "hello"),
        (config("tps"), "ㄒㄧˋ", None, "ㄒㄧ ㄐㄧㆵ ", "ㄒㄧㄐㄧㆵ"),
        (converting(), "ㄒㄧˋㄒㄧ ", None, "ㄐㄧㆵ ㄒㄧˋ", "這死"),
        // Everything nailed, nothing pending.
        (
            converting(),
            "ㄒㄧˋㄒㄧ ",
            Some(pick(("詩", "si"), 15, None)),
            "ㄐㄧㆵ ",
            "死詩這",
        ),
    ] {
        let mut engine = continuous_engine(&cfg, typed);
        if let Some(pick) = picked {
            engine.apply(of_the_tail(pick), &cfg);
        }
        step(&mut engine, CaretDirection::Start, &cfg);
        let mut typed_again = engine.clone();

        let response = replace(&mut engine, replacement, &cfg);
        assert_eq!(raw_input(&response), replacement);
        assert_eq!(display(&response), shown);
        assert_eq!(
            effect_kinds(&response.effect),
            ["UpdatePreedit", "RefreshCandidates"]
        );
        assert_eq!(
            response,
            delete_and_type(&mut typed_again, replacement, &cfg)
        );
        assert_eq!(
            engine.snapshot_state().phase,
            typed_again.snapshot_state().phase,
            "{typed} -> {replacement}"
        );
    }
}

// The words a conversion kept around an edit inside the tail are the old
// tail's: the new one is converted from its start, the same letters too.
// trace: no reading starts at the `ㄒ` typed between 死 and 詩, so from the
// start only 死 closes and the rest shows as glyphs.
#[test]
fn the_new_tail_is_converted_from_its_start() {
    let _lock = engine_install_lock();
    crate::tps_hanji_conversion::install_fixture_with(&[]);
    let cfg = config_converting("tps");
    let mut engine = continuous_engine(&cfg, "ㄒㄧˋㄒㄧ ");
    step(&mut engine, CaretDirection::Left, &cfg);
    let edited = tps_key(&mut engine, "ㄒ", &cfg);
    assert_eq!(display(&edited), "死ㄒ詩");

    let mut typed_again = engine.clone();
    let response = replace(&mut engine, raw_input(&edited), &cfg);
    assert_eq!(raw_input(&response), raw_input(&edited));
    assert_eq!(display(&response), "死ㄒㄒㄧ");
    assert_eq!(
        response,
        delete_and_type(&mut typed_again, raw_input(&edited), &cfg)
    );
}

// The composition does not end between the two words: the automatic space in
// front of it is still the one its next commit answers for.
#[test]
fn the_composition_keeps_the_space_it_began_after() {
    let cfg = AppConfig {
        auto_space_enabled: true,
        ..config_tl()
    };
    let after_a_word = |text: &str| {
        let mut engine = continuous_engine(&cfg, "gua");
        engine.apply(Intent::CommitRaw, &cfg);
        engine.apply(Intent::Start { text: text.into() }, &cfg);
        engine
    };
    let typed = after_a_word("taitsi");
    assert_ne!(
        typed.snapshot_state(),
        continuous_engine(&cfg, "taitsi").snapshot_state(),
        "the commit in front armed a space"
    );
    let mut replaced = after_a_word("taigi");
    replace(&mut replaced, "taitsi", &cfg);
    assert_eq!(replaced.snapshot_state(), typed.snapshot_state());
}

#[test]
fn with_nothing_composed_there_is_no_tail_to_replace() {
    let cfg = config_tl();
    let mut engine = Engine::new();
    let replaced = replace(&mut engine, "taigi", &cfg);
    assert_eq!(replaced, engine.snapshot(&cfg));
    assert!(!replaced.is_composing);

    let picked = engine.apply(
        Intent::CommitReading(pick(("台", "tâi"), 3, Some("tai"))),
        &cfg,
    );
    assert_eq!(picked.commit, Some(ignored()));
    assert_eq!(picked.effect, []);
    assert_eq!(engine.snapshot_state().phase, Phase::Idle);
}

// Refused before anything is touched, the composition of an older generation
// included.
#[test]
fn a_tail_typing_could_not_have_made_is_refused() {
    let cfg = config_tl();
    let handle = continuous("taigi", 1, &cfg);
    let mut engine = continuous_engine(&cfg, "taigi");
    let before = engine.snapshot_state();
    let overlong = "a".repeat(1025);
    for raw in ["", "tai語", "ㄉㄞ", "tai\n", &overlong] {
        let candidate = CommitContinuous {
            consumed_bytes: 3,
            syllable_count: 1,
            canonical_text: "台".into(),
            association_tl: "tâi".into(),
            hanji: Some("台".into()),
            script: WireCommitScript::Lead as i32,
            roman: "tâi".into(),
            pending_raw: Some(raw.into()),
        };
        for method in [
            Method::ReplacePending(ReplacePending { raw: raw.into() }),
            Method::CommitContinuous(candidate.clone()),
            Method::ConfirmCompositionThenInsert(ConfirmCompositionThenInsert {
                candidate: Some(candidate.clone()),
                text: "，".into(),
            }),
        ] {
            let request = req(method);
            assert!(requests::handle(&request, &mut engine, &cfg).is_err());
            for generation in [1, 2] {
                let answer = handle.handle(&request, &cfg, generation);
                assert!(answer.is_err(), "{request:?}");
            }
        }
    }
    assert_eq!(engine.snapshot_state(), before);
    let key = Method::Append(Append { char: "a".into() });
    let next_key = send(&handle, 1, key, &cfg).response;
    assert_eq!(raw_input(&next_key), "taigia");
}

/// What a tap on `row` sends when the list was fetched with `alternatives`.
fn tap(row: &CandidateMessage, alternatives: &[String]) -> Method {
    let other_reading = (row.buffer_index as usize).checked_sub(1);
    Method::CommitContinuous(CommitContinuous {
        consumed_bytes: row.consumed_span_end,
        syllable_count: row.syllable_count,
        canonical_text: row.display_text.clone(),
        association_tl: row.canonical_tl.clone(),
        hanji: row.hanji.clone(),
        script: WireCommitScript::Lead as i32,
        roman: row.roman.clone(),
        pending_raw: other_reading.map(|entry| alternatives[entry].clone()),
    })
}

// The client's side of a merged list (§68): a row's `buffer_index` names the
// entry its pick sends back, and the word is written whichever string it reads.
#[test]
fn a_tap_on_any_row_of_a_merged_list_commits_its_word() {
    let _lock = engine_install_lock();
    crate::continuous_alternatives::install_fixture();
    let cfg = AppConfig {
        is_hanji_first: true,
        ..config_tl()
    };
    let alternatives = ["taitsi", "tauki"].map(str::to_owned);
    let fetch = Method::FetchAtPos(FetchAtPos {
        alternative_raws: alternatives.to_vec(),
        ..FetchAtPos::default()
    });
    let mut engine = continuous_engine(&cfg, "taigi");
    let rows = handled(&mut engine, fetch, &cfg)
        .continuous
        .expect("continuous")
        .candidates;
    for word in ["台語", "代誌", "投機"] {
        let row = rows
            .iter()
            .find(|row| row.hanji.as_deref() == Some(word))
            .expect("listed");
        let mut engine = engine.clone();
        let response = handled(&mut engine, tap(row, &alternatives), &cfg);
        assert_eq!(commit_text(&response).as_deref(), Some(word));
        assert_eq!(
            response.commit,
            Some(resolution(CommitOutcome::Finalized, word, false, false))
        );
        // The swap in between is not the host's to see.
        assert!(!effect_kinds(&response.effect).contains(&"UpdatePreedit"));
        assert_eq!(engine.snapshot_state().phase, Phase::Idle);
    }
}

// A pick that brings its string answers, teaches and leaves what the swap and
// then the pick do: to the end of the string, short of it, behind a picked
// word, and under a Hanji conversion, which nails the words in front.
#[test]
fn a_pick_that_brings_its_string_is_the_swap_and_the_pick() {
    let _lock = engine_install_lock();
    crate::tps_hanji_conversion::install_fixture_with(&[]);
    for (cfg, typed, picked, raw, pick) in [
        (
            config("tl"),
            "taigi",
            None,
            "taitsi",
            pick(("代誌", "tāi-tsì"), 6, None),
        ),
        (
            config("poj"),
            "taigi",
            None,
            "taichi",
            pick(("代", "tāi"), 3, None),
        ),
        (
            config("tl"),
            "an taigi",
            Some(self::pick(("安", "an"), 3, None)),
            "taitsi",
            pick(("代誌", "tāi-tsì"), 6, None),
        ),
        (
            config_converting("tps"),
            "ㄒㄧˋ",
            None,
            "ㄒㄧˋㄐㄧㆵ ",
            pick(("這", "tsit"), 18, None),
        ),
    ] {
        let mut engine = continuous_engine(&cfg, typed);
        if let Some(picked) = picked {
            engine.apply(of_the_tail(picked), &cfg);
        }
        for script in [
            CommitScript::Lead,
            CommitScript::Other,
            CommitScript::Hanji,
            CommitScript::Roman,
        ] {
            let pick = ContinuousPick {
                script: Some(script),
                ..pick.clone()
            };
            let mut in_two = engine.clone();
            replace(&mut in_two, raw, &cfg);
            let expected = in_two.apply_learning(of_the_tail(pick.clone()), &cfg);

            let mut at_once = engine.clone();
            let applied = at_once.apply_learning(
                Intent::CommitReading(ContinuousPick {
                    pending_raw: Some(raw.into()),
                    ..pick
                }),
                &cfg,
            );
            assert_eq!(applied, expected, "{raw}, {script:?}");
            assert!(applied.learning.usage.is_some(), "{raw}, {script:?}");
            assert_eq!(at_once.snapshot_state(), in_two.snapshot_state());
        }
    }
}

// What the pick leaves of its string is the new tail, and Backspace gives the
// picked letters of it back.
#[test]
fn a_picked_word_goes_back_to_the_string_it_was_read_in() {
    let cfg = config_tl();
    let mut engine = continuous_engine(&cfg, "taigi");
    let response = engine.apply(
        Intent::CommitReading(pick(("代", "tāi"), 3, Some("taitsi"))),
        &cfg,
    );
    assert_eq!(raw_input(&response), "tsi");
    assert_eq!(nailed(&engine)[0].raw_text, "tai");
    for left in ["ts", "t", "", "tai"] {
        let response = engine.apply(Intent::DeleteBackward, &cfg);
        assert_eq!(raw_input(&response), left);
    }
}

#[test]
fn an_ignored_pick_leaves_the_tail_it_would_have_replaced() {
    let cfg = config_tl();
    let mut engine = continuous_engine(&cfg, "taigi");
    step(&mut engine, CaretDirection::Start, &cfg);
    let before = engine.snapshot_state();
    let of_taitsi = |consumed_bytes| pick(("代誌", "tāi-tsì"), consumed_bytes, Some("taitsi"));
    for pick in [
        of_taitsi(0),
        // Past the end of its string.
        of_taitsi(7),
        // Inside the two bytes of `á`.
        pick(("台", "tâi"), 2, Some("tái")),
        ContinuousPick {
            script: None,
            ..of_taitsi(6)
        },
        ContinuousPick {
            canonical_text: String::new(),
            ..of_taitsi(6)
        },
        pick(("代誌", "tāi-tsì"), 6, Some("")),
    ] {
        let applied = engine.apply_learning(Intent::CommitReading(pick.clone()), &cfg);
        assert_eq!(applied.response.commit, Some(ignored()), "{pick:?}");
        assert_eq!(applied.response.effect, [], "{pick:?}");
        assert_eq!(applied.learning, ComposingLearning::default(), "{pick:?}");
        assert_eq!(engine.snapshot_state(), before, "{pick:?}");
    }
    engine.apply(Intent::ReplacePending { raw: String::new() }, &cfg);
    assert_eq!(engine.snapshot_state(), before);
}

// The commit-and-insert key accepts a highlighted row with its string too, and
// writes what the row leaves of that string.
// trace: a Hanji and the letters behind it join without a space (§10.2).
#[test]
fn a_key_that_accepts_the_pick_writes_it_and_its_literal() {
    let cfg = AppConfig {
        is_hanji_first: true,
        ..config_tl()
    };
    let engine = continuous_engine(&cfg, "taigi");
    for (word, consumed_bytes, written) in [
        (("代誌", "tāi-tsì"), 6, "代誌，"),
        (("代", "tāi"), 3, "代tsi，"),
    ] {
        let accept = |pending_raw| Intent::ConfirmCompositionThenInsert {
            candidate: Some(pick(word, consumed_bytes, pending_raw)),
            text: "，".into(),
        };
        let mut in_two = engine.clone();
        replace(&mut in_two, "taitsi", &cfg);
        let expected = in_two.apply_learning(accept(None), &cfg);

        let mut at_once = engine.clone();
        let applied = at_once.apply_learning(accept(Some("taitsi")), &cfg);
        assert_eq!(applied, expected);
        assert_eq!(commit_text(&applied.response).as_deref(), Some(written));
        assert_eq!(at_once.snapshot_state(), in_two.snapshot_state());
        assert!(!applied.response.is_composing);
    }
}
