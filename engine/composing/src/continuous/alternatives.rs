//! One candidate list over several readings of the pending input (§68).
//!
//! The pending tail holds the likeliest reading of a swiped word. An
//! alternative is the whole tail with that word read otherwise
//! (`FetchAtPos.alternative_raws`). The tail's own list is the one a fetch
//! without alternatives answers. An alternative lists the rows that read all
//! of it ([`ListShape::Alternative`]), ranked as a list of its own, and
//! [`merge`] sets the best of them into the tail's list.

use super::dedupe::should_dedupe_commit_hanji;
use super::edge::{edge_key_map, learned_edge_keys, rows_for_edge};
use super::{
    assemble_candidates, first_learned_per_reading, ListShape, Listed, WalkInputs, WalkedEdges,
};
use crate::api::UserRows;
use crate::derived::buffer_input_mode;
use crate::pending::check_pending_raw;
use crate::shadow::custom_toneless_key;
use lexicon::{CustomEntry, LearnedEntry, RawCandidate, COVERAGE_KIND_FULL};
use phonetics::api::is_hanji;
use phonetics::InputMode;
use protos::engine::AppConfig;
use std::collections::HashSet;

/// Most entries of `FetchAtPos.alternative_raws` one fetch reads.
const MAX_ALTERNATIVES: usize = 7;

/// Most bytes of them it reads, all together: the time one takes grows with
/// its length, and each is as long as the tail. Seven of a dozen words fit.
const MAX_ALTERNATIVE_BYTES: usize = 512;

/// Most rows one alternative sets into the list.
const ROWS_PER_ALTERNATIVE: usize = 3;

/// Own rows that lead the first alternative's, as long as they read the whole
/// tail as typed.
const LEADING_ROWS: usize = 2;

/// A listed row and the buffer it reads (`CandidateMessage.buffer_index`): `0`
/// for the tail itself, `i` for the i-th alternative sent, counted from 1.
pub(crate) struct BufferRow {
    pub(crate) buffer_index: u32,
    pub(crate) candidate: RawCandidate,
}

/// The entries of `alternatives` a fetch of the tail `listed` reads, each with
/// its `buffer_index`. Left out: an entry the engine would refuse as pending
/// input ([`check_pending_raw`]), a repetition of the tail or of an earlier
/// entry, one of another input mode than the tail, those past the first
/// [`MAX_ALTERNATIVES`] or [`MAX_ALTERNATIVE_BYTES`], and every entry when the
/// tail lists nothing or a Hanji conversion lists one word of it.
pub(crate) fn alternative_buffers<'a>(
    alternatives: &'a [String],
    listed: &str,
    shape: ListShape,
    mode: InputMode,
    config: &AppConfig,
) -> Vec<(u32, &'a str)> {
    let mut read: Vec<(u32, &str)> = Vec::new();
    if shape != ListShape::Sentence || listed.is_empty() || is_hanji(listed) {
        return read;
    }
    let mut bytes_left = MAX_ALTERNATIVE_BYTES;
    let entries = alternatives.iter().map(String::as_str);
    for (buffer_index, raw) in (1..).zip(entries).take(MAX_ALTERNATIVES) {
        let is_another_reading = raw != listed
            && read.iter().all(|&(_, earlier)| earlier != raw)
            && check_pending_raw(raw, config).is_ok()
            && buffer_input_mode(raw, config) == mode;
        if !is_another_reading {
            continue;
        }
        match bytes_left.checked_sub(raw.len()) {
            Some(left) => bytes_left = left,
            None => break,
        }
        read.push((buffer_index, raw));
    }
    read
}

