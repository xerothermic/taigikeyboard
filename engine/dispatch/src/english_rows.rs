//! The English words in a Taigi candidate list (`AppConfig.english_in_taigi`):
//! what the touch reader makes of the letters waiting to be written
//! (`touch::mixed`), set into the list a fetch has made of them.

use composing::Engine;
use lexicon::CustomEntry;
use phonetics::api::{derive_custom_query_key, derive_custom_search_keys, parse_input_mode};
use phonetics::{derive_abbrev, KeyFamily};
use protos::engine::pending_word::Origin;
use protos::engine::{
    AppConfig, CandidateMessage, CellScript, ComposingResponse, FetchAtPos, PendingWord, ReadTaps,
};
use touch::mixed::{offers, offers_of_swipe, Offer, Pending};
use touch::taps::{same_keys, Touches, Typed};
use touch::{requests, EngineHandle};

use crate::fetch::Listed;
use crate::touch::{EnglishWords, Language};

/// What the engine knows itself of the pending letters that may be English.
#[derive(Default)]
pub(crate) struct Surroundings {
    /// They are all of a word in the user's own dictionary, which they put
    /// there to have it written for them.
    is_custom: bool,
    /// The English word picked right before them, empty where it is a Taigi
    /// one; `None` where the composition starts with them.
    previous: Option<String>,
    /// Another spelling of them leads the list: their keys were hit beside the
    /// ones meant (§71), and that is likelier than that they are English.
    is_respelled: bool,
    /// The letters as typed are the first row of the list (§34).
    has_literal: bool,
}

impl Surroundings {
    /// `listed`: the list of `engine` without them.
    pub(crate) fn of(engine: &Engine, listed: &Listed, config: &AppConfig) -> Self {
        if !config.english_in_taigi {
            return Self::default();
        }
        Self {
            is_custom: is_custom_word(engine, &listed.custom, config),
            previous: engine.english_before_pending().map(str::to_owned),
            is_respelled: listed.is_respelled,
            has_literal: listed.listing.has_literal,
        }
    }
}

fn is_custom_word(engine: &Engine, custom: &[CustomEntry], config: &AppConfig) -> bool {
    let pending = engine.pending_snapshot(config).listed_raw;
    let Some(typed) = derive_custom_query_key(&pending, &config.input_mode) else {
        return false;
    };
    custom.iter().any(|entry| {
        let mut filed = derive_custom_search_keys(&entry.roman).into_iter();
        filed.any(|key| (key.family, key.form, &key.key) == (typed.family, typed.form, &typed.key))
    })
}

/// Sets the English words into `response`, which answers `sent`, behind the
/// first Taigi candidate at best where that is of the user's own dictionary.
/// None are added while the words of either language are not loaded: a fetch
/// does not wait.
pub(crate) fn add(
    response: &mut ComposingResponse,
    sent: &FetchAtPos,
    around: &Surroundings,
    config: &AppConfig,
) {
    if !config.english_in_taigi {
        return;
    }
    let (Some(preedit), Some(list)) = (&response.preedit, &mut response.continuous) else {
        return;
    };
    let tail = preedit.raw_input.as_str();
    let rows = &mut list.candidates;
    let end = tail.trim_end_matches(' ').len();
    let literal = match around.has_literal {
        false => Literal::Absent,
        true if sent.literal_roman_candidate_disabled => Literal::StandsIn,
        true => Literal::Shown,
    };
    let mut taigi = rows.iter().skip(literal.count());
    let taigi = taigi.find(|row| row.buffer_index == 0 && row.consumed_span_end as usize >= end);
    // A space typed at either end of the letters is no part of a word (§67).
    let letters = tail.trim_matches(' ');
    let word = sent.pending_word.as_ref();
    for offer in offered(letters, word, taigi, around, config).unwrap_or_default() {
        set_in(rows, offer, tail.len() as u32, literal, config);
    }
}

/// The letters as typed among the Taigi candidates, whose first row they are.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Literal {
    Absent,
    /// The client shows them always (§34).
    Shown,
    /// They have no candidate, and those of other spellings are not to lead (§71).
    StandsIn,
}

impl Literal {
    /// How many rows they are.
    fn count(self) -> usize {
        usize::from(self != Self::Absent)
    }
}

