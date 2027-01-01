//! A pending tail a client hands over whole instead of typing it: another
//! reading of the input to list (§68) or to put in its place (§69). It is held
//! to what typing could have made, so nothing past this check meets a buffer
//! the keys cannot produce.

use crate::api::ComposingError;
use phonetics::InputMode;
use protos::engine::AppConfig;

/// Longest pending tail taken over whole, in bytes: longer than any sentence
/// typed, and a bound on the work one request can ask for.
pub(crate) const MAX_PENDING_BYTES: usize = 1024;

/// Whether typing could have made `raw` the pending tail under `config`:
/// not empty, not past [`MAX_PENDING_BYTES`], and every character one the
/// request's input mode types into a composition. The errors carry none of the
/// text: the dispatch layer logs them.
pub(crate) fn check_pending_raw(raw: &str, config: &AppConfig) -> Result<(), ComposingError> {
    if raw.is_empty() {
        return Err(ComposingError::PendingRawEmpty);
    }
    if raw.len() > MAX_PENDING_BYTES {
        return Err(ComposingError::PendingRawTooLong { bytes: raw.len() });
    }
    let mode = phonetics::api::parse_input_mode(&config.input_mode);
    if raw.chars().all(|c| is_typed_in(c, mode)) {
        Ok(())
    } else {
        Err(ComposingError::PendingRawCharacter)
    }
}

/// Whether `c` is one of the characters a composition is typed with in
/// `mode`: its letters and tone marks, a digit — the keyboards compose one
/// under TPS too — and the separators `-` and space. Every Latin letter
/// counts, toned ones included, because a custom romanization is free text and
/// a long press types `á`.
fn is_typed_in(c: char, mode: InputMode) -> bool {
    if c.is_ascii_digit() || matches!(c, '-' | ' ') {
        return true;
    }
    match mode {
        InputMode::Tps => phonetics::is_tps_char(c) || phonetics::is_tps_tone_mark(c),
        InputMode::Tl | InputMode::Poj | InputMode::English => {
            phonetics::api::is_latin_letter(c)
                || phonetics::is_combining_tone_mark(c)
                // The dot of POJ `o͘`.
                || c == '\u{0358}'
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config(input_mode: &str) -> AppConfig {
        AppConfig {
            input_mode: input_mode.to_owned(),
            ..AppConfig::default()
        }
    }

    fn refusal(raw: &str, input_mode: &str) -> Option<String> {
        check_pending_raw(raw, &config(input_mode))
            .err()
            .map(|error| format!("{error:?}"))
    }

    #[test]
    fn takes_what_each_mode_types() {
        for (mode, typed) in [
            (
                "tl",
                &[
                    "taigi",
                    "TaiGi",
                    "tai5-gi2",
                    "taigi an",
                    " an",
                    "an ",
                    "--ah",
                    "gu\u{e1}",
                    "ta\u{30d}t",
                    "iPhone",
                ][..],
            ),
            (
                "poj",
                &[
                    "khin na",
                    "ho\u{358}",
                    "sa\u{207f}",
                    "SA\u{1d3a}",
                    "go\u{301}a",
                ][..],
            ),
            (
                "tps",
                &[
                    "ㄉㄞˊㆣㄧˋ",
                    "ㄉㄚ ㄧ",
                    "ㄍ-ㄧ-ㄅ",
                    "ㄐㄧㆵ\u{307}",
                    "ㄉㄞ5",
                    "-",
                ][..],
            ),
            ("english", &["hello", "new york"][..]),
        ] {
            for raw in typed {
                assert_eq!(refusal(raw, mode), None, "{mode}: {raw:?}");
            }
        }
    }

    #[test]
    fn refuses_what_no_key_of_the_mode_types() {
        for (mode, strays) in [
            (
                "tl",
                &[
                    "台語",
                    "tai語",
                    "ㄉㄞ",
                    "tai\n",
                    "tai\u{0}",
                    "tai\tgi",
                    "tai.",
                    "tai\u{a0}gi",
                    "😀",
                ][..],
            ),
            ("poj", &["chhī。", "か", "chiah\u{200b}"][..]),
            ("tps", &["taigi", "ㄉㄞa", "ㄉㄞ台"][..]),
            ("english", &["hello\r", "你好"][..]),
        ] {
            for raw in strays {
                assert_eq!(
                    refusal(raw, mode).as_deref(),
                    Some("PendingRawCharacter"),
                    "{mode}: {raw:?}"
                );
            }
        }
    }

    #[test]
    fn refuses_an_empty_or_an_overlong_tail() {
        assert_eq!(refusal("", "tl").as_deref(), Some("PendingRawEmpty"));
        let longest = "a".repeat(MAX_PENDING_BYTES);
        assert_eq!(refusal(&longest, "tl"), None);
        assert_eq!(
            refusal(&format!("{longest}a"), "tl").as_deref(),
            Some("PendingRawTooLong { bytes: 1025 }")
        );
    }
}