/// Every user row a fetch was handed that can be a word of a walk: the custom
/// entries, and the learned phrases in effect, one per reading — the tail's
/// own before those filed under an edge.
pub(crate) fn walk_user_rows(
    user_rows: &UserRows,
    roman_twins: bool,
) -> (Vec<CustomEntry>, Vec<LearnedEntry>) {
    let custom = user_rows
        .custom
        .iter()
        .chain(&user_rows.edge_custom)
        .cloned()
        .collect();
    let learned: Vec<LearnedEntry> = user_rows
        .learned
        .iter()
        .chain(&user_rows.edge_learned)
        .cloned()
        .collect();
    (custom, first_learned_per_reading(&learned, roman_twins))
}

/// The tail's own list `listed` with the best rows of `alternatives` set into
/// it. `first_row_stays`: behind its first row, whatever that reads. `walked`:
/// the edges the tail's walk looked up.
#[allow(clippy::too_many_arguments)]
pub(crate) fn with_alternatives(
    listed: Listed,
    alternatives: &[String],
    first_row_stays: bool,
    now_ms: i64,
    user_rows: &UserRows,
    context: &ranking::ContextRanks,
    config: &AppConfig,
    mut walked: WalkedEdges,
) -> Vec<BufferRow> {
    let Listed {
        segment_raw: tail,
        shape,
        mode,
        candidates: own,
        literal_at,
        roman_twins,
        prev_in_neutral,
        at_buffer_start,
        ..
    } = listed;
    let read = alternative_buffers(alternatives, &tail, shape, mode, config);
    if read.is_empty() {
        return own
            .into_iter()
            .map(|candidate| BufferRow {
                buffer_index: 0,
                candidate,
            })
            .collect();
    }
    let (custom, learned) = walk_user_rows(user_rows, roman_twins);
    let learned_by_key = edge_key_map(&learned, |phrase| {
        learned_edge_keys(&phrase.canonical_tl, mode)
    });
    let lists = read
        .into_iter()
        .map(|(buffer_index, raw)| {
            // The list measures a custom entry against its buffer, but takes
            // every learned phrase it is handed as one that reads it: only the
            // phrases filed under this whole reading are, the others can be
            // words inside its walk.
            let whole = custom_toneless_key(raw, mode)
                .map(|key| rows_for_edge(&learned_by_key, &key, |_| true))
                .unwrap_or_default();
            let (reading_it, inside_it): (Vec<LearnedEntry>, Vec<LearnedEntry>) = learned
                .iter()
                .cloned()
                .partition(|phrase| whole.contains(&phrase));
            let assembled = assemble_candidates(
                raw,
                &user_rows.frequency,
                now_ms,
                &custom,
                &reading_it,
                &[],
                WalkInputs {
                    edge_custom: &[],
                    edge_learned: &inside_it,
                    walked: Some(&mut walked),
                },
                mode,
                context,
                config,
                ListShape::Alternative,
                prev_in_neutral,
                at_buffer_start,
            );
            (buffer_index, assembled.candidates)
        })
        .collect();
    merge(
        own,
        usize::from(literal_at.is_some()),
        tail.len() as u32,
        lists,
        first_row_stays,
        CellText::shown_under(config, mode),
    )
}

/// What tells two cells of the merged list apart.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum CellText {
    /// Romanization Only: the romanization.
    Roman,
    /// A cell shows and commits its Hanji alone: the Hanji, else the
    /// romanization.
    Hanji,
    /// The word — `(Hanji, canonical TL)` — and the way it is written.
    Word,
}

/// The Hanji and the reading that tell a cell; empty, it is not told by it.
type Cell<'a> = (&'a str, &'a str);

impl CellText {
    fn shown_under(config: &AppConfig, mode: InputMode) -> Self {
        if config.is_roman_only_display() && matches!(mode, InputMode::Tl | InputMode::Poj) {
            Self::Roman
        } else if should_dedupe_commit_hanji(config, mode) {
            Self::Hanji
        } else {
            Self::Word
        }
    }

