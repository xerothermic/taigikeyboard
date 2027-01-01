// Shadow lattice build: the canonical shadow, its barriers and the BFS lattice
// over it.

use lexicon::SyllableInventory;
use phonetics::InputMode;

use crate::lattice::{build_lattice, Lattice};
use crate::syllabifier::{one_syllable_segments, typed_hyphen_is_boundary};

use super::{canonicalize_poj_shadow, lookup_form, separator_layers, SeparatorLayers};

/// Cap on syllabifier BFS depth for Phase 6 fetches. Matches the
/// `max_syllables=8` budget called out in `docs/releases/v3.5.8/plan.md` § Phase 3 — Performance and
/// keeps the worst-case lookup at O(n × 3 × 8) FST hits. Owned by
/// [`build_shadow_lattice_with_barriers`] (lattice BFS budget); since v3.5.9 D / C-3b
/// the legacy per-mode `continuous::build_keys_tps` is retired and all
/// four modes (TL/POJ/English/TPS) share the unified shadow → lattice
/// path through this single cap.
pub(crate) const MAX_SYLLABLES: usize = 8;

/// The per-fetch segmentation input: the shadow, its offset map, the
/// DAG, and the barriers (all, and the `--` subset) in shadow coordinates.
pub(crate) struct ShadowLattice {
    pub shadow: String,
    pub shadow_to_raw_end: Vec<usize>,
    pub lattice: Lattice,
    /// Stripped-separator / hyphen barriers (§35).
    pub barriers: Vec<usize>,
    /// The space barriers among them. TPS: where a reading without a tone
    /// mark was closed (`crate::conversion`); TL / POJ: where the user ended
    /// a word (§67).
    pub space_barriers: Vec<usize>,
    /// The typed `-` runs among them, `(shadow offset, run length)` (§52 kind,
    /// §55 rendering).
    pub hyphen_runs: Vec<(usize, usize)>,
    /// The typed-`-` stretches that are one syllable
    /// ([`crate::syllabifier::one_syllable_segments`]), read by [`span_key`]
    /// so a reading may not split one (§52).
    ///
    /// [`span_key`]: super::keys::span_key
    pub one_syllable_segments: Vec<(usize, usize)>,
}

/// Run the canonicalize → hyphen-shadow → space-strip pipeline and build
/// the segmentation lattice over the resulting shadow. The space-strip
/// ([`build_separator_shadow`]) folds the TPS tone-1 / syllable-separator
/// space and the TL / POJ word space out of the shadow, so a first-tone
/// phrase (`ㄍㄠ ㄉㄞ`) yields a cross-space edge and the words after a typed
/// space are read; it is a no-op for English.
/// Returns a [`ShadowLattice`] — the shadow, its raw offset map, the
/// DAG, the stripped-separator / hyphen barrier set in shadow coordinates
/// (§35) and the `--` subset of it (§52). Shared by [`build_continuous_keys`] (left-anchored projection —
/// byte-identical to pre-S1, the S1 pinning tests guard this)
/// and `continuous::walk_buffer` (S2 whole-sentence walker), so the
/// shadow + offset map + DAG are constructed exactly once per fetch and
/// the consumers cannot drift.
///
/// [`build_continuous_keys`]: super::keys::build_continuous_keys
pub(crate) fn build_shadow_lattice_with_barriers(
    raw: &str,
    inv: &SyllableInventory,
    mode: InputMode,
) -> ShadowLattice {
    let lower = lookup_form(raw);
    let (canonical, canonical_to_raw_end) = canonicalize_poj_shadow(&lower, mode);
    lattice_from_canonical_with_barriers(&canonical, &canonical_to_raw_end, inv, mode)
}

