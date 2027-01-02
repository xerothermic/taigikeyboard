//! Taigi typed key by key, without tones: how else the letters waiting to be written may be
//! spelled, going by where the keys were hit.

use crate::geometry::Point;
use crate::keyboard::{unit_of_letter, Keyboard, O_DOT};
use crate::run::{read, Touch};
use crate::taps::Tap;
use crate::vocabulary::Vocabulary;

/// How much less than the letters as typed another spelling must cost to be taken for them: it is
/// 150 times as likely.
pub(crate) const LEADS: f32 = 5.0;
/// A touch that costs no more than this as the key it typed lies within 0.77 spreads of its middle.
/// Where all do, each key was meant: whoever types with care gets what they typed.
const IN_THE_MIDDLE: f32 = 0.3;
/// How much more than the likeliest spelling one may cost that is offered beside it.
const WORTH_OFFERING: f32 = 4.0;
/// The most spellings offered.
const MOST_OFFERED: usize = 2;
/// The most letters for which others are offered: a list with more readings takes longer, and every
/// letter makes it longer still.
const MOST_LETTERS_WITH_OTHERS: usize = 24;
/// The most letters read. Nobody writes more in one go, and the time grows with them.
const MOST_LETTERS: usize = 64;

/// What the letters as typed cost as Taigi, apart from their touches.
mod price {
    /// The last word is not finished.
    pub const UNFINISHED: f32 = 1.0;
    /// The first letters of the syllables of a word.
    pub const ABBREVIATION: f32 = 11.0;
    /// Letters that are no run of words, such as a name: that much, and as much again for each
    /// of them.
    pub const UNSPELLED: f32 = 6.0;
    pub const UNSPELLED_LETTER: f32 = 2.5;
}

/// The Taigi words there are to write, by the letters of their readings.
#[derive(Default)]
pub struct TaigiWords {
    /// Those a swipe can write.
    pub words: Vocabulary,
    /// Those of a single key (`i`, `oo`), which no swipe writes, with their costs.
    pub of_one_key: Vec<(Box<str>, f32)>,
}

/// The least that letters cost as Taigi words typed in one run; infinite where they are none.
pub(crate) struct Cut {
    /// `whole[i]`: the first `i` of them.
    pub whole: Vec<f32>,
    /// All of them, where the last word is not finished.
    pub unfinished: f32,
}

impl Cut {
    /// All the letters, where it costs `stopping` not to finish the last word.
    pub fn all(&self, stopping: f32) -> f32 {
        let whole = self.whole.last().copied().unwrap_or(f32::INFINITY);
        whole.min(self.unfinished + stopping)
    }
}

impl TaigiWords {
    pub(crate) fn cut(&self, letters: &str) -> Cut {
        let mut whole = vec![f32::INFINITY; letters.len() + 1];
        whole[0] = 0.0;
        let mut unfinished = f32::INFINITY;
        for start in 0..letters.len() {
            if whole[start].is_infinite() {
                continue;
            }
            let rest = &letters[start..];
            let along = self.words.along(rest);
            let of_one_key = self
                .of_one_key
                .iter()
                .filter(|(word, _)| rest.starts_with(&**word))
                .map(|(word, cost)| (word.len(), *cost));
            for (length, cost) in along.words.into_iter().chain(of_one_key) {
                let end = start + length;
                whole[end] = whole[end].min(whole[start] + cost);
            }
            unfinished = unfinished.min(whole[start] + along.longer);
        }
        Cut { whole, unfinished }
    }
}

/// How else letters may be spelled.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Spellings {
    /// The spelling to take in their place, where one is that much likelier. It may end inside a
    /// word.
    pub instead: Option<String>,
    /// Others to offer beside it, or beside the letters as typed, likeliest first: whole words.
    pub beside: Vec<String>,
}