    /// What tells `row`'s cell: a row that shares either with another repeats
    /// it. What a row consumes does not tell it, as no cell shows that.
    fn of(self, row: &RawCandidate) -> [Cell<'_>; 2] {
        let hanji = row.hanji.as_deref().unwrap_or_default();
        let roman = row.roman.as_str();
        match self {
            Self::Roman => [("", roman); 2],
            Self::Hanji if !hanji.is_empty() => [(hanji, ""); 2],
            // A reading without a canonical TL (Bopomofo no dictionary has) is
            // told by how it is written alone.
            _ if row.canonical_tl.is_empty() => [(hanji, roman); 2],
            Self::Hanji | Self::Word => [(hanji, &row.canonical_tl), (hanji, roman)],
        }
    }
}

/// The tail's own list `own` — its first `literal_rows` rows the §34 literal —
/// with at most [`ROWS_PER_ALTERNATIVE`] rows of each of `lists` set in.
///
/// Behind the literal and the [`LEADING_ROWS`], the first row of each
/// alternative and the next own row take turns; where no own row reads the
/// whole tail, an alternative's therefore leads, unless the `first_row_stays`.
/// The alternatives' further rows follow the last own row that reads the whole
/// tail as typed, ahead of the extensions, abbreviations and front segments
/// still to come.
///
/// No cell of one buffer repeats a cell of another. An alternative's row that
/// would repeat an own row reading the whole tail, or any row ahead of it,
/// gives way to that alternative's next one; an own row is left out only where
/// an alternative's ahead of it shows its cell. The own rows keep their order.
fn merge(
    own: Vec<RawCandidate>,
    literal_rows: usize,
    own_len: u32,
    lists: Vec<(u32, Vec<RawCandidate>)>,
    first_row_stays: bool,
    cells: CellText,
) -> Vec<BufferRow> {
    let order = merged_order(&own, literal_rows, own_len, &lists, first_row_stays, cells);
    let mut rows: Vec<(u32, Vec<Option<RawCandidate>>)> = std::iter::once((0, own))
        .chain(lists)
        .map(|(buffer_index, list)| (buffer_index, list.into_iter().map(Some).collect()))
        .collect();
    order
        .into_iter()
        .filter_map(|(list, row)| {
            let (buffer_index, list) = &mut rows[list];
            Some(BufferRow {
                buffer_index: *buffer_index,
                candidate: list[row].take()?,
            })
        })
        .collect()
}

/// The order [`merge`] lists its rows in, each as the list it comes from — `0`
/// the own one, `n` the n-th of `lists` — and its place there.
fn merged_order(
    own: &[RawCandidate],
    literal_rows: usize,
    own_len: u32,
    lists: &[(u32, Vec<RawCandidate>)],
    first_row_stays: bool,
    cells: CellText,
) -> Vec<(usize, usize)> {
    let reads_tail = |row: &RawCandidate| {
        row.coverage_kind == COVERAGE_KIND_FULL && row.consumed_span == (0, own_len)
    };
    let leading = own
        .iter()
        .skip(literal_rows)
        .take(LEADING_ROWS)
        .take_while(|row| reads_tail(row))
        .count()
        .max(usize::from(first_row_stays));
    let behind_last_reading = own.iter().rposition(reads_tail).map_or(0, |last| last + 1);

    let mut merged = MergedOrder {
        own,
        cells,
        next_own: 0,
        taken: own
            .iter()
            .filter(|row| reads_tail(row))
            .flat_map(|row| cells.of(row))
            .collect(),
        set_in: HashSet::new(),
        order: Vec::with_capacity(own.len() + lists.len() * ROWS_PER_ALTERNATIVE),
    };
    merged.list_own_up_to(literal_rows + leading);
    let mut unread: Vec<_> = lists
        .iter()
        .map(|(_, rows)| rows.iter().enumerate())
        .collect();
    for (list, rows) in unread.iter_mut().enumerate() {
        merged.set_in_next(list + 1, rows);
        merged.list_next_own();
    }
    merged.list_own_up_to(behind_last_reading);
    for _ in 1..ROWS_PER_ALTERNATIVE {
        for (list, rows) in unread.iter_mut().enumerate() {
            merged.set_in_next(list + 1, rows);
        }
    }
    merged.list_own_up_to(own.len());
    merged.order
}

