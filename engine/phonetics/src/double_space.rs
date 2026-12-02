//! The double-space period, the one copy iOS and Android ask
//! (`DoubleSpacePeriod`): a second space press soon after a plain one, behind
//! a letter, number or mark, replaces the spaces before the caret with a
//! period.

use unicode_properties::{GeneralCategoryGroup, UnicodeGeneralCategory};

/// A second space this soon after a plain space is a double space.
const DOUBLE_SPACE_WINDOW_MS: i64 = 300;

/// The most ASCII spaces a double space replaces: its own first press, and one
/// space that already stood after the word (the keyboard's auto space after a
/// pick, a correction or a swiped word, or one typed earlier).
///
/// CROSS-PLATFORM INVARIANT: the caller deletes every trailing space of the
/// text it passed before writing the answer, so its lookbehind must hold this
/// many spaces and the code point before them (iOS
/// `ActionHandler.doubleSpaceLookbehind`, Android
/// `TextInputKeyHandler.DOUBLE_SPACE_LOOKBEHIND`).
const DOUBLE_SPACE_MAX_SPACES: usize = 2;

/// What a double space writes in place of the spaces before the caret, or
/// `None` when it writes a plain space: the press must come under
/// [`DOUBLE_SPACE_WINDOW_MS`] after the plain one, and `text_before_caret`
/// must end in one to [`DOUBLE_SPACE_MAX_SPACES`] ASCII spaces after a letter,
/// number or combining mark (a code point, so a supplementary-plane Hanji and
/// POJ's U+0358 both count; punctuation, emoji, a newline or more spaces do
/// not). Full width writes `。` with no space; half width writes `. `.
pub(crate) fn double_space_period(
    text_before_caret: &str,
    millis_since_plain_space: i64,
    full_width: bool,
) -> Option<&'static str> {
    if !(0..DOUBLE_SPACE_WINDOW_MS).contains(&millis_since_plain_space) {
        return None;
    }
    let word = text_before_caret.trim_end_matches(' ');
    let spaces = text_before_caret.len() - word.len();
    if !(1..=DOUBLE_SPACE_MAX_SPACES).contains(&spaces) {
        return None;
    }
    let previous = word.chars().next_back()?;
    match previous.general_category_group() {
        GeneralCategoryGroup::Letter
        | GeneralCategoryGroup::Number
        | GeneralCategoryGroup::Mark => Some(if full_width { "。" } else { ". " }),
        _ => None,
    }
}