/// How else the `typed` letters may be spelled that were touched at `points`, one for each
/// character, on `keyboard`. A letter without one stands as it is.
///
/// A digit, a hyphen or a space stays where it is, and the letters on its two sides are read by
/// themselves. Letters with a tone mark among them stay as well: nobody types that by mistake.
///
/// `is_abbreviation`: they are the first letters of the syllables of a word. `otherwise`: what the
/// letters of a run cost that are no Taigi and were meant as they are, apart from their touches.
pub fn spellings(
    typed: &str,
    points: &[Option<Point>],
    is_abbreviation: bool,
    otherwise: impl Fn(&str, Place) -> f32,
    keyboard: &Keyboard,
    words: &TaigiWords,
) -> Spellings {
    let runs = runs(typed, points, keyboard);
    let letters: usize = runs.iter().map(|run| run.touches.len()).sum();
    if letters > MOST_LETTERS {
        return Spellings::default();
    }
    let meant: Vec<Meant> = runs
        .iter()
        .map(|run| {
            let place = Place {
                is_first: run.start == 0,
                is_last: run.start + run.text.len() == typed.len(),
            };
            let otherwise = otherwise(&run.letters, place);
            run.read(place.is_last, is_abbreviation, otherwise, words)
        })
        .collect();
    // The whole text with what stands in place of its runs, and `other` in place of one of them.
    let written = |other: Option<(usize, &str)>| {
        let mut text = String::with_capacity(typed.len());
        let mut end = 0;
        for (index, (run, meant)) in runs.iter().zip(&meant).enumerate() {
            let other = other.filter(|(place, _)| *place == index);
            let instead = other.map(|(_, letters)| letters);
            text.push_str(&typed[end..run.start]);
            text.push_str(instead.or(meant.instead.as_deref()).unwrap_or(run.text));
            end = run.start + run.text.len();
        }
        text + &typed[end..]
    };
    let is_replaced = meant.iter().any(|meant| meant.instead.is_some());
    let mut beside: Vec<(f32, usize, &str)> = Vec::new();
    for (index, meant) in meant.iter().enumerate() {
        let others = meant.beside.iter();
        beside.extend(others.map(|(behind, letters)| (*behind, index, letters.as_str())));
    }
    beside.sort_by(|a, b| a.0.total_cmp(&b.0));
    // The letters as typed are one of them where something else stands in their place.
    beside.truncate(if letters > MOST_LETTERS_WITH_OTHERS {
        0
    } else {
        MOST_OFFERED - usize::from(is_replaced)
    });
    Spellings {
        instead: is_replaced.then(|| written(None)),
        beside: beside
            .into_iter()
            .map(|(_, index, letters)| written(Some((index, letters))))
            .collect(),
    }
}

/// Where letters stand in all that is waiting to be written.
#[derive(Clone, Copy)]
pub struct Place {
    /// Nothing stands before them.
    pub is_first: bool,
    /// Nothing stands behind them: the last word may not be finished.
    pub is_last: bool,
}

/// The parts of `typed` that can be read.
fn runs<'a>(typed: &'a str, points: &[Option<Point>], keyboard: &Keyboard) -> Vec<Run<'a>> {
    let divides = |letter: char| letter.is_ascii_digit() || matches!(letter, '-' | ' ');
    let mut runs = Vec::new();
    let (mut start, mut rest) = (0, points);
    for part in typed.split_inclusive(divides) {
        let (of_part, behind) = rest.split_at(part.chars().count().min(rest.len()));
        runs.extend(Run::of(
            start,
            part.trim_end_matches(divides),
            of_part,
            keyboard,
        ));
        (start, rest) = (start + part.len(), behind);
    }
    runs
}

/// Letters typed without a digit, a hyphen or a space between them.
struct Run<'a> {
    /// Where it stands in the text, and how it is written there.
    start: usize,
    text: &'a str,
    /// In lower case, `oo` for `o͘`.
    letters: String,
    touches: Vec<Touch>,
    /// What the touches cost when the keys pressed were the ones meant.
    as_typed: f32,
    /// What the one of them costs that lies farthest from its key's middle.
    farthest: f32,
}

/// What a run may have been meant to write.
#[derive(Default)]
struct Meant {
    instead: Option<String>,
    /// Each with what it costs more than the likeliest spelling.
    beside: Vec<(f32, String)>,
}

impl<'a> Run<'a> {
    /// None where no touch is known, or another sign than a letter stands in `text`.
    fn of(
        start: usize,
        text: &'a str,
        points: &[Option<Point>],
        keyboard: &Keyboard,
    ) -> Option<Self> {
        let mut run = Self {
            start,
            text,
            letters: String::with_capacity(text.len()),
            touches: Vec::with_capacity(text.len()),
            as_typed: 0.0,
            farthest: 0.0,
        };
        let mut letters = text.chars().zip(points).peekable();
        while let Some((letter, &at)) = letters.next() {
            let has_dot = letters.next_if(|(next, _)| *next == '\u{0358}').is_some();
            let unit = match (letter, has_dot) {
                ('o' | 'O', true) => O_DOT,
                (_, true) => return None,
                (_, false) => unit_of_letter(letter)?,
            };
            let typed = Some(unit);
            let touch = Touch::new(&Tap { unit: typed, at }, keyboard);
            run.as_typed += touch.cost_as(unit);
            run.farthest = run.farthest.max(touch.cost_as(unit));
            run.touches.push(touch);
            run.letters.push(letter.to_ascii_lowercase());
            if has_dot {
                run.letters.push('o');
            }
        }
        run.touches.iter().any(Touch::is_placed).then_some(run)
    }

