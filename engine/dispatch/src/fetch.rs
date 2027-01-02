//! The one `FetchAtPos` path (and the developer view of it): the listed
//! buffer's user rows (those filed under the sentence walk's inner edges
//! too) and previous-word context, a neutral fetch, then a fetch re-ranked by
//! the learned counts of the candidates it offered and of every word the
//! sentence walk could write — roadmap P3b, brainstorm R5, §56. Without user
//! data (the stores not open yet, or a build without them) the bundled
//! context ranks one pass alone.

use composing::explain::mechanism;
use composing::requests::{
    fetch_at_pos_intent, query_listing, walker_edge_keys, walker_edge_words, Listing,
};
use composing::{ConversionFrequency, Engine, EngineHandle, UserRows};
use lexicon::CustomEntry;
use protos::engine::{AppConfig, ComposingResponse, FetchAtPos};
use ranking::{ContextRanks, FrequencyMap, CONTEXT_RANK_USER};

use crate::context::{bundled_ranks, context_word, CONTEXT_ROWS};
use crate::english_rows::{self, Surroundings};
use crate::spellings::{list_spellings, spellings_of_tail};

/// The user data a fetch ranks with — the open stores
/// (`user_data::with_stores`). A trait because the `user-data` feature gates
/// the store crate: a build without it has no store type to name.
pub(crate) trait UserRowSource: ConversionFrequency {
    /// The custom-dictionary rows and learned phrases for the listed raw
    /// buffer — no frequency rows.
    fn buffer_rows(&self, raw: &str, config: &AppConfig) -> UserRows;
    /// The user's learned continuations of `(word, word_tl)`, best evidence
    /// first.
    fn continuations(&self, word: &str, word_tl: &str, limit: usize) -> Vec<(String, String)>;
}

/// Answers a `FetchAtPos`. The main thread keeps typing while a worker
/// fetches: every pass answers from one copy of the engine as of
/// `generation`, so rows read for one buffer never rank another. A stale
/// generation answers the idle snapshot. The pass answered records its rows
/// (`EngineHandle::remember_listing`) before the response returns.
pub(crate) fn fetch_at_pos(
    source: Option<&dyn UserRowSource>,
    sent: &FetchAtPos,
    config: &AppConfig,
    generation: u64,
) -> ComposingResponse {
    let handle = EngineHandle::instance();
    let Some(engine) = handle.engine_at(generation) else {
        return Engine::idle_snapshot(config);
    };
    let listed = match spellings_of_tail(&engine, sent, config) {
        None => list(source, &engine, sent, false, config),
        Some(spellings) => list_spellings(source, &engine, sent, spellings, config),
    };
    let around = Surroundings::of(&engine, &listed, config);
    let Listing {
        mut response,
        abbreviations,
        ..
    } = listed.listing;
    handle.remember_listing(generation, abbreviations, config);
    english_rows::add(&mut response, sent, &around, config);
    response
}

/// The list of a composition, and what it was made with.
pub(crate) struct Listed {
    pub listing: Listing,
    /// The rows of the user's dictionary for the letters waiting to be written.
    pub custom: Vec<CustomEntry>,
    /// Whether another spelling of them leads (§71).
    pub is_respelled: bool,
}

/// The list of `engine`'s composition, ranked with what the user picked before.
pub(crate) fn list(
    source: Option<&dyn UserRowSource>,
    engine: &Engine,
    sent: &FetchAtPos,
    first_row_stays: bool,
    config: &AppConfig,
) -> Listed {
    let (neutral, rows, context) = neutral_list(source, engine, sent, first_row_stays, config);
    let custom = rows.custom.clone();
    let listing = if rows.frequency.is_empty() {
        neutral
    } else {
        let intent = fetch_at_pos_intent(sent, first_row_stays, rows, context);
        query_listing(&intent, engine, config)
    };
    Listed {
        listing,
        custom,
        is_respelled: false,
    }
}