/// [`merged_order`] as far as it is decided.
struct MergedOrder<'a> {
    own: &'a [RawCandidate],
    cells: CellText,
    /// The first own row not decided yet.
    next_own: usize,
    /// What an alternative's row must not repeat: the own rows that read the
    /// whole tail as typed, wherever they stand, and every row listed so far.
    taken: HashSet<Cell<'a>>,
    /// What an own row must not repeat: the alternatives' rows listed so far.
    set_in: HashSet<Cell<'a>>,
    order: Vec<(usize, usize)>,
}

impl<'a> MergedOrder<'a> {
    /// Lists the next own row unless an alternative's shows its cell already;
    /// whether it did.
    fn list_own(&mut self) -> bool {
        let row = &self.own[self.next_own];
        let is_new = !self
            .cells
            .of(row)
            .iter()
            .any(|cell| self.set_in.contains(cell));
        if is_new {
            self.taken.extend(self.cells.of(row));
            self.order.push((0, self.next_own));
        }
        self.next_own += 1;
        is_new
    }

    /// Lists one own row, the next that may stand.
    fn list_next_own(&mut self) {
        while self.next_own < self.own.len() && !self.list_own() {}
    }

    fn list_own_up_to(&mut self, end: usize) {
        while self.next_own < end.min(self.own.len()) {
            self.list_own();
        }
    }

