//! Key presses on the letters of a phone, as a client reports them.

use protos::engine::{
    composing_request, pending_word, request, touch_request, CandidateMessage, CommitContinuous,
    CommitScript, ComposingResponse, ContinuousResponse, FetchAtPos, LetterKey, PendingWord,
    PrepareTouch, ReadTaps, Response, Start, TouchRequest,
};

use super::{composing, roundtrip, tl_config};

/// The composition these tests type in.
pub const GENERATION: u64 = 5;
const KEY: (f32, f32) = (39.0, 54.0);

fn keys() -> Vec<LetterKey> {
    let rows = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)];
    let mut keys = Vec::new();
    for (row, (letters, inset)) in rows.into_iter().enumerate() {
        for (column, letter) in letters.chars().enumerate() {
            keys.push(LetterKey {
                text: letter.to_string(),
                x: (column as f32 + inset) * KEY.0,
                y: row as f32 * KEY.1,
                width: KEY.0,
                height: KEY.1,
            });
        }
    }
    keys
}

/// The key presses that typed `text`, each in the middle of its key but for the
/// `slips`: the place of a character, and how far beside the middle it was hit,
/// in key widths. Where a character has no key, nothing is known.
pub fn pressed(text: &str, slips: &[(usize, f32)]) -> PendingWord {
    let keys = keys();
    let place = |(index, character): (usize, char)| {
        let key = keys.iter().find(|key| key.text == character.to_string());
        let slip = slips.iter().find(|(place, _)| *place == index);
        let beside = slip.map_or(0.0, |(_, beside)| *beside);
        key.map_or((f32::NAN, f32::NAN), |key| {
            (key.x + (0.5 + beside) * KEY.0, key.y + KEY.1 / 2.0)
        })
    };
    let (x, y) = text.chars().enumerate().map(place).unzip();
    PendingWord {
        origin: Some(pending_word::Origin::Typed(ReadTaps {
            typed: text.to_owned(),
            x,
            y,
            keys,
            ..ReadTaps::default()
        })),
        corrects_english: true,
        corrects_taigi: true,
    }
}

/// Loads the Taigi words, without the network a swipe needs.
pub fn prepare() -> Response {
    let method = Some(touch_request::Method::Prepare(PrepareTouch::default()));
    let request = request::Payload::Touch(TouchRequest { method });
    roundtrip(tl_config(true), GENERATION, request)
}

pub fn ask(method: composing_request::Method) -> ComposingResponse {
    composing(tl_config(true), GENERATION, method, None)
}

/// Starts a composition of `text`.
pub fn write(text: &str) {
    ask(composing_request::Method::Start(Start {
        text: text.to_owned(),
    }));
}

/// The answer to `fetch`, and its list.
pub fn list(fetch: FetchAtPos) -> (ComposingResponse, ContinuousResponse) {
    let response = ask(composing_request::Method::FetchAtPos(fetch));
    let list = response.continuous.clone().expect("a list");
    (response, list)
}

/// The rows of the letters of `text`, written with those key presses.
pub fn listed(text: &str, slips: &[(usize, f32)]) -> ContinuousResponse {
    write(text);
    list(FetchAtPos {
        literal_roman_candidate_disabled: true,
        pending_word: Some(pressed(text, slips)),
        ..FetchAtPos::default()
    })
    .1
}

/// The pick of `row`, which reads `pending_raw`, or the letters as they stand.
pub fn pick(row: &CandidateMessage, pending_raw: Option<String>) -> ComposingResponse {
    ask(composing_request::Method::CommitContinuous(
        CommitContinuous {
            canonical_text: row.display_text.clone(),
            association_tl: row.canonical_tl.clone(),
            hanji: row.hanji.clone(),
            consumed_bytes: row.consumed_span_end,
            syllable_count: row.syllable_count,
            script: CommitScript::Lead as i32,
            roman: row.roman.clone(),
            pending_raw,
        },
    ))
}