/// The list before it is ranked with the learned counts, and what ranks it:
/// the user's rows with those counts, and the continuations.
pub(crate) fn neutral_list(
    source: Option<&dyn UserRowSource>,
    engine: &Engine,
    sent: &FetchAtPos,
    first_row_stays: bool,
    config: &AppConfig,
) -> (Listing, UserRows, ContextRanks) {
    let (mut rows, context) = ranking_inputs(source, engine, sent, config);
    let intent = fetch_at_pos_intent(sent, first_row_stays, rows.clone(), context.clone());
    let neutral = query_listing(&intent, engine, config);
    if let Some(source) = source {
        rows.frequency =
            candidate_frequency(source, &neutral.response, engine, sent, &rows, config);
    }
    (neutral, rows, context)
}

/// The open composition's cut and candidate order, ranked with the rows the
/// last pass of [`fetch_at_pos`] uses; `None` when nothing is being composed.
pub(crate) fn explain(
    source: Option<&dyn UserRowSource>,
    sent: &FetchAtPos,
    config: &AppConfig,
    generation: u64,
) -> Option<composing::explain::Mechanism> {
    let engine = EngineHandle::instance().engine_at(generation)?;
    let (mut rows, context) = ranking_inputs(source, &engine, sent, config);
    if let Some(source) = source {
        let neutral = query_listing(
            &fetch_at_pos_intent(sent, false, rows.clone(), context.clone()),
            &engine,
            config,
        )
        .response;
        rows.frequency = candidate_frequency(source, &neutral, &engine, sent, &rows, config);
    }
    mechanism(
        &engine,
        sent.now_ms,
        &rows,
        &context,
        sent.literal_roman_candidate_disabled,
        config,
    )
}

/// The listed buffer's user rows and the continuations of the word it
/// follows: the user's learned bigrams (`user_association.db`) over the
/// bundled ones.
fn ranking_inputs(
    source: Option<&dyn UserRowSource>,
    engine: &Engine,
    sent: &FetchAtPos,
    config: &AppConfig,
) -> (UserRows, ContextRanks) {
    let snapshot = engine.pending_snapshot(config);
    let previous = context_word(&snapshot, sent.now_ms);
    let mut context = bundled_ranks(previous.as_ref());
    let Some(source) = source else {
        return (UserRows::default(), context);
    };
    let mut rows = source.buffer_rows(&snapshot.listed_raw, config);
    // The custom words and learned phrases filed under the sentence walk's
    // inner edges (`m̄知影` inside `guamtsaiiann`): the walk's only — the
    // buffer's own rows are the list's. One read for the buffer and every
    // alternative (§68), whose own rows are among these.
    if let Some((edge_keys, mode)) = walker_edge_keys(engine, &sent.alternative_raws, config) {
        let edge = source.rows_for_edge_keys(&edge_keys, mode);
        rows.edge_custom = edge
            .custom
            .into_iter()
            .filter(|entry| !rows.custom.contains(entry))
            .collect();
        rows.edge_learned = edge
            .learned
            .into_iter()
            .filter(|entry| !rows.learned.contains(entry))
            .collect();
    }
    if let Some((word, word_tl)) = previous {
        for (next, next_tl) in source.continuations(&word, &word_tl, CONTEXT_ROWS) {
            context.insert(next, next_tl, CONTEXT_RANK_USER);
        }
    }
    (rows, context)
}

/// The learned counts for the candidates `neutral` offers and for every word
/// the sentence walk could write on an edge (`walker_edge_words`: a picked
/// `tsia̍h` inside `guatsiah` is no candidate of the neutral list, yet decides
/// the sentence), each word asked once; empty when there is nothing to
/// re-rank with.
fn candidate_frequency(
    source: &dyn UserRowSource,
    neutral: &ComposingResponse,
    engine: &Engine,
    sent: &FetchAtPos,
    rows: &UserRows,
    config: &AppConfig,
) -> FrequencyMap {
    let mut seen = std::collections::HashSet::new();
    let listed = neutral
        .continuous
        .iter()
        .flat_map(|continuous| &continuous.candidates)
        .map(|candidate| candidate.display_text.clone());
    let words: Vec<String> = listed
        .chain(walker_edge_words(
            engine,
            &sent.alternative_raws,
            rows,
            config,
        ))
        .filter(|word| seen.insert(word.clone()))
        .collect();
    if words.is_empty() {
        return FrequencyMap::new();
    }
    source.rows_for_words(&words)
}