/// Builds the lattice over the canonical shadow with the merged barrier set: every shadow
/// byte offset where a user separator (space) or compound hyphen was
/// stripped. Barriers gate the §35 ambiguity expansion — a single
/// syllable may not cross one, and the glyph before one is Final-only —
/// and the TPS syllabifier receives them so an expanded probe cannot
/// fuse across the user's explicit boundary.
fn lattice_from_canonical_with_barriers(
    canonical: &str,
    canonical_to_raw_end: &[usize],
    inv: &SyllableInventory,
    mode: InputMode,
) -> ShadowLattice {
    let SeparatorLayers {
        hyphenless_to_canonical,
        shadow,
        shadow_to_hyphenless,
        barriers,
        space_barriers,
        hyphen_runs,
    } = separator_layers(canonical, mode);
    // Compose the three offset maps: shadow → hyphenless → canonical → raw.
    let shadow_to_raw_end: Vec<usize> = shadow_to_hyphenless
        .iter()
        .map(|&hyphenless_idx| canonical_to_raw_end[hyphenless_to_canonical[hyphenless_idx]])
        .collect();
    // §41 — consume a TRAILING separator marker into the full-span end.
    //
    // `strip_char_shadow_with_barriers` only records map entries for the
    // characters it KEEPS, so an interior space is swept up by the next
    // glyph's entry (`build_separator_shadow_tps_strips_space_and_maps_to_raw`
    // pins that) but a TRAILING one falls past the last entry: `ㄒㄧ␣` maps
    // its full span to raw 6 of 7 bytes. `commit_continuous` then keeps
    // `pending[consumed_bytes..]` — a lone `" "` the user never sees (the
    // display seam hides it) but that leaves the engine composing a phantom
    // buffer: the next backspace deletes the invisible marker, the
    // final-commit test misreads, and the NextWord terminal segment can get
    // an empty display.
    //
    // Fixed HERE, after the barrier merge, rather than inside the shared
    // strip primitive: that primitive also serves the hyphen layer, where a
    // trailing hyphen MUST stay pending
    // (`build_hyphen_shadow_trailing_hyphen_is_not_consumed`), and moving the
    // endpoint earlier would shift the hyphen-barrier `rposition` projection
    // in `super::separator_layers`. Barrier offsets, lattice edges and
    // `key_final_only_offsets` are all untouched — only the full-span
    // shadow→raw endpoint moves.
    let mut shadow_to_raw_end = shadow_to_raw_end;
    if matches!(mode, InputMode::Tps) {
        let kept_end = hyphenless_to_canonical[shadow_to_hyphenless[shadow.len()]];
        if kept_end < canonical.len() && canonical[kept_end..].chars().all(|c| c == ' ') {
            if let Some(full_span_end) = shadow_to_raw_end.last_mut() {
                *full_span_end = canonical_to_raw_end[canonical.len()];
            }
        }
    }
    // §67 — a TL / POJ space belongs to the word it ends, wherever that word
    // stands: picking 台語 of `taigi an` consumes `taigi ` and leaves `an`, the
    // tail the same pick leaves of `taigian`. A hyphen right after the span
    // stays pending, as without the space (`tai -gi` leaves `-gi`).
    if typed_hyphen_is_boundary(mode) {
        for (shadow_end, raw_end) in shadow_to_raw_end.iter_mut().enumerate().skip(1) {
            let kept_end = hyphenless_to_canonical[shadow_to_hyphenless[shadow_end]];
            let spaces = canonical.as_bytes()[kept_end..]
                .iter()
                .take_while(|&&byte| byte == b' ')
                .count();
            *raw_end = canonical_to_raw_end[kept_end + spaces];
        }
    }
    // `shadow` is already lowercase (`lookup_form`).
    let one_syllable_segments =
        one_syllable_segments(&shadow, inv, mode, &barriers, &space_barriers);
    // v3.5.9 B-2 — thread `mode` into the lattice builder; the inventory is
    // mode-aware (`SyllableInventory::contains_in(mode, …)`), so a POJ-mode
    // shadow now resolves against the `poj:` family of `syllables.fst` and
    // emits POJ-shaped syllable boundaries (`chiah`, `goa`, …) rather than
    // collapsing onto the TL forms.
    let lattice = build_lattice(
        &shadow,
        inv,
        mode,
        MAX_SYLLABLES,
        &barriers,
        &one_syllable_segments,
    );
    ShadowLattice {
        shadow,
        shadow_to_raw_end,
        lattice,
        barriers,
        space_barriers,
        hyphen_runs,
        one_syllable_segments,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Barrier metadata — the §35 contract's raw material. The pipeline
    // strips the TPS space / hyphen but records where they sat, and the
    // ambiguity-aware lookup uses those offsets for the Final-only
    // restriction (direction tests live in lexicon/tests/tps_readings.rs).
    #[test]
    fn barriers_are_recorded_where_separators_were_stripped() {
        let ShadowLattice {
            shadow, barriers, ..
        } = {
            // No inventory needed for the strip half — build a tiny one.
            let inv = test_inventory(&["tps:ㄎㄛ"]);
            build_shadow_lattice_with_barriers("ㄎㄛㆻ ㄫ", &inv, InputMode::Tps)
        };
        assert_eq!(shadow, "ㄎㄛㆻㄫ");
        assert_eq!(barriers, vec![9], "barrier at the stripped-space offset");
    }

    // §41 — a trailing separator marker is consumed by the full span, so a
    // whole-buffer commit leaves nothing pending. Interior separators were
    // already consumed via the next glyph's map entry; this pins the tail
    // case the reported bug exposed.
    #[test]
    fn trailing_separator_is_consumed_by_the_full_span() {
        let inv = test_inventory(&["tps:ㄒㄧ"]);
        let raw = "ㄒㄧ "; // 3 + 3 + 1 bytes
        assert_eq!(raw.len(), 7, "raw byte length precondition");
        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            barriers,
            ..
        } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
        assert_eq!(shadow, "ㄒㄧ");
        assert_eq!(barriers, vec![6], "barrier where the space was stripped");
        assert_eq!(
            shadow_to_raw_end[shadow.len()],
            raw.len(),
            "full-span end must reach raw len so the commit eats the marker"
        );
    }

    #[test]
    fn repeated_trailing_separators_are_all_consumed() {
        let inv = test_inventory(&["tps:ㄒㄧ"]);
        let raw = "ㄒㄧ  ";
        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            ..
        } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
        assert_eq!(shadow, "ㄒㄧ");
        assert_eq!(shadow_to_raw_end[shadow.len()], raw.len());
    }

    #[test]
    fn interior_separator_keeps_its_shorter_span_end_unchanged() {
        // The tail fix must not move a span that ends BEFORE the separator:
        // `ㄍㄠ` in `ㄍㄠ␣ㄉㄞ` still ends at raw 6, leaving the space pending
        // for the rest of the phrase (existing S18 contract).
        let inv = test_inventory(&["tps:ㄍㄠ", "tps:ㄉㄞ"]);
        let raw = "ㄍㄠ ㄉㄞ";
        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            ..
        } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
        assert_eq!(shadow, "ㄍㄠㄉㄞ");
        assert_eq!(shadow_to_raw_end[6], 6, "first-syllable end is unmoved");
        assert_eq!(shadow_to_raw_end[shadow.len()], raw.len());
    }

    // Mixed tails the endpoint rule must NOT consume: the moment a hyphen
    // appears in the tail the hyphen contract wins, whichever order the two
    // separators came in. Codex post-impl 2026-08-21 asked for these
    // explicitly — the comment claimed the `␠-` / `-␠` shapes were covered
    // when only the bare trailing hyphen was.
    #[test]
    fn mixed_separator_tails_keep_the_hyphen_contract() {
        let inv = test_inventory(&["tps:ㄒㄧ"]);
        for raw in ["ㄒㄧ -", "ㄒㄧ- ", "ㄒㄧ - "] {
            let ShadowLattice {
                shadow,
                shadow_to_raw_end,
                ..
            } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
            assert_eq!(shadow, "ㄒㄧ", "{raw}");
            assert_eq!(
                shadow_to_raw_end[shadow.len()],
                6,
                "{raw}: a hyphen in the tail keeps the span short"
            );
        }
    }

    #[test]
    fn separator_only_and_empty_buffers_are_safe() {
        // Degenerate shapes must not panic or invent coverage: an empty
        // buffer keeps the baseline map, an all-separator buffer produces an
        // empty shadow (no lattice edge, so no candidate can claim the span).
        let inv = test_inventory(&["tps:ㄒㄧ"]);
        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            ..
        } = build_shadow_lattice_with_barriers("", &inv, InputMode::Tps);
        assert_eq!(shadow, "");
        assert_eq!(shadow_to_raw_end, vec![0]);

        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            barriers,
            ..
        } = build_shadow_lattice_with_barriers("  ", &inv, InputMode::Tps);
        assert_eq!(shadow, "");
        assert_eq!(barriers, vec![0], "one barrier at the collapsed offset");
        assert_eq!(shadow_to_raw_end[0], 2, "the whole buffer is consumable");
    }

    #[test]
    fn trailing_hyphen_is_still_not_consumed() {
        // The hyphen contract is untouched: a trailing hyphen stays pending
        // (the tail rule accepts ASCII spaces only).
        let inv = test_inventory(&["tps:ㄒㄧ"]);
        let raw = "ㄒㄧ-";
        let ShadowLattice {
            shadow,
            shadow_to_raw_end,
            ..
        } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
        assert_eq!(shadow, "ㄒㄧ");
        assert_eq!(
            shadow_to_raw_end[shadow.len()],
            6,
            "trailing hyphen must stay pending"
        );
    }

    #[test]
    fn mixed_separator_orders_project_to_the_same_barrier() {
        // `A␠-B` and `A-␠B` must both yield ONE barrier right after A —
        // a first-index-≥ projection put the `A␠-B` hyphen barrier after
        // B's first glyph (a phantom barrier inside the next syllable).
        let inv = test_inventory(&["tps:ㄎㄛ"]);
        for raw in ["ㄎㄛ -ㄫ", "ㄎㄛ- ㄫ"] {
            let ShadowLattice {
                shadow, barriers, ..
            } = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tps);
            assert_eq!(shadow, "ㄎㄛㄫ", "{raw}");
            assert_eq!(barriers, vec![6], "{raw}: one barrier after ㄎㄛ");
        }
    }

    // §67 — every span end a TL / POJ space follows takes the whole run of
    // spaces with it; a typed `-` there stays pending, as without the space.
    #[test]
    fn a_word_space_goes_with_the_word_it_ends() {
        for (mode, family) in [(InputMode::Tl, "tl"), (InputMode::Poj, "poj")] {
            let keys = ["tai", "gi", "an"].map(|syllable| format!("{family}:{syllable}"));
            let inv = test_inventory(&keys.each_ref().map(String::as_str));
            let raw_end = |raw: &str, shadow_end: usize| {
                build_shadow_lattice_with_barriers(raw, &inv, mode).shadow_to_raw_end[shadow_end]
            };
            // shadow `taigi` / `taigian`: `tai` ends at 3, `gi` at 5, `an` at 7.
            for (raw, tai, gi) in [
                ("taigi", 3, 5),
                ("tai gi", 4, 6),
                ("tai  gi", 5, 7),
                (" taigi", 4, 6),
                ("taigi ", 3, 6),
                ("taigi   ", 3, 8),
                ("tai -gi", 4, 7),
                ("tai- gi", 3, 7),
                ("tai - gi", 4, 8),
                ("taigi -", 3, 6),
                ("taigi- ", 3, 5),
            ] {
                assert_eq!((raw_end(raw, 3), raw_end(raw, 5)), (tai, gi), "{raw:?}");
            }
            assert_eq!(raw_end("taigi an", 5), 6);
            assert_eq!(raw_end("taigi an", 7), 8);
        }
    }

    // §67 — a space closes a word, of one syllable or more, so only a typed
    // `-` makes the syllable before it uncuttable (§52).
    #[test]
    fn a_word_space_leaves_the_word_before_it_open_to_cuts() {
        let inv = test_inventory(&["tl:a", "tl:i", "tl:ai", "tl:an"]);
        let ends = |raw: &str| {
            let built = build_shadow_lattice_with_barriers(raw, &inv, InputMode::Tl);
            let left_anchored: Vec<usize> = built
                .lattice
                .edges()
                .iter()
                .filter(|&&(start, _)| start == 0)
                .map(|&(_, end)| end)
                .collect();
            (built.one_syllable_segments, left_anchored)
        };
        // trace: shadow `aian`: `a` 1, `ai` (or `a`+`i`) 2, then `a` 3, `an` 4.
        assert_eq!(ends("ai an"), (vec![], vec![1, 2, 3, 4]));
        assert_eq!(ends("ai-an"), (vec![(0, 2)], vec![2, 3, 4]));
        assert_eq!(ends("ai -an"), (vec![(0, 2)], vec![2, 3, 4]));
    }

    fn test_inventory(keys: &[&str]) -> SyllableInventory {
        let path = test_support::write_fst_set(
            "inventory.fst",
            keys.iter().map(|key| key.as_bytes().to_vec()).collect(),
        );
        SyllableInventory::open(&path).expect("open inventory")
    }
}