    /// `may_go_on`: the last word may not be finished.
    fn read(
        &self,
        may_go_on: bool,
        is_abbreviation: bool,
        otherwise: f32,
        words: &TaigiWords,
    ) -> Meant {
        if self.farthest <= IN_THE_MIDDLE {
            return Meant::default();
        }
        let cut = words.cut(&self.letters);
        let letters = self.touches.len() as f32;
        let unspelled = price::UNSPELLED + price::UNSPELLED_LETTER * letters;
        let mut as_typed = cut.all(f32::INFINITY).min(unspelled).min(otherwise);
        if is_abbreviation {
            as_typed = as_typed.min(price::ABBREVIATION);
        }
        if may_go_on {
            as_typed = as_typed.min(cut.unfinished + price::UNFINISHED);
        }
        as_typed += self.as_typed;

        let mut others = read(&self.touches, words);
        others.retain(|other| (other.is_finished || may_go_on) && other.letters != self.letters);
        let Some(best) = others.first() else {
            return Meant::default();
        };
        let least = best.cost.min(as_typed);
        let instead = (as_typed - best.cost > LEADS).then(|| best.letters.clone());
        let beside = others
            .iter()
            .filter(|other| {
                other.is_finished
                    && other.cost < least + WORTH_OFFERING
                    && instead.as_ref() != Some(&other.letters)
            })
            .map(|other| (other.cost - least, self.cased(&other.letters)))
            .collect();
        Meant {
            instead: instead.map(|letters| self.cased(&letters)),
            beside,
        }
    }

