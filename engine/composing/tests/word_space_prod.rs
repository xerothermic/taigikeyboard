//! §67 word spaces over the production lexicon: words typed one after another
//! with a space between them, and the letters that would fuse across it.
//! Hermetic layer tests: `continuous_word_space.rs`.

use crate::common::{config, fetch_cells, production_lexicon_ready, Cell, Fetch};

/// The list without its literal romanization row.
fn fetch(mode: &str, raw: &str) -> Vec<Cell> {
    fetch_cells(&config(mode), raw, Fetch::default()).split_off(1)
}

#[test]
fn words_typed_apart_lead_with_those_words() {
    if !production_lexicon_ready() {
        eprintln!("production artifacts absent — run `make dict`; skipping.");
        return;
    }
    for (mode, raw, hanji, roman) in [
        ("tl", "taigi an", "台語安", "tâi-gí an"),
        ("tl", "gua ai li", "我愛你", "guá ài lí"),
        ("tl", "tsiah png", "食飯", "tsia\u{30d}h pn\u{304}g"),
        // One row each: the record writes its two words apart.
        ("tl", "ia si", "也是", "iā sī"),
        ("tl", "sann tng", "三頓", "sann tǹg"),
        ("poj", "goa ai li", "我愛你", "góa ài lí"),
        ("poj", "chiah png", "食飯", "chia\u{30d}h pn\u{304}g"),
    ] {
        let first = &fetch(mode, raw)[0];
        assert_eq!(
            (first.0.as_deref(), first.1.as_str()),
            (Some(hanji), roman),
            "{mode} {raw:?}"
        );
    }
}

#[test]
fn no_word_or_syllable_spans_the_space() {
    if !production_lexicon_ready() {
        return;
    }
    let reads = |cells: &[Cell], reading: &str| cells.iter().any(|cell| cell.3 == reading);
    // trace: 台語 `tâi-gí`, 代言 `tāi-giân` are one word each; `tai gi` and
    // `taigi an` end a word inside them.
    for (raw, spaced, reading) in [
        ("taigi", "tai gi", "tâi-gí"),
        ("taigian", "taigi an", "tāi-giân"),
        ("khiah", "khi ah", "khiah"),
    ] {
        assert!(reads(&fetch("tl", raw), reading), "{raw}");
        assert!(!reads(&fetch("tl", spaced), reading), "{spaced}");
    }
    // POJ writes `nn` for `ⁿ`: `khinna` reads 鉗仔 `khîⁿ-á`, `khin na` does not.
    let nasal = |raw: &str| fetch("poj", raw).iter().any(|cell| cell.1.contains('ⁿ'));
    for (raw, spaced) in [("khinna", "khin na"), ("sann", "sa nn"), ("sann", "san n")] {
        assert!(nasal(raw), "{raw}");
        assert!(!nasal(spaced), "{spaced}");
    }
}