    /// Lists the first of `rows`, what is left of the alternative `list`, whose
    /// cell is new.
    fn set_in_next(
        &mut self,
        list: usize,
        rows: &mut impl Iterator<Item = (usize, &'a RawCandidate)>,
    ) {
        for (place, row) in rows {
            if !self
                .cells
                .of(row)
                .iter()
                .any(|cell| self.taken.contains(cell))
            {
                self.taken.extend(self.cells.of(row));
                self.set_in.extend(self.cells.of(row));
                self.order.push((list, place));
                return;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::continuous::candidate_row;

    /// Length of the tail `taigi`.
    const TAIL: u32 = 5;

    /// An own row reading the whole tail, or an alternative's reading its buffer.
    fn whole(roman: &str, hanji: &str) -> RawCandidate {
        candidate_row(roman, Some(hanji), (0, TAIL))
    }

    /// An own row reading the front of the tail.
    fn front(roman: &str, hanji: &str) -> RawCandidate {
        candidate_row(roman, Some(hanji), (0, 3))
    }

    /// The §34 literal of the tail.
    fn literal(roman: &str) -> RawCandidate {
        candidate_row(roman, None, (0, TAIL))
    }

    /// `own` merged with the lists of the alternatives `1`, `2`…: every row as
    /// its buffer and its Hanji, the literal's as its romanization.
    fn merged(
        own: Vec<RawCandidate>,
        alternatives: Vec<Vec<RawCandidate>>,
        cells: CellText,
    ) -> Vec<String> {
        merged_with(own, alternatives, false, cells)
    }

    fn merged_with(
        own: Vec<RawCandidate>,
        alternatives: Vec<Vec<RawCandidate>>,
        first_row_stays: bool,
        cells: CellText,
    ) -> Vec<String> {
        let literal_rows = own.iter().take_while(|row| row.hanji.is_none()).count();
        merge(
            own,
            literal_rows,
            TAIL,
            (1..).zip(alternatives).collect(),
            first_row_stays,
            cells,
        )
        .into_iter()
        .map(|row| {
            let BufferRow {
                buffer_index,
                candidate,
            } = row;
            format!("{buffer_index} {}", candidate.display_text)
        })
        .collect()
    }

    // INVARIANT_ALTERNATIVE_READINGS (§68): the literal and two own rows, then
    // the first row of each alternative and the next own row in turns, then
    // the alternatives' second rows, their third ones, and the own rest.
    #[test]
    fn first_rows_of_the_alternatives_take_turns_with_the_own_rows() {
        let own = vec![
            literal("taigi"),
            whole("tâi-gí", "台語"),
            whole("tâi-gí", "臺語"),
            front("tâi", "台"),
            front("tāi", "大"),
            front("tāi", "代"),
        ];
        let taiji = vec![
            whole("tāi-jī", "大二"),
            whole("tāi-jī", "大字"),
            whole("tāi-jī", "代字"),
            whole("tāi-jī", "大箸"),
        ];
        let tauki = vec![whole("tâu-ki", "投機"), whole("tāu-ki", "豆枝")];
        assert_eq!(
            merged(own, vec![taiji, tauki], CellText::Word),
            [
                "0 taigi", "0 台語", "0 臺語", "1 大二", "0 台", "2 投機", "0 大", "1 大字",
                "2 豆枝", "1 代字", "0 代",
            ]
        );
    }

    // Every own reading of the whole tail stands ahead of the alternatives'
    // further rows; its front segments do not.
    #[test]
    fn further_rows_follow_the_last_own_reading_of_the_tail() {
        let own = vec![
            whole("sî", "時"),
            whole("sì", "四"),
            whole("sī", "是"),
            whole("sí", "死"),
            whole("si", "詩"),
            front("s", "絲"),
        ];
        let su = vec![whole("su", "書"), whole("sū", "事")];
        assert_eq!(
            merged(own, vec![su], CellText::Word),
            ["0 時", "0 四", "1 書", "0 是", "0 死", "0 詩", "1 事", "0 絲"]
        );
    }

    // `tshiau8`, or `tsiah8`: no own row reads the whole tail, so the word of
    // the other reading comes ahead of the front segments. Without one they
    // stand as they did.
    #[test]
    fn a_whole_reading_leads_the_front_segments() {
        let own = || {
            vec![
                literal("tshia̍u"),
                front("tshia", "車"),
                front("tshiâ", "斜"),
            ]
        };
        assert_eq!(
            merged(own(), vec![vec![whole("tsia̍h", "食")]], CellText::Word),
            ["0 tshia̍u", "1 食", "0 車", "0 斜"]
        );
        assert_eq!(
            merged(own(), vec![vec![]], CellText::Word),
            ["0 tshia̍u", "0 車", "0 斜"]
        );
    }

    // INVARIANT_KEYS_HIT_BESIDE (§71): a guess at a slip does not take the first
    // place, not with a cell the first row shows either.
    #[test]
    fn a_first_row_that_stays_leads_whatever_it_reads() {
        let own = || vec![literal("tshia"), front("tshia", "車"), front("tshiâ", "斜")];
        let lists = || {
            vec![
                vec![whole("tshia", "車"), whole("tsia̍h", "食")],
                vec![whole("tsiah", "才")],
            ]
        };
        assert_eq!(
            merged_with(own(), lists(), true, CellText::Hanji),
            ["0 tshia", "0 車", "1 食", "0 斜", "2 才"]
        );
        assert_eq!(
            merged_with(own(), lists(), false, CellText::Hanji),
            ["0 tshia", "1 車", "0 斜", "2 才", "1 食"]
        );
        assert_eq!(
            merged_with(Vec::new(), lists(), true, CellText::Hanji),
            ["1 車", "2 才", "1 食"]
        );
    }

    // What repeats a cell depends on what the cell shows: the word, its Hanji,
    // or its romanization. An alternative's row that repeats one gives way to
    // its next one.
    #[test]
    fn an_alternative_repeats_no_cell_of_the_tail() {
        let own = || {
            vec![
                literal("taigi"),
                whole("tâi-gí", "台語"),
                front("tâi", "台"),
                front("tāi", "大"),
            ]
        };
        let alternative = || {
            vec![
                // The literal, as a word the dictionary has no Hanji for.
                candidate_row("taigi", None, (0, TAIL)),
                whole("tâi-gí", "台語"),
                whole("tāi-gí", "台語"),
                whole("tâi-gí", "大語"),
                whole("tāi-gú", "大牛"),
            ]
        };
        for (cells, first_row, second_row) in [
            (CellText::Word, "1 台語", "1 大語"),
            (CellText::Hanji, "1 大語", "1 大牛"),
            (CellText::Roman, "1 台語", "1 大牛"),
        ] {
            let listed = merged(own(), vec![alternative()], cells);
            let set_in: Vec<&str> = listed
                .iter()
                .filter(|row| row.starts_with('1'))
                .map(String::as_str)
                .collect();
            assert_eq!(
                set_in[..2],
                [first_row, second_row],
                "{cells:?}: {listed:?}"
            );
        }
    }

    // Two alternatives that read the same word list it once, and so does an
    // own front segment behind it; the rows ahead of it stay.
    #[test]
    fn a_word_two_buffers_read_is_listed_once() {
        let own = vec![
            whole("tâi-gí", "台語"),
            front("tâi", "台"),
            front("tāi", "大"),
            front("tshit", "七"),
        ];
        let tsit = vec![whole("tshit", "七"), whole("tsit", "這")];
        let tshit = vec![whole("tshit", "七"), whole("tshit", "漆")];
        assert_eq!(
            merged(own, vec![tsit, tshit], CellText::Word),
            ["0 台語", "1 七", "0 台", "2 漆", "0 大", "1 這"]
        );
    }

    /// The entries a fetch of the tail `taigi` reads, `(buffer_index, raw)`.
    fn read(alternatives: &[&str], tail: &str, shape: ListShape) -> Vec<(u32, String)> {
        let config = AppConfig {
            input_mode: "tl".to_owned(),
            ..AppConfig::default()
        };
        let alternatives: Vec<String> = alternatives.iter().map(ToString::to_string).collect();
        alternative_buffers(&alternatives, tail, shape, InputMode::Tl, &config)
            .into_iter()
            .map(|(buffer_index, raw)| (buffer_index, raw.to_owned()))
            .collect()
    }

    // An entry that is left out keeps its number, so the client finds the
    // entry a row names.
    #[test]
    fn an_entry_left_out_keeps_its_number() {
        assert_eq!(
            read(
                &[
                    "taiji", // read
                    "taigi", // the tail itself
                    "",      // nothing to read
                    "taiji", // a repetition
                    "ㄉㄞ",  // another mode
                    "tai語", // no key types it
                    "tauki", // read
                    "taiki", // past the last entry read
                ],
                "taigi",
                ListShape::Sentence
            ),
            [(1, "taiji".to_owned()), (7, "tauki".to_owned())]
        );
    }

    // Readings of a tail 200 bytes long: the first two are read, the third is
    // past the 512 bytes a fetch reads.
    #[test]
    fn the_entries_read_are_bounded_in_length() {
        let reading = |last: &str| format!("{}{last}", "taigi ".repeat(33));
        assert_eq!(reading("an").len(), 200);
        let alternatives = [reading("ai"), reading("ak"), reading("am")];
        let alternatives: Vec<&str> = alternatives.iter().map(String::as_str).collect();
        let numbers: Vec<u32> = read(&alternatives, &reading("an"), ListShape::Sentence)
            .into_iter()
            .map(|(buffer_index, _)| buffer_index)
            .collect();
        assert_eq!(numbers, [1, 2]);
    }

    // A word list (a Hanji conversion's) and a blocked buffer have no other
    // reading.
    #[test]
    fn only_a_list_of_the_whole_tail_reads_alternatives() {
        assert_eq!(read(&["taiji"], "taigi", ListShape::Word), []);
        assert_eq!(read(&["taiji"], "", ListShape::Sentence), []);
        assert_eq!(read(&["taiji"], "台語", ListShape::Sentence), []);
    }
}
