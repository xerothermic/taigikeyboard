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
        // One row each: the record writes its two words apart.
        ("tl", "ia si", "也是", "iā sī"),
        ("tl", "sann tng", "三頓", "sann tǹg"),
        // trace (`−ln p / letters^0.2`, a word after the one before it): 我 3.510
        // + 來 3.368 = 6.878 < 外來 6.688 + 2 for the space.
        ("tl", "gua lai", "我來", "guá lâi"),
        ("poj", "goa lai", "我來", "góa lâi"),
    ] {
        let first = &fetch(mode, raw)[0];
        assert_eq!(
            (first.0.as_deref(), first.1.as_str()),
            (Some(hanji), roman),
            "{mode} {raw:?}"
        );
    }
    // The same letters without the space are likelier the one word.
    assert_eq!(fetch("tl", "gualai")[0].3, "guā-lâi");
}

// Words spelled syllable by syllable, as a swipe a syllable writes them.
#[test]
fn a_word_typed_syllable_by_syllable_is_still_that_word() {
    if !production_lexicon_ready() {
        return;
    }
    for (mode, raw, hanji, roman) in [
        // trace: 台語 5.039 + 2 < 台 6.102 + 語 after it 8.877.
        ("tl", "tai gi", "台語", "tâi-gí"),
        ("poj", "tai gi", "台語", "tâi-gí"),
        // trace: 食飯 6.062 + 2 < 食 4.618 + 飯 after it 3.808.
        ("tl", "tsiah png", "食飯", "tsia\u{30d}h-pn\u{304}g"),
        ("poj", "chiah png", "食飯", "chia\u{30d}h-pn\u{304}g"),
        // A neutral syllable opens at the space and pays nothing.
        // trace: 轉來 5.399 < 轉 6.643 + 來 after it 1.441.
        ("tl", "tng lai", "轉來", "tńg--lâi"),
        // trace: 我 + 愛 + 你 = 3.510 + 3.813 + 2.455 = 9.778 < 9.730 + 2; the
        // dictionary's row of the same Hanji and syllables stands for the three,
        // the pronoun neutral after its verb.
        ("tl", "gua ai li", "我愛你", "guá-ài--lí"),
        ("poj", "goa ai li", "我愛你", "góa-ài--lí"),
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
fn no_syllable_spans_the_space() {
    if !production_lexicon_ready() {
        return;
    }
    let reads = |cells: &[Cell], reading: &str| cells.iter().any(|cell| cell.3 == reading);
    // trace: the second syllable of 代言 `tāi-giân` and the one of 隙 `khiah`
    // run over the spaces of `taigi an` and `khi ah`.
    for (raw, spaced, reading) in [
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