/// The English words for the pending `letters`, `taigi_row` being the first
/// Taigi candidate that takes them all. None where the words are not loaded, or the
/// input mode has none.
fn offered(
    letters: &str,
    word: Option<&PendingWord>,
    taigi_row: Option<&CandidateMessage>,
    around: &Surroundings,
    config: &AppConfig,
) -> Option<Vec<Offer>> {
    let Ok(Language::Taigi(taigi)) = Language::of(config) else {
        return None;
    };
    let origin = word.and_then(|word| word.origin.as_ref());
    if let (Some(Origin::Swiped(answer)), false) = (origin, around.is_custom) {
        let readings = requests::swiped(answer);
        let first = readings.first();
        if first.is_some_and(|first| same_keys(&first.reading.text, letters)) {
            return Some(offers_of_swipe(readings));
        }
    }
    let handle = EngineHandle::instance();
    let (taigi, english) = (taigi.words_at_hand(handle)?, EnglishWords::at_hand(handle)?);
    let untouched = requests::untouched(letters);
    let typed: &ReadTaps = match origin {
        Some(Origin::Typed(typed)) if typed.typed == letters => typed,
        _ => &untouched,
    };
    let (keyboard, taps) = requests::taps_of_letters(typed).ok()?;
    let abbreviated = taigi_row.and_then(|row| abbreviated(row, letters, config));
    let pending = Pending {
        typed: &Typed {
            text: letters,
            touches: &Touches::new(&keyboard, &taps),
            previous: around.previous.as_ref().unwrap_or(&typed.previous_word),
            known_as: "",
        },
        has_taigi: taigi_row.is_some(),
        abbreviated: abbreviated.as_deref(),
        keeps_taigi: around.is_custom,
        is_respelled: around.is_respelled,
        corrects: word.is_some_and(|word| word.corrects_english),
    };
    Some(offers(&pending, &taigi, &english.as_read()))
}

/// The reading of `row` in the letters of the input mode, where `letters` are
/// only those that its syllables begin with.
fn abbreviated(row: &CandidateMessage, letters: &str, config: &AppConfig) -> Option<String> {
    let family = KeyFamily::for_input_mode(parse_input_mode(&config.input_mode));
    let is_short = derive_abbrev(&row.roman).eq_ignore_ascii_case(letters);
    is_short.then(|| family.toneless_face(&row.canonical_tl))
}

/// Sets one English word into `rows`, behind as many candidates as its place
/// says, and behind the letters as typed where those lead the list. No word is
/// there twice: a row that reads the same makes way for an English word in front
/// of it, and any other English word for that row. But letters that only stand in
/// for a candidate are that English word.
fn set_in(
    rows: &mut Vec<CandidateMessage>,
    offer: Offer,
    consumed_span_end: u32,
    literal: Literal,
    config: &AppConfig,
) {
    let mut shown = rows.iter().map(|row| shown_alone(row, config));
    let twin = shown.position(|shown| shown == Some(offer.text.as_str()));
    let position = match offer.place {
        0 => 0,
        place => nth_candidate(rows, place + literal.count()),
    };
    let row = CandidateMessage {
        consumed_span_end,
        display_text: offer.text.clone(),
        roman: offer.text,
        cell_script: CellScript::English as i32,
        ..CandidateMessage::default()
    };
    match twin {
        Some(twin) if twin < position => {
            if literal == Literal::StandsIn && rows[twin].buffer_index == 0 {
                rows[twin] = row;
            }
            return;
        }
        Some(twin) => drop(rows.remove(twin)),
        None => {}
    }
    rows.insert(position, row);
}

/// The romanization of a row whose cell shows nothing else.
pub(crate) fn shown_alone<'a>(row: &'a CandidateMessage, config: &AppConfig) -> Option<&'a str> {
    let has_hanji = row.hanji.as_ref().is_some_and(|hanji| !hanji.is_empty());
    let is_alone = match row.cell_script() {
        CellScript::Paired => !has_hanji || config.is_roman_only_display(),
        CellScript::Roman | CellScript::English => true,
        CellScript::Hanji => false,
    };
    is_alone.then_some(&*row.roman)
}

/// Where the candidate behind `count` others starts. One may have two cells, a
/// Hanji one and its romanization right behind it (§42).
fn nth_candidate(rows: &[CandidateMessage], count: usize) -> usize {
    let is_second_cell = |index: usize| {
        rows[index].cell_script() == CellScript::Roman
            && index.checked_sub(1).is_some_and(|before| {
                let (hanji, roman) = (&rows[before], &rows[index]);
                hanji.cell_script() == CellScript::Hanji
                    && (&hanji.hanji, &hanji.canonical_tl, hanji.consumed_span_end)
                        == (&roman.hanji, &roman.canonical_tl, roman.consumed_span_end)
            })
    };
    (0..rows.len())
        .filter(|&index| !is_second_cell(index))
        .nth(count)
        .unwrap_or(rows.len())
}

#[cfg(test)]
mod tests {
    use protos::engine::CandidateDisplayMode;

    use super::*;

    fn row(hanji: &str, roman: &str, script: CellScript) -> CandidateMessage {
        CandidateMessage {
            hanji: (!hanji.is_empty()).then(|| hanji.to_owned()),
            display_text: if hanji.is_empty() { roman } else { hanji }.to_owned(),
            roman: roman.to_owned(),
            canonical_tl: roman.to_owned(),
            cell_script: script as i32,
            ..CandidateMessage::default()
        }
    }

