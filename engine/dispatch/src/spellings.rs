//! Keys hit beside the ones meant, in a Taigi input mode (§71): the other
//! spellings of the letters waiting to be written (`touch::taigi`), and the
//! list that holds them.

use composing::requests::Listing;
use composing::{Engine, UserRows};
use protos::engine::pending_word::Origin;
use protos::engine::{AppConfig, CandidateMessage, ContinuousResponse, FetchAtPos};
use touch::mixed::cost_of_letters;
use touch::taigi::{spellings, Place, Spellings};
use touch::{requests, EngineHandle};

use crate::english_rows::shown_alone;
use crate::fetch::{list, neutral_list, Listed, UserRowSource};
use crate::touch::{EnglishWords, Language};

/// How else the pending tail of `engine` may be spelled by what
/// `sent.pending_word` knows of its key presses, each the whole tail. None
/// where nothing else comes into question, where the key presses are those of
/// another text, and as long as the words are not loaded: a fetch does not wait.
pub(crate) fn spellings_of_tail(
    engine: &Engine,
    sent: &FetchAtPos,
    config: &AppConfig,
) -> Option<Spellings> {
    let word = sent
        .pending_word
        .as_ref()
        .filter(|word| word.corrects_taigi)?;
    let Some(Origin::Typed(typed)) = &word.origin else {
        return None;
    };
    let Ok(Language::Taigi(taigi)) = Language::of(config) else {
        return None;
    };
    let tail = engine.pending_snapshot(config).listed_raw;
    let before = tail.len() - tail.trim_start_matches(' ').len();
    if tail.is_empty() || tail.trim_matches(' ') != typed.typed {
        return None;
    }
    let handle = EngineHandle::instance();
    let words = taigi.words_at_hand(handle)?;
    let (keyboard, mut points) = requests::points(typed).ok()?;
    points.splice(..0, std::iter::repeat_n(None, before));
    points.resize(tail.chars().count(), None);
    let is_abbreviation = engine.has_abbreviation(config);
    let english = config
        .english_in_taigi
        .then(|| EnglishWords::at_hand(handle))
        .flatten();
    let before = engine.english_before_pending();
    let before = before.unwrap_or(&typed.previous_word);
    let as_english = |run: &str, place: Place| {
        let Some(english) = &english else {
            return f32::INFINITY;
        };
        let follows_english = place.is_first && !before.is_empty();
        cost_of_letters(
            run,
            follows_english,
            place.is_last,
            &words,
            &english.as_read(),
        )
    };
    let found = spellings(
        &tail,
        &points,
        is_abbreviation,
        as_english,
        &keyboard,
        &words,
    );
    (found != Spellings::default()).then_some(found)
}

/// The list of a tail that has other `spellings`. The one to take instead of it
/// is listed as if it had been typed and the tail as an alternative of it,
/// unless the tail is a word of the user's own. Otherwise the spellings are
/// alternatives of the tail, whose first row stays first: the letters as typed
/// where it has no other.
pub(crate) fn list_spellings(
    source: Option<&dyn UserRowSource>,
    engine: &Engine,
    sent: &FetchAtPos,
    spellings: Spellings,
    config: &AppConfig,
) -> Listed {
    let Spellings { instead, beside } = spellings;
    let mut raws = sent.alternative_raws.clone();
    let place_of_instead = raws.len();
    raws.extend(instead.iter().cloned().chain(beside));
    let asked = |alternative_raws| FetchAtPos {
        alternative_raws,
        ..sent.clone()
    };

    if let Some(instead) = instead {
        let tail = engine.pending_snapshot(config).listed_raw;
        let (own, rows, _) = neutral_list(source, engine, &asked(Vec::new()), false, config);
        if !is_users_word(&tail, &own, &rows) {
            let shared = shared_front(&tail, &instead);
            let (mut others, mut indexes) = (vec![tail], vec![place_of_instead as u32 + 1, 0]);
            for (place, raw) in raws.iter().enumerate() {
                if place != place_of_instead {
                    others.push(raw.clone());
                    indexes.push(place as u32 + 1);
                }
            }
            let asked = FetchAtPos {
                literal_roman_candidate_disabled: true,
                ..asked(others)
            };
            let stand_in = engine.with_pending(instead, config);
            let listing = list(source, &stand_in, &asked, true, config).listing;
            return Listed {
                listing: in_place_of(own, listing, &indexes, shared, raws, config),
                custom: rows.custom,
                is_respelled: true,
            };
        }
    }
    // A swipe's own readings lead as they do without the touches (§68).
    let first_row_stays = place_of_instead == 0;
    let mut listed = list(
        source,
        engine,
        &asked(raws.clone()),
        first_row_stays,
        config,
    );
    if let Some(list) = &mut listed.listing.response.continuous {
        list.alternative_raws = raws;
    }
    listed
}

/// How many bytes `one` and `other` begin with alike.
fn shared_front(one: &str, other: &str) -> usize {
    let pairs = one.bytes().zip(other.bytes());
    pairs.take_while(|(one, other)| one == other).count()
}

/// Whether the letters of `tail` have served the user before: a row of `own`,
/// its list, that takes all of them is a word of their dictionary, a phrase
/// they have written, or one they have picked.
fn is_users_word(tail: &str, own: &Listing, rows: &UserRows) -> bool {
    let was_picked = |row: &CandidateMessage| {
        row.consumed_span_end as usize == tail.len()
            && rows.frequency.get(&row.display_text, &row.canonical_tl) != Default::default()
    };
    let listed = own.response.continuous.as_ref();
    own.holds_users_word || listed.is_some_and(|list| list.candidates.iter().any(was_picked))
}

/// `own`, the list of the tail as typed, with the rows of `listing` in place of
/// its own. `indexes`: the `buffer_index` for each of `listing`'s. A row that
/// takes only the `shared` front of both reads the tail: what is behind it
/// stays as typed, with its touches.
///
/// The letters as typed still lead where they are shown first (§34). A
/// spelling that nobody has typed abbreviates nothing (§46): the rows that read
/// it so are left out, for a pick of one would count as a pick of a reading.
fn in_place_of(
    own: Listing,
    listing: Listing,
    indexes: &[u32],
    shared: usize,
    alternative_raws: Vec<String>,
    config: &AppConfig,
) -> Listing {
    let mut response = own.response;
    let rows = |list: Option<ContinuousResponse>| list.unwrap_or_default().candidates;
    let literal = rows(response.continuous.take())
        .into_iter()
        .next()
        .filter(|_| own.has_literal);
    let is_abbreviation = |row: &CandidateMessage| {
        row.buffer_index == 0
            && listing.abbreviations.as_ref().is_some_and(|rows| {
                let end = row.consumed_span_end as usize;
                rows.has(end, &row.display_text, &row.canonical_tl)
            })
    };
    let repeats_literal = |row: &CandidateMessage| {
        let literal = literal.as_ref().map(|literal| literal.roman.as_str());
        literal.is_some() && shown_alone(row, config) == literal
    };
    let others = rows(listing.response.continuous)
        .into_iter()
        .filter(|row| !is_abbreviation(row) && !repeats_literal(row))
        .map(|row| CandidateMessage {
            buffer_index: match row.buffer_index {
                0 if row.consumed_span_end as usize <= shared => 0,
                index => indexes[index as usize],
            },
            ..row
        });
    let candidates = literal.iter().cloned().chain(others).collect();
    response.continuous = Some(ContinuousResponse {
        candidates,
        alternative_raws,
    });
    Listing { response, ..own }
}
