//! An English word picked from a Taigi candidate list
//! (`INVARIANT_ENGLISH_IN_TAIGI`, behavioral-invariants §70) is written as it
//! is, under every display setting, with the spaces of romanization; and it
//! teaches nothing as Taigi.

use composing::{Applied, EngineHandle};
use protos::engine::composing_request::Method;
use protos::engine::{
    AppConfig, AutoSpaceArmKind, CandidateDisplayMode, CommitContinuous, CommitOutcome,
    CommitResolution, CommitScript, ComposingRequest, ConfirmCompositionThenInsert,
    HostContextAvailability, HostCursorContext,
};

use crate::common::{commit_text, config, config_tl, continuous, effect_kinds, send};

fn english(word: &str) -> CommitContinuous {
    CommitContinuous {
        canonical_text: word.into(),
        consumed_bytes: word.len() as u32,
        script: CommitScript::English as i32,
        roman: word.into(),
        ..CommitContinuous::default()
    }
}

/// Picks 台語 in front of letters that go on.
fn taigi() -> CommitContinuous {
    CommitContinuous {
        canonical_text: "台語".into(),
        association_tl: "tâi-gí".into(),
        hanji: Some("台語".into()),
        consumed_bytes: 5,
        syllable_count: 2,
        script: CommitScript::Lead as i32,
        roman: "tâi-gí".into(),
        pending_raw: None,
    }
}

fn pick(handle: &EngineHandle, pick: CommitContinuous, config: &AppConfig) -> Applied {
    send(handle, 1, Method::CommitContinuous(pick), config)
}

/// Picks `word`, the whole composition, where the document ends in `before`.
fn write_behind(before: &str, word: &str, config: &AppConfig) -> CommitResolution {
    let handle = continuous(word, 1, config);
    let request = ComposingRequest {
        method: Some(Method::CommitContinuous(english(word))),
        host_cursor: Some(HostCursorContext {
            availability: HostContextAvailability::HostContextAvailable as i32,
            caret_matches_arm: true,
            char_before: before.into(),
            char_after: String::new(),
            can_delete_surrounding: true,
        }),
        ..ComposingRequest::default()
    };
    let response = handle.handle(&request, config, 1).unwrap();
    response.commit.unwrap()
}

fn every_display() -> Vec<AppConfig> {
    let mut all = Vec::new();
    for mode in ["tl", "poj"] {
        for is_hanji_first in [true, false] {
            for (display, output_both_scripts) in [
                (CandidateDisplayMode::SideBySide, false),
                (CandidateDisplayMode::SideBySide, true),
                (CandidateDisplayMode::Combined, false),
                (CandidateDisplayMode::RomanOnly, false),
            ] {
                all.push(AppConfig {
                    is_hanji_first,
                    output_both_scripts,
                    candidate_display_mode: display as i32,
                    ..config(mode)
                });
            }
        }
    }
    all
}

#[test]
fn the_word_is_written_as_it_is_under_every_display_and_teaches_nothing() {
    for config in every_display() {
        let handle = continuous("iphone", 1, &config);
        let applied = pick(&handle, english("iPhone"), &config);
        assert_eq!(commit_text(&applied.response).as_deref(), Some("iPhone"));
        let commit = applied.response.commit.as_ref().unwrap();
        assert_eq!(commit.outcome(), CommitOutcome::Finalized);
        assert!(commit.wrote_romanization && !commit.taught_next_word);
        assert!(applied.learning.usage.is_none() && applied.learning.composition.is_none());
        let effects = effect_kinds(&applied.response.effect);
        assert!(effects.contains(&"NextWordClearForNewComposing"));
        assert!(!effects.contains(&"NextWordWordSelected"), "{effects:?}");
    }
}

/// 台語, then `typing` behind it without a space: one composition.
#[test]
fn behind_a_picked_word_neither_a_phrase_nor_a_pair_is_learned() {
    for (is_hanji_first, written) in [(true, "台語typing"), (false, "tâi-gí typing")] {
        let config = AppConfig {
            is_hanji_first,
            ..config_tl()
        };
        let handle = continuous("taigityping", 1, &config);
        assert!(pick(&handle, taigi(), &config).learning.usage.is_some());
        let applied = pick(&handle, english("typing"), &config);
        assert_eq!(commit_text(&applied.response).as_deref(), Some(written));
        assert!(applied.learning.usage.is_none() && applied.learning.composition.is_none());
        let effects = effect_kinds(&applied.response.effect);
        assert!(!effects.contains(&"NextWordWordSelected"), "{effects:?}");
    }
}

/// The space behind a word comes with the setting for romanization, the one between it and the
/// Hanji in front with the setting for the two scripts on top of that.
#[test]
fn the_automatic_spaces_are_those_of_romanization() {
    for (auto_space, han_lo_space) in [(false, false), (true, false), (true, true), (false, true)] {
        let config = AppConfig {
            is_hanji_first: true,
            auto_space_enabled: auto_space,
            han_lo_auto_space_enabled: han_lo_space,
            ..config_tl()
        };
        let case = (auto_space, han_lo_space);
        let arm = if auto_space {
            AutoSpaceArmKind::AutoSpaceArmRomanSpace
        } else {
            AutoSpaceArmKind::AutoSpaceArmNone
        };
        let between_scripts = auto_space && han_lo_space;
        for (before, prepends) in [("", false), (" ", false), ("語", between_scripts)] {
            let commit = write_behind(before, "hello", &config);
            // For the space the user typed to write the word, which the host writes.
            assert!(commit.earns_auto_space, "{case:?}");
            assert_eq!(commit.appends_trailing_space, auto_space, "{case:?}");
            assert_eq!(commit.next_arm(), arm, "{case:?}");
            assert_eq!(commit.prepends_leading_space, prepends, "{case:?} {before}");
            assert!(!commit.swallows_preceding_auto_space, "{case:?}");
        }
    }
}

#[test]
fn a_mark_stands_right_behind_the_word() {
    for (auto_space, mark, written) in [
        (false, "!", "hello!"),
        (true, "!", "hello! "),
        (true, "！", "hello！"),
        (true, "\"", "hello\""),
        (true, "&", "hello&"),
        (true, "/", "hello/"),
        (true, "‧", "hello‧"),
    ] {
        let config = AppConfig {
            auto_space_enabled: auto_space,
            ..config_tl()
        };
        let handle = continuous("hello", 1, &config);
        let insert = ConfirmCompositionThenInsert {
            candidate: Some(english("hello")),
            text: mark.into(),
        };
        let method = Method::ConfirmCompositionThenInsert(insert);
        let applied = send(&handle, 1, method, &config);
        assert_eq!(commit_text(&applied.response).as_deref(), Some(written));
        assert!(applied.learning.usage.is_none() && applied.learning.composition.is_none());
    }
}

#[test]
fn a_pick_without_a_word_is_ignored() {
    let config = config_tl();
    let handle = continuous("hello", 1, &config);
    let empty = CommitContinuous {
        roman: String::new(),
        ..english("hello")
    };
    let applied = pick(&handle, empty, &config);
    let commit = applied.response.commit.as_ref().unwrap();
    assert_eq!(commit.outcome(), CommitOutcome::Ignored);
    assert!(applied.response.is_composing);
}