    fn paired(hanji: &str, roman: &str) -> CandidateMessage {
        row(hanji, roman, CellScript::Paired)
    }

    /// The cells after `offers` have been set in, `*` before an English one.
    fn cells(
        mut rows: Vec<CandidateMessage>,
        offers: &[(&str, usize)],
        literal: Literal,
        config: &AppConfig,
    ) -> String {
        for &(text, place) in offers {
            let text = text.to_owned();
            set_in(&mut rows, Offer { text, place }, 3, literal, config);
        }
        let cells = rows.iter().map(|row| match row.cell_script() {
            CellScript::English => {
                assert_eq!((row.consumed_span_end, &row.roman), (3, &row.display_text));
                assert!(row.hanji.is_none() && row.canonical_tl.is_empty());
                format!("*{}", row.roman)
            }
            CellScript::Roman => row.roman.clone(),
            _ => row.display_text.clone(),
        });
        cells.collect::<Vec<_>>().join(" ")
    }

    #[test]
    fn an_english_word_stands_behind_as_many_candidates_as_its_place_says() {
        let rows = || {
            ["一", "二", "三"]
                .map(|hanji| paired(hanji, "roman"))
                .to_vec()
        };
        let config = AppConfig::default();
        let one = |place| cells(rows(), &[("ok", place)], Literal::Absent, &config);
        assert_eq!(one(0), "*ok 一 二 三");
        assert_eq!(one(1), "一 *ok 二 三");
        assert_eq!(one(3), "一 二 三 *ok");
        assert_eq!(one(9), "一 二 三 *ok");
        let several = cells(rows(), &[("ok", 0), ("OK", 2)], Literal::Absent, &config);
        assert_eq!(several, "*ok 一 *OK 二 三");
        assert_eq!(
            cells(Vec::new(), &[("ok", 0)], Literal::Shown, &config),
            "*ok"
        );
    }

    /// 一 `it` shown as two cells is one candidate.
    #[test]
    fn a_candidate_of_two_cells_is_not_torn_apart() {
        let split = vec![
            row("一", "it", CellScript::Hanji),
            row("一", "it", CellScript::Roman),
            row("乙", "it", CellScript::Hanji),
            row("以", "í", CellScript::Hanji),
            row("以", "í", CellScript::Roman),
        ];
        let config = AppConfig::default();
        let one = |place| cells(split.clone(), &[("ok", place)], Literal::Absent, &config);
        assert_eq!(one(1), "一 it *ok 乙 以 í");
        assert_eq!(one(2), "一 it 乙 *ok 以 í");
        assert_eq!(one(3), "一 it 乙 以 í *ok");
    }

    #[test]
    fn the_letters_as_typed_stay_in_front_of_a_word_that_does_not_lead() {
        let rows = || vec![paired("", "line"), paired("恁的", "lín ê")];
        let config = AppConfig::default();
        let one = |place| cells(rows(), &[("Line", place)], Literal::Shown, &config);
        assert_eq!(one(0), "*Line line 恁的");
        assert_eq!(one(1), "line 恁的 *Line");
    }

    /// `munson`, which nobody has in a list, and 本身, which it is nearly.
    #[test]
    fn letters_that_stand_in_for_a_candidate_are_the_english_word() {
        let rows = || {
            let mut slip = paired("本身", "pún-sin");
            slip.buffer_index = 1;
            vec![paired("", "munson"), slip]
        };
        let config = AppConfig::default();
        let cells = |offers, literal| cells(rows(), offers, literal, &config);
        assert_eq!(cells(&[("munson", 1)], Literal::StandsIn), "*munson 本身");
        assert_eq!(
            cells(&[("Munson", 0), ("munson", 2)], Literal::StandsIn),
            "*Munson *munson 本身"
        );
        assert_eq!(cells(&[("munson", 1)], Literal::Shown), "munson 本身");
    }

    #[test]
    fn no_word_is_there_twice() {
        let rows = || vec![paired("", "line"), paired("恁的", "lín ê")];
        let config = AppConfig::default();
        let one = |place| cells(rows(), &[("line", place)], Literal::Shown, &config);
        assert_eq!(one(0), "*line 恁的");
        assert_eq!(one(1), "line 恁的");
        // Two cells that show the same romanization, where nothing but that is shown.
        let roman_only = AppConfig {
            candidate_display_mode: CandidateDisplayMode::RomanOnly as i32,
            ..AppConfig::default()
        };
        let rows = || vec![paired("惡", "ok"), paired("壓", "ap")];
        let one = |config| cells(rows(), &[("ok", 1)], Literal::Absent, config);
        assert_eq!(one(&roman_only), "惡 壓");
        assert_eq!(one(&config), "惡 *ok 壓");
    }
}