    /// `letters` with the capitals of the run, and with `o͘` where a key typed that.
    fn cased(&self, letters: &str) -> String {
        let has_dot = self.text.contains('\u{0358}');
        let letters = &letters.replace("oo", if has_dot { "o\u{0358}" } else { "oo" });
        let has_small = self
            .text
            .contains(|letter: char| letter.is_ascii_lowercase());
        if !self
            .text
            .starts_with(|letter: char| letter.is_ascii_uppercase())
        {
            letters.to_owned()
        } else if has_small || self.touches.len() == 1 {
            letters[..1].to_ascii_uppercase() + &letters[1..]
        } else {
            letters.to_ascii_uppercase()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::run::tests::{between, words};
    use crate::vocabulary::{Builder, Entry, WordPath};

    /// Where each key of `typed` was hit: in its middle, but for the `slips`, each the place of a
    /// character, the key it was hit towards and how far on the way there.
    fn points(typed: &str, slips: &[(usize, char, f32)]) -> Vec<Option<Point>> {
        let point = |(index, letter): (usize, char)| {
            let slip = slips.iter().find(|(place, ..)| *place == index);
            let (towards, share) = slip.map_or((letter, 0.0), |slip| (slip.1, slip.2));
            letter
                .is_ascii_alphabetic()
                .then(|| between(letter, towards, share))
        };
        typed.chars().enumerate().map(point).collect()
    }

    /// The letters can be Taigi alone.
    fn nothing_else(_: &str, _: Place) -> f32 {
        f32::INFINITY
    }

    fn spelled(typed: &str, slips: &[(usize, char, f32)], list: &[(&str, f32)]) -> Spellings {
        let points = points(&typed.to_ascii_lowercase(), slips);
        let keyboard = Keyboard::of_a_phone();
        spellings(typed, &points, false, nothing_else, &keyboard, &words(list))
    }

    fn instead(typed: &str, slips: &[(usize, char, f32)], list: &[(&str, f32)]) -> Option<String> {
        spelled(typed, slips, list).instead
    }

    const WORDS: &[(&str, f32)] = &[("taigi", 9.0), ("kau", 7.0), ("gua", 4.0)];
    /// The `u` of `kau` hit towards the `y`, which is in no word here: too far from its middle for
    /// everything to be taken as typed.
    const U_OFF_ITS_MIDDLE: (usize, char, f32) = (2, 'y', 0.35);

    // trace: a third of the way to the next key is 0.87 spreads, a quarter 0.66.
    #[test]
    fn keys_hit_near_their_middle_were_meant() {
        let list = [("kau", 12.0), ("lau", 1.0)];
        for near in [&[][..], &[(0, 'l', 0.25), (2, 'y', 0.25)]] {
            assert_eq!(spelled("kau", near, &list), Spellings::default());
            assert_eq!(spelled("ksu", near, &list), Spellings::default());
        }
        let farther = spelled("kau", &[(0, 'l', 0.33)], &list);
        assert_eq!(farther.instead.as_deref(), Some("lau"));
    }

    #[test]
    fn beside_a_long_text_nothing_is_offered() {
        let near_t = [(0, 't', 0.45)];
        let (kau, near) = ("kau".repeat(6), [(0, 't', 0.45), (4, 'h', 0.5)]);
        let list = [("taigi", 9.0), ("taihi", 9.1), ("kau", 7.0)];
        assert_eq!(spelled("raigi", &near, &list).beside, ["taihi"]);
        let long = spelled(&format!("raigi{kau}"), &near_t, &list);
        assert_eq!(long.instead, Some(format!("taigi{kau}")));
        let longer = spelled(&format!("raigi{kau}kau"), &near, &list);
        assert_eq!(longer.instead, Some(format!("taigi{kau}kau")));
        assert_eq!(longer.beside, [""; 0]);
    }

    #[test]
    fn a_key_hit_beside_the_one_meant_is_put_right() {
        let near_t = [(0, 't', 0.45)];
        assert_eq!(instead("raigi", &near_t, WORDS).as_deref(), Some("taigi"));
        let near_t = [(3, 't', 0.45)];
        let several = instead("guaraigikau", &near_t, WORDS);
        assert_eq!(several.as_deref(), Some("guataigikau"));
    }

    // trace: `k` and `l` are neighbours. In the middle of `k` the word `lau` costs 3.46 for the
    // touch; halfway both cost the same, and the words decide: `kau` 12 against `lau` 8, then 6.
    #[test]
    fn letters_that_are_a_word_stay_unless_another_is_far_likelier() {
        let middle = spelled("kau", &[U_OFF_ITS_MIDDLE], &[("kau", 12.0), ("lau", 6.0)]);
        assert_eq!(middle.instead, None);
        assert_eq!(middle.beside, ["lau"], "it is offered");
        let between = [(0, 'l', 0.5)];
        let likelier = spelled("kau", &between, &[("kau", 12.0), ("lau", 8.0)]);
        assert_eq!(likelier.instead, None);
        assert_eq!(likelier.beside, ["lau"]);
        let far_likelier = spelled("kau", &between, &[("kau", 12.0), ("lau", 6.0)]);
        assert_eq!(far_likelier.instead.as_deref(), Some("lau"));
        assert_eq!(far_likelier.beside, [""; 0], "it stands in already");
    }

    // trace: `kau` 9, unfinished `kaunn` 9 + 1, no words at all 6 + 3 × 2.5.
    #[test]
    fn letters_that_begin_a_word_stay_at_the_end_only() {
        let list = [("kaunn", 9.0), ("lau", 4.0), ("i", 3.0)];
        let between = [(0, 'l', 0.5)];
        assert_eq!(instead("kau", &[U_OFF_ITS_MIDDLE], &list), None);
        assert_eq!(
            instead("kau-i", &between, &list).as_deref(),
            Some("lau-i"),
            "nothing follows `kau` before the hyphen"
        );
    }

    #[test]
    fn the_spelling_that_stands_in_may_end_inside_a_word() {
        let near_t = [(3, 't', 0.45)];
        let found = spelled("guaraig", &near_t, WORDS);
        assert_eq!(found.instead.as_deref(), Some("guataig"));
        assert_eq!(found.beside, [""; 0], "only whole words are offered");
        assert_eq!(instead("guaraig-", &near_t, WORDS), None);
    }

    #[test]
    fn digits_hyphens_and_spaces_stay_where_they_are() {
        let list = [("tai", 5.0), ("gi", 5.0), ("gua", 4.0), ("i", 4.0)];
        let near_t = [(0, 't', 0.45)];
        for (typed, meant) in [
            ("rai5-gi2", "tai5-gi2"),
            ("rai gi", "tai gi"),
            ("rai--i", "tai--i"),
            ("rai5gi2gua", "tai5gi2gua"),
        ] {
            assert_eq!(instead(typed, &near_t, &list).as_deref(), Some(meant));
        }
        let both = [(0, 't', 0.45), (5, 'g', 0.45)];
        let found = instead("rai5-hi2", &both, &list);
        assert_eq!(found.as_deref(), Some("tai5-gi2"));
        // No word goes on behind one of them.
        assert_eq!(instead("rai-gi", &near_t, WORDS), None);
    }

    #[test]
    fn capitals_stay() {
        let near_t = [(0, 't', 0.45)];
        assert_eq!(instead("Raigi", &near_t, WORDS).as_deref(), Some("Taigi"));
        assert_eq!(instead("RAIGI", &near_t, WORDS).as_deref(), Some("TAIGI"));
        let list = [("lau", 3.0), ("i", 3.0)];
        let near_i = [(0, 'i', 0.5), (1, 'l', 0.5)];
        assert_eq!(instead("Okau", &near_i, &list).as_deref(), Some("Ilau"));
        assert_eq!(instead("O", &near_i, &list).as_deref(), Some("I"));
    }

    #[test]
    fn letters_without_a_touch_stay() {
        let keyboard = Keyboard::of_a_phone();
        let list = words(&[("taigi", 3.0), ("gi", 3.0)]);
        let read = |points: &[_]| spellings("raihi", points, false, nothing_else, &keyboard, &list);
        let near = points("raihi", &[(0, 't', 0.45), (3, 'g', 0.45)]);
        assert_eq!(read(&near).instead.as_deref(), Some("taigi"));
        assert_eq!(read(&[None; 5]), Spellings::default());
        let without_first = [&[None], &near[1..]].concat();
        assert_eq!(read(&without_first), Spellings::default());
    }

    // A tone mark or another sign is no slip: its letters stay, those behind a hyphen are read.
    #[test]
    fn letters_with_a_sign_among_them_stay() {
        let list = [("tai", 3.0), ("gi", 3.0)];
        let near = [(0, 't', 0.45), (4, 'g', 0.45)];
        assert_eq!(instead("râi", &near, &list), None);
        assert_eq!(instead("raⁿ", &near, &list), None);
        let behind = instead("râi-hi", &near, &list);
        assert_eq!(behind.as_deref(), Some("râi-gi"));
    }

    #[test]
    fn the_o_dot_of_a_key_stays_one() {
        let mut builder = Builder::with_capacity(1);
        builder.add(Entry {
            path: WordPath::of_letters_with_o_dot_key("tshoo").expect("a word with the key"),
            cost: 3.0,
            written: None,
        });
        let words = TaigiWords {
            words: builder.finish(),
            ..TaigiWords::default()
        };
        let typed = "tsgo\u{0358}";
        let mut points = points("tsgo", &[(2, 'h', 0.45)]);
        points[3] = None;
        points.push(None);
        let found = spellings(
            typed,
            &points,
            false,
            nothing_else,
            &Keyboard::of_a_phone(),
            &words,
        );
        assert_eq!(found.instead.as_deref(), Some("tsho\u{0358}"));
    }

    // trace: `s` for `a` is a neighbour: 4 + 3.46 for `kau` against 6 + 3 × 2.5 for letters that
    // are no words, and 11 for the first letters of a word's syllables.
    #[test]
    fn the_first_letters_of_syllables_stay() {
        let keyboard = Keyboard::of_a_phone();
        let list = words(&[("kau", 4.0)]);
        let read = |is_abbreviation| {
            spellings(
                "ksu",
                &points("ksu", &[U_OFF_ITS_MIDDLE]),
                is_abbreviation,
                nothing_else,
                &keyboard,
                &list,
            )
        };
        assert_eq!(read(false).instead.as_deref(), Some("kau"));
        assert_eq!(read(true).instead, None);
        assert_eq!(read(true).beside, ["kau"]);
    }

    #[test]
    fn no_more_than_two_are_offered() {
        let list = [("lau", 6.0), ("jau", 6.1), ("kai", 6.3), ("lai", 5.0)];
        let whole = [("kau", 8.0)].into_iter().chain(list).collect::<Vec<_>>();
        let offered = spelled("kau", &[U_OFF_ITS_MIDDLE], &whole).beside;
        assert_eq!(offered, ["lau", "jau"]);
        let found = spelled("kau", &[(0, 'l', 0.5)], &list);
        assert_eq!(found.instead.as_deref(), Some("lau"));
        assert_eq!(found.beside.len(), 1, "the letters as typed are the second");
    }

    #[test]
    fn a_text_nobody_types_in_one_go_is_not_read() {
        let near_t: Vec<_> = (0..13).map(|word| (word * 5, 't', 0.45)).collect();
        let read = |words: usize| instead(&"raigi".repeat(words), &near_t, WORDS);
        assert_eq!(read(12), Some("taigi".repeat(12)), "60 letters");
        assert_eq!(read(13), None, "65 letters");
    }
}
