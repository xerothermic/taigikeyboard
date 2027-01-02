//! English words among Taigi ones.
//!
//! In a Taigi input mode the letters waiting to be written may be an English word: nobody changes
//! the language of the keyboard for one word. What they cost as Taigi, cut into the words of the
//! dictionary, is weighed against what their touches cost as an English word
//! ([`taps`](crate::taps)), and changing the language has its price. A swipe is read as the words
//! of both languages at the same price ([`swipe`](crate::swipe)).

use crate::reading::{joined, ranked, ranked_beside, Reading};
use crate::swipe::worth_showing;
use crate::taigi::{Cut, TaigiWords, LEADS};
use crate::taps::{
    correction, costs, same_keys, slip, Costs, Run, Touches, Typed, Words, APOSTROPHES, MOST_TAPS,
    STOPPED, UNLISTED,
};

/// What it takes to read letters as the one language or the other, as −ln p. Fitted so that what
/// is typed in Taigi comes out as if there were no English (`docs/engine/touch.md`).
mod price {
    /// An English word where none stands before it: one word in ninety.
    pub const CHANGE: f32 = 4.5;
    /// An English word right after another.
    pub const GO_ON: f32 = 2.0;
    /// The least an English word costs where none stands before it. Single words that find their
    /// way into Taigi are `app` and `meeting`, not `the` and `of`, common as those are in English.
    pub const COMMONEST: f32 = 5.5;
    /// A Taigi word that is not finished when the letters end.
    pub const UNFINISHED: f32 = 6.0;
    /// Taigi with a capital behind the first letter.
    pub const CAPITALS: f32 = 8.0;
    /// A Taigi word by the first letters of its syllables (`tg`, 台語): one word in twenty.
    pub const ABBREVIATED: f32 = 3.0;
    /// Taigi that the letters spell no other way either (`app`, 壓迫).
    pub const UNSPELLED: f32 = 15.0;
    /// Taigi with a slip in it. A space writes no more of it than the words in front of the slip,
    /// so that it comes first only where the letters are hardly an English word.
    pub const SLIPPED: f32 = 8.0;
}

/// An English word that is said in Taigi as well: it takes no change of language. Who types it
/// hardly ever means 惡 or 屋 alone.
const TAIGI_TOO: &str = "ok";

/// An English word among the Taigi candidates stands in front of those that are less likely than
/// itself: how often the one in the second place, and the one in the third, is what was meant.
const PLACES: [f32; 2] = [0.09, 0.034];
/// How likely it must be to be shown there at all.
const WORTH_SHOWING: f32 = 0.003;
/// The same for a listed word that the letters spell, and its place where it is less likely than
/// the others must be: behind the first five candidates, of which one is meant 95 times in a
/// hundred.
const SPELLED_WORTH_SHOWING: f32 = 0.0001;
const FAR_PLACE: usize = 5;
/// How likely a word must be behind an English one that comes first, and how many are shown
/// there.
const WORTH_SHOWING_TOO: f32 = 0.03;
const MOST_TOO: usize = 2;
/// How much more than an English word Taigi with a slip in it may cost and still be weighed
/// against it: it is meant once in twenty times.
const WORTH_WEIGHING: f32 = 3.0;
/// So few letters with a number are a name (`mp3`, `h2o`), not a syllable with a slip in it.
const SHORT_NAME: usize = 3;
/// How many of the words a swipe may mean are English at most, and how likely they must be.
const MOST_SWIPED: usize = 2;
const WORTH_SWIPING: f32 = 0.01;

/// What an English word costs among Taigi ones that costs `cost` among English ones.
fn among_taigi(cost: f32, follows_english: bool) -> f32 {
    at_most_as_common(cost, follows_english) + changing(follows_english)
}

/// What an English word costs by itself in a Taigi input mode: see `price::COMMONEST`.
pub fn at_most_as_common(cost: f32, follows_english: bool) -> f32 {
    if follows_english {
        cost
    } else {
        cost.max(price::COMMONEST)
    }
}

/// What it costs that a word is English there, as −ln p.
pub fn changing(follows_english: bool) -> f32 {
    if follows_english {
        price::GO_ON
    } else {
        price::CHANGE
    }
}

/// What `letters` cost at least in a Taigi input mode where there is English in them, apart from
/// their touches: as an English word, listed or not, or as Taigi words with one typed on to them;
/// where they may end inside a word (`may_go_on`), as the beginning of such a word too.
pub fn cost_of_letters(
    letters: &str,
    follows_english: bool,
    may_go_on: bool,
    taigi: &TaigiWords,
    words: &Words,
) -> f32 {
    if letters == TAIGI_TOO {
        return words.find(letters).map_or(f32::INFINITY, |(_, cost)| cost);
    }
    let behind_taigi = taigi
        .cut(letters)
        .with_english_behind(letters, may_go_on, words);
    cost_of_word(letters, follows_english, may_go_on, words).min(behind_taigi)
}

/// What `letters` cost as one English word.
fn cost_of_word(letters: &str, follows_english: bool, may_go_on: bool, words: &Words) -> f32 {
    let unlisted =
        UNLISTED + words.english.spelling.cost(letters, true) + changing(follows_english);
    let listed = words.find(letters).map(|(_, cost)| cost);
    let begun = may_go_on.then(|| words.english.words.along(letters).longer + STOPPED);
    let listed = listed.into_iter().chain(begun);
    listed
        .map(|cost| among_taigi(cost, follows_english))
        .fold(unlisted, f32::min)
}

impl TaigiWords {
    /// What the word of this `reading` costs by the first letters of its syllables; infinite where
    /// there is none.
    fn abbreviated(&self, reading: &str) -> f32 {
        let costs = self.words.spelled(reading).map(|(_, cost)| cost);
        costs.fold(f32::INFINITY, f32::min) + price::ABBREVIATED
    }

    /// What `letters`, which are no Taigi, cost as Taigi with slips in it, as far as that matters
    /// beside what they cost `as_english`.
    fn nearly(&self, letters: &str, touches: &Touches, as_english: &Costs) -> f32 {
        let most = least(as_english, |_| true) + WORTH_WEIGHING;
        let mut run = Run::new(touches, &self.words, most);
        for start in 0..letters.len() {
            for (word, cost) in &self.of_one_key {
                if letters[start..].starts_with(&**word) {
                    let end = start + word.len();
                    let touched = touches.as_typed(start..end);
                    run.whole[end] = run.whole[end].min(run.whole[start] + cost + touched);
                }
            }
            run.go_on_from(start);
        }
        let cut = Cut {
            whole: run.whole,
            unfinished: run.unfinished,
        };
        cut.all(price::UNFINISHED)
    }
}

impl Cut {
    /// All the letters as Taigi words with an English one typed on to them, or with the beginning of
    /// one where they may end inside it (`may_go_on`).
    fn with_english_behind(&self, letters: &str, may_go_on: bool, words: &Words) -> f32 {
        (1..letters.len())
            .filter(|&end| self.whole[end].is_finite())
            .map(|end| {
                let word = cost_of_word(&letters[end..], false, may_go_on, words);
                self.whole[end] + slip::NO_SPACE + word
            })
            .fold(f32::INFINITY, f32::min)
    }
}

/// The letters waiting to be written, and what is known of them.
pub struct Pending<'a> {
    /// The letters with their touches, none for a digit or a hyphen among them. The word before
    /// them only where that is an English one.
    pub typed: &'a Typed<'a>,
    /// Whether there is a Taigi candidate for all of them.
    pub has_taigi: bool,
    /// The letters of the first one's reading, where only those its syllables begin with were
    /// typed (`taigi` for `tg`).
    pub abbreviated: Option<&'a str>,
    /// Whether that one stays in front of every English word.
    pub keeps_taigi: bool,
    /// Whether the first candidate is for other letters: the keys may have been hit beside the ones
    /// meant, and [`cost_of_letters`] spoke against these too ([`taigi`](crate::taigi)).
    pub is_respelled: bool,
    /// Whether a word may be written in place of letters that are nearly it. Without, a listed one
    /// still gets its capitals.
    pub corrects: bool,
}

/// An English word to show among the Taigi candidates.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Offer {
    /// The word as it is to be written.
    pub text: String,
    /// How many candidates stand in front of it. With none a space writes it.
    pub place: usize,
}

/// The English words to show for letters typed in a Taigi input mode, by their places.
///
/// Letters that cannot be Taigi are English, whether a list has them or not; where they are
/// nearly a listed word, that is written. Where they are rather Taigi with a slip in it, or with
/// an English word typed on to it, they come right behind the first Taigi candidate. Of letters
/// that may be Taigi only a listed word is taken for English, where it is the likelier of the
/// two, and it is never mended.
pub fn offers(pending: &Pending, taigi: &TaigiWords, words: &Words) -> Vec<Offer> {
    let typed = pending.typed;
    let letters = typed.text.to_ascii_lowercase().replace(APOSTROPHES, "");
    if letters.is_empty() || letters.len() > MOST_TAPS {
        return Vec::new();
    }
    // No Taigi has an apostrophe in it (`it's`).
    let no_taigi = TaigiWords::default();
    let (taigi, has_taigi) = if typed.text.contains(APOSTROPHES) {
        (&no_taigi, false)
    } else {
        (taigi, pending.has_taigi)
    };
    if !letters.bytes().all(|letter| letter.is_ascii_lowercase()) {
        let as_typed = |place| Offer {
            text: typed.text.to_owned(),
            place,
        };
        let place = place_with_signs(typed, &letters, has_taigi, taigi, words)
            .map(|place| place.max(usize::from(pending.is_respelled)));
        return place.map(as_typed).into_iter().collect();
    }
    let cut = taigi.cut(&letters);
    let abbreviated = pending.abbreviated.filter(|_| has_taigi);
    let abbreviated = abbreviated.map_or(f32::INFINITY, |reading| taigi.abbreviated(reading));
    let as_taigi = |stopping: f32| match cut.all(stopping).min(abbreviated) {
        cost if cost.is_infinite() && has_taigi => price::UNSPELLED,
        cost => cost,
    };
    let may_be_taigi = as_taigi(0.0).is_finite();
    // Every Taigi word starts with one letter, which says nothing for English.
    if letters.len() == 1 && may_be_taigi && typed.previous.is_empty() {
        return Vec::new();
    }
    let touched = typed.touches.as_typed(0..letters.len()) + capitals(typed.text);
    // What is being typed if it is not one English word, finished or not.
    let otherwise = if may_be_taigi {
        as_taigi(0.0) + touched
    } else {
        cut.with_english_behind(&letters, false, words) + touched
    };

    // At the lower price of the two: a word that is only worth a far place is found as well.
    let among_english = otherwise - price::GO_ON;
    let (whole, begun) = costs(typed, true, Some(among_english), words);
    let (whole, begun) = (priced(whole, typed, words), priced(begun, typed, words));
    let is_listed = words.find(&letters).is_some();
    let nearly_taigi = if may_be_taigi {
        f32::INFINITY
    } else {
        taigi.nearly(&letters, typed.touches, &whole) + capitals(typed.text)
    };
    let written = written(pending, &whole, may_be_taigi, nearly_taigi, words);
    let as_english = least(&whole, |text| same_keys(text, &written));
    let is_english = if may_be_taigi {
        is_listed && letters.len() > 1 && as_english < as_taigi(price::UNFINISHED) + touched
    } else {
        // Where a space writes the Taigi without its slip, the two weigh alike.
        let slipped = match pending.is_respelled {
            false => price::SLIPPED,
            true if same_keys(&written, typed.text) => LEADS,
            true => 0.0,
        };
        as_english < otherwise.min(nearly_taigi + slipped)
    };

    let mut others = ranked_beside(begun, otherwise.min(nearly_taigi));
    let listed = words.find(&letters).filter(|(text, _)| typed.is(text));
    for other in &mut others {
        let listed = listed.iter().filter(|_| typed.is(&other.text));
        let text = listed.map(|(text, _)| text).next();
        other.text = cased(text.unwrap_or(&other.text), typed.text);
    }
    let written = cased(&written, typed.text);
    if !may_be_taigi {
        // Taigi with a slip in it still comes first, as do the words in front of an English one.
        let taigi = (!is_english).then_some(0);
        in_a_row(written, Some(typed.text), others, taigi)
    } else if is_english && !pending.keeps_taigi && !pending.is_respelled {
        in_a_row(written, Some(typed.text), others, Some(1))
    } else {
        let shown = among(others, Some(&letters), is_listed);
        shown.into_iter().collect()
    }
}

/// The place of `text`, letters with digits or hyphens among them, if it may be English. In Taigi
/// those are tones and the ends of syllables: it is none where a run of letters between them is
/// none (`mp3`, `t-shirt`), and no more than there is a slip in it. Otherwise all the letters
/// together may still be a listed word that is likelier than the several they are in Taigi
/// (`e-mail`).
fn place_with_signs(
    typed: &Typed,
    text: &str,
    has_taigi: bool,
    taigi: &TaigiWords,
    words: &Words,
) -> Option<usize> {
    let is_digit = |letter: char| letter.is_ascii_digit();
    let is_sign = |letter: char| is_digit(letter) || letter == '-';
    if !text
        .chars()
        .all(|letter| letter.is_ascii_lowercase() || is_sign(letter))
    {
        return None;
    }
    let (before, last) = text.rsplit_once(is_sign).unwrap_or(("", text));
    let before = before.split(is_sign).map(|run| taigi.cut(run));
    let as_taigi = before.map(|cut| cut.all(f32::INFINITY)).sum::<f32>()
        + taigi.cut(last).all(price::UNFINISHED);
    let letters: String = text.split(is_sign).collect();
    if as_taigi.is_finite() {
        let along = taigi.words.along(&letters).words;
        let is_one_word = letters.len() == 1 || along.iter().any(|word| word.0 == letters.len());
        let listed = words.find(&letters).filter(|_| !is_one_word);
        return listed
            .is_some_and(|(_, cost)| among_taigi(cost, false) < as_taigi)
            .then_some(0);
    }
    if has_taigi {
        return None;
    }
    if text.contains(is_digit) && letters.len() <= SHORT_NAME {
        return Some(0);
    }
    let word = Typed {
        text: &letters,
        ..*typed
    };
    // It goes on nowhere, and a word with much wrong about it is none: looking for those as well
    // would take longer with every key of a long run.
    let (as_english, _) = costs(&word, false, Some(f32::INFINITY), words);
    let as_english = priced(as_english, &word, words);
    let nearly_taigi = taigi.nearly(&letters, word.touches, &as_english) + capitals(typed.text);
    let is_english = least(&as_english, |_| true) < nearly_taigi + price::SLIPPED;
    Some(usize::from(!is_english))
}

/// How the letters are written if they are English: as typed, or as the listed word they are or
/// are nearly.
fn written(
    pending: &Pending,
    as_english: &Costs,
    may_be_taigi: bool,
    nearly_taigi: f32,
    words: &Words,
) -> String {
    let typed = pending.typed;
    let mends = pending.corrects && !may_be_taigi;
    let readings = ranked_beside(as_english.iter().cloned(), nearly_taigi);
    let is_allowed = |word: &String| match pending.corrects {
        true => mends || same_keys(word, typed.text),
        false => typed.is(word),
    };
    correction(typed, &readings, words)
        .filter(is_allowed)
        .unwrap_or_else(|| typed.text.to_owned())
}

/// What capitals behind the first letter say against Taigi.
fn capitals(text: &str) -> f32 {
    if text.chars().skip(1).any(char::is_uppercase) {
        price::CAPITALS
    } else {
        0.0
    }
}

/// English words at what they cost among Taigi ones.
fn priced(costs: Costs, typed: &Typed, words: &Words) -> Costs {
    let price = |text: &str| {
        let letters: String = text.chars().filter(char::is_ascii_alphabetic).collect();
        let letters = letters.to_ascii_lowercase();
        if letters == TAIGI_TOO {
            return 0.0;
        }
        let listed = words.find(&letters);
        // No word that is in no list is too common.
        let cost = listed.map_or(price::COMMONEST, |(_, cost)| cost);
        among_taigi(cost, !typed.previous.is_empty()) - cost
    };
    costs
        .into_iter()
        .map(|(cost, text)| (cost + price(&text), text))
        .collect()
}

/// What the cheapest of the words that `is_meant` costs.
fn least(costs: &Costs, is_meant: impl Fn(&str) -> bool) -> f32 {
    costs
        .iter()
        .filter(|(_, text)| is_meant(text))
        .map(|(cost, _)| *cost)
        .fold(f32::INFINITY, f32::min)
}

/// `written`, what was `typed`, where that is something else, and the likely ones of `others`,
/// one behind the other, with the first Taigi candidate at the place `taigi` among them.
fn in_a_row(
    written: String,
    typed: Option<&str>,
    others: Vec<Reading>,
    taigi: Option<usize>,
) -> Vec<Offer> {
    let mut texts = vec![written];
    texts.extend(typed.filter(|&typed| typed != texts[0]).map(str::to_owned));
    let most = texts.len() + MOST_TOO;
    for other in others {
        let is_likely = other.probability >= WORTH_SHOWING_TOO;
        if is_likely && texts.len() < most && !texts.contains(&other.text) {
            texts.push(other.text);
        }
    }
    let texts = texts.into_iter().enumerate();
    texts
        .map(|(index, text)| Offer {
            text,
            place: index + usize::from(taigi.is_some_and(|taigi| index >= taigi)),
        })
        .collect()
}

/// One of `english` in its place among the Taigi candidates, if it is likely enough: the word the
/// `letters` are rather than one they may become, else the likeliest.
fn among(mut english: Vec<Reading>, letters: Option<&str>, is_listed: bool) -> Option<Offer> {
    let is_typed = |word: &Reading| letters.is_some_and(|letters| same_keys(&word.text, letters));
    english.retain(|word| {
        let is_spelled = is_listed && is_typed(word) && word.probability >= SPELLED_WORTH_SHOWING;
        is_spelled || word.probability >= WORTH_SHOWING
    });
    let shown = english.iter().position(is_typed).unwrap_or(0);
    let shown = english.into_iter().nth(shown)?;
    Some(Offer {
        place: place(shown.probability),
        text: shown.text,
    })
}

/// The place of an English word that is this likely, where Taigi comes first.
fn place(probability: f32) -> usize {
    if probability < WORTH_SHOWING {
        return FAR_PLACE;
    }
    1 + PLACES.iter().filter(|&&other| probability < other).count()
}

/// `word` in the case it was typed in: with a capital for `Teh`, in capitals for `TEH`. Its own
/// capitals stay (`iPhone`).
fn cased(word: &str, typed: &str) -> String {
    let mut letters = typed.chars().filter(|letter| letter.is_alphabetic());
    if !letters.next().is_some_and(char::is_uppercase) {
        return word.to_owned();
    }
    let mut rest = letters.peekable();
    if rest.peek().is_some() && rest.all(char::is_uppercase) {
        return word.to_uppercase();
    }
    let mut characters = word.chars();
    match characters.next() {
        Some(first) if !word.contains(char::is_uppercase) => {
            first.to_uppercase().chain(characters).collect()
        }
        _ => word.to_owned(),
    }
}

/// A word a swipe may mean.
#[derive(Clone, Debug, PartialEq)]
pub struct Swiped {
    /// The word, and how likely it is among the words of both languages.
    pub reading: Reading,
    /// Whether it is an English one in a Taigi input mode.
    pub is_english: bool,
}

/// What a swipe may mean where only one language is read, likeliest first: see [`worth_showing`].
pub fn swiped_alone(costs: Costs, always: usize, limit: usize) -> Vec<Swiped> {
    let readings = worth_showing(ranked(costs), always, limit).into_iter();
    let alone = |reading| Swiped {
        reading,
        is_english: false,
    };
    readings.map(alone).collect()
}

/// What a swipe may mean, likeliest first: of `taigi` what is worth showing, at most `limit`, as
/// if there were no English, and a few words of `english` with them. Both are weighed
/// ([`swipe::weigh`](crate::swipe::weigh)), and the English ones cost what [`changing`] the
/// language does on top.
pub fn swiped(taigi: Costs, english: Costs, limit: usize) -> Vec<Swiped> {
    let as_taigi = joined(taigi.iter().map(|(cost, _)| *cost));
    let english = ranked_beside(english, as_taigi);
    // A little below zero by rounding, it would turn their order round.
    let is_english: f32 = english.iter().map(|word| word.probability).sum();
    let is_taigi = (1.0 - is_english).max(0.0);
    let taigi = worth_showing(ranked(taigi), 1, limit)
        .into_iter()
        .map(|word| Swiped {
            reading: Reading {
                probability: word.probability * is_taigi,
                ..word
            },
            is_english: false,
        });
    let english = english
        .into_iter()
        .take_while(|word| word.probability >= WORTH_SWIPING)
        .take(MOST_SWIPED)
        .map(|reading| Swiped {
            reading,
            is_english: true,
        });
    let mut all: Vec<Swiped> = taigi.chain(english).collect();
    all.sort_by(|a, b| b.reading.probability.total_cmp(&a.reading.probability));
    all
}

/// The English words to show for a word that was swiped, by their places: those among `readings`,
/// which are what [`swiped`] gave.
pub fn offers_of_swipe(readings: Vec<Swiped>) -> Vec<Offer> {
    let mut readings = readings.into_iter().peekable();
    let first = readings.next_if(|first| first.is_english);
    let others = readings.filter(|word| word.is_english);
    let others = others.map(|word| word.reading).collect();
    match first {
        Some(first) => in_a_row(first.reading.text, None, others, Some(1)),
        None => among(others, None, false).into_iter().collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::english::own_words;
    use crate::taps::tests::{english, touches};
    use crate::vocabulary::tests::vocabulary;
    use crate::vocabulary::Vocabulary;

    /// Letters typed in a Taigi mode whose only words are `taigi`.
    struct Case<'a> {
        taigi: &'a [(&'a str, f32)],
        of_one_key: &'a [(&'a str, f32)],
        /// The user's own English words.
        own: &'a [&'a str],
        previous: &'a str,
        has_taigi: bool,
        abbreviated: Option<&'a str>,
        keeps_taigi: bool,
        corrects: bool,
    }

    const NO_TAIGI: Case = Case {
        taigi: &[],
        of_one_key: &[],
        own: &[],
        previous: "",
        has_taigi: false,
        abbreviated: None,
        keeps_taigi: false,
        corrects: true,
    };

    impl Case<'_> {
        fn offers(&self, typed: &str) -> Vec<(String, usize)> {
            let words = Words {
                english: &english(),
                own: &own_words(self.own.iter().copied()),
                learned: &Vocabulary::default(),
            };
            let one_key = self.of_one_key.iter();
            let taigi = TaigiWords {
                words: vocabulary(self.taigi),
                of_one_key: one_key.map(|&(word, cost)| (word.into(), cost)).collect(),
            };
            let letters = typed.replace(|sign: char| sign.is_ascii_digit() || sign == '-', "");
            let pending = Pending {
                typed: &Typed {
                    text: typed,
                    touches: &touches(&letters, None),
                    previous: self.previous,
                    known_as: "",
                },
                has_taigi: self.has_taigi,
                abbreviated: self.abbreviated,
                is_respelled: false,
                keeps_taigi: self.keeps_taigi,
                corrects: self.corrects,
            };
            let offers = offers(&pending, &taigi, &words).into_iter();
            offers.map(|offer| (offer.text, offer.place)).collect()
        }

        /// The word a space writes, where it is an English one.
        fn first(&self, typed: &str) -> Option<String> {
            let first = self.offers(typed).into_iter().next();
            first.filter(|(_, place)| *place == 0).map(|(text, _)| text)
        }
    }

    /// What `word` of the English list costs there.
    fn listed(word: &str) -> f32 {
        let none = Vocabulary::default();
        let words = Words {
            english: &english(),
            own: &none,
            learned: &none,
        };
        words.find(word).unwrap().1
    }

    /// What the letters cost as the likeliest English word that they may be.
    fn as_english(letters: &str) -> f32 {
        let words = Words {
            english: &english(),
            own: &Vocabulary::default(),
            learned: &Vocabulary::default(),
        };
        let touches = touches(letters, None);
        let typed = Typed {
            text: letters,
            touches: &touches,
            previous: "",
            known_as: "",
        };
        let (whole, _) = costs(&typed, true, None, &words);
        least(&priced(whole, &typed, &words), |_| true)
    }

    #[test]
    fn letters_that_cannot_be_taigi_are_english() {
        let he = Case {
            taigi: &[("he", 4.0), ("gi", 4.0)],
            ..NO_TAIGI
        };
        assert_eq!(he.offers("hello"), [("hello".to_owned(), 0)]);
        // In no list: as typed.
        assert_eq!(he.offers("xkcd"), [("xkcd".to_owned(), 0)]);
        // As the list writes it, and as typed one tap away.
        let england = [("England".to_owned(), 0), ("england".to_owned(), 1)];
        assert_eq!(he.offers("england"), england);
        assert_eq!(he.first("dont").as_deref(), Some("don't"));
    }

    #[test]
    fn a_slip_in_an_english_word_is_mended_only_where_that_is_wanted() {
        let mended = NO_TAIGI.offers("helko");
        assert_eq!(mended[..2], [("hello", 0), ("helko", 1)].map(owned));
        let kept = Case {
            corrects: false,
            ..NO_TAIGI
        };
        let offered = kept.offers("helko");
        assert_eq!(offered[..2], [("helko", 0), ("hello", 1)].map(owned));
        assert_eq!(kept.first("dont").as_deref(), Some("dont"));
        assert_eq!(kept.first("england").as_deref(), Some("England"));
    }

    fn owned((text, place): (&str, usize)) -> (String, usize) {
        (text.to_owned(), place)
    }

    /// `helko` is as near to a Taigi word with a `j` in it.
    #[test]
    fn a_slip_may_be_one_in_taigi() {
        let even = among_taigi(listed("hello"), false);
        let near = |cost: f32| {
            let offers = |taigi: &[(&str, f32)]| Case { taigi, ..NO_TAIGI }.offers("helko");
            let one = offers(&[("heljo", cost)]);
            // So it is to two of them typed in one run.
            assert_eq!(one, offers(&[("hel", cost / 2.0), ("jo", cost / 2.0)]));
            one
        };
        assert_eq!(
            near(even + 5.0)[..2],
            [("hello", 0), ("helko", 1)].map(owned)
        );
        assert_eq!(near(even), [("helko", 1), ("hello", 2)].map(owned));
    }

    /// `o` stands beside `i` as `k` does beside `l`.
    #[test]
    fn a_word_in_no_list_may_be_taigi_with_a_slip_in_it() {
        let slip = as_english("helko") - as_english("hello");
        assert!(slip > 0.0);
        let even = as_english("taogi") - slip - price::SLIPPED;
        for (word, stopped) in [("taigi", 0.0), ("taigibun", price::UNFINISHED)] {
            let offers = |cost: f32| {
                let taigi = &[(word, cost - stopped)];
                Case { taigi, ..NO_TAIGI }.offers("taogi")
            };
            assert_eq!(offers(even + 0.5), [owned(("taogi", 0))]);
            assert_eq!(offers(even - 0.5), [owned(("taogi", 1))]);
        }
    }

    #[test]
    fn of_letters_that_may_be_both_the_likelier_word_comes_first() {
        let even = among_taigi(listed("ten"), false);
        let first = |cost: f32| {
            let taigi = &[("ten", cost)];
            Case { taigi, ..NO_TAIGI }.offers("ten")
        };
        let english = first(even + 0.5);
        assert_eq!(english[0], owned(("ten", 0)));
        // The first Taigi candidate comes next.
        assert!(english[1..].iter().all(|(_, place)| *place > 1));
        // e^-0.5 : 1, far more than the second candidate is likely to be meant.
        assert_eq!(first(even - 0.5), [owned(("ten", 1))]);
        // e^-3 and e^-4: behind the second, and behind the third.
        assert_eq!(first(even - 3.0), [owned(("ten", 2))]);
        assert_eq!(first(even - 4.0), [owned(("ten", 3))]);
        // Not likely, but a listed word: out of the way.
        for less in [6.0, 9.0] {
            assert_eq!(first(even - less), [owned(("ten", 5))]);
        }
        assert_eq!(first(even - 10.0), []);
    }

    /// Two letters are likelier to be any abbreviation than one name of very many.
    #[test]
    fn a_listed_word_beside_taigi_has_the_capitals_of_its_list() {
        let letters = || (b'a'..=b'z').map(char::from);
        let pairs = letters().flat_map(|one| letters().map(move |two| (one, two)));
        let names = pairs.map(|(one, two)| format!("Zq{one}{two}"));
        let names: Vec<String> = names.chain(["Ng".to_owned()]).collect();
        let own: Vec<&str> = names.iter().map(String::as_str).collect();
        let taigi = &[("ng", 5.0)];
        let unlisted = Case { taigi, ..NO_TAIGI };
        assert_eq!(unlisted.offers("ng"), []);
        let listed = Case {
            own: &own,
            ..unlisted
        };
        assert_eq!(listed.offers("ng"), [owned(("Ng", 5))]);
    }

    /// `hello` is the commoner word.
    #[test]
    fn beside_taigi_stands_the_word_typed_rather_than_one_it_may_become() {
        assert!(listed("hello") < listed("hell"));
        let taigi = &[("hell", among_taigi(listed("hell"), false) - 1.0)];
        let case = Case { taigi, ..NO_TAIGI };
        assert_eq!(case.offers("hell"), [owned(("hell", 1))]);
        let taigi = &[("hel", among_taigi(listed("hell"), false) - 3.0)];
        let case = Case { taigi, ..NO_TAIGI };
        assert_eq!(case.offers("hel")[0].0, "help");
    }

    #[test]
    fn what_may_be_taigi_is_not_mended_and_stays_if_no_list_has_it() {
        for taigi in [&[("helko", 31.0)], &[("helkoo", 20.0)]] {
            let case = Case { taigi, ..NO_TAIGI };
            assert_eq!(case.first("helko"), None, "{taigi:?}");
        }
    }

    #[test]
    fn a_taigi_word_that_is_not_finished_costs_more() {
        let even = among_taigi(listed("ten"), false) - price::UNFINISHED;
        let first = |cost: f32| {
            let taigi = &[("tengki", cost)];
            Case { taigi, ..NO_TAIGI }.first("ten")
        };
        assert_eq!(first(even + 0.5).as_deref(), Some("ten"));
        assert_eq!(first(even - 0.5), None);
    }

    #[test]
    fn taigi_words_typed_in_one_run_cost_what_each_of_them_does() {
        let even = among_taigi(listed("then"), false);
        let first = |cost: f32| {
            let case = Case {
                taigi: &[("th", cost / 2.0), ("en", cost / 2.0)],
                ..NO_TAIGI
            };
            case.first("then")
        };
        assert_eq!(first(even + 0.5).as_deref(), Some("then"));
        assert_eq!(first(even - 0.5), None);
    }

    /// `in` is the commonest English word that is a Taigi one too.
    #[test]
    fn an_english_word_goes_on_in_english() {
        let (alone, after) = (
            among_taigi(listed("in"), false),
            among_taigi(listed("in"), true),
        );
        assert!(after < alone);
        let taigi = &[("in", (alone + after) / 2.0)];
        let first = |previous| {
            let case = Case {
                taigi,
                previous,
                ..NO_TAIGI
            };
            case.first("in")
        };
        assert_eq!(first(""), None);
        assert_eq!(first("help").as_deref(), Some("in"));
    }

    #[test]
    fn a_single_letter_is_never_taken_for_english_where_it_may_be_taigi() {
        let case = Case {
            of_one_key: &[("i", 30.0)],
            previous: "help",
            ..NO_TAIGI
        };
        assert_eq!(case.offers("i"), [owned(("I", 1))]);
        let alone = Case {
            previous: "",
            ..case
        };
        assert_eq!(alone.offers("i"), []);
        assert_eq!(NO_TAIGI.first("x").as_deref(), Some("x"));
    }

    /// Taigi with an English word typed on to it: its candidates take the Taigi part first.
    #[test]
    fn english_behind_taigi_waits_for_its_turn() {
        let case = Case {
            taigi: &[("taigi", 8.0)],
            ..NO_TAIGI
        };
        assert_eq!(case.offers("taigihello"), [owned(("taigihello", 1))]);
        assert_eq!(NO_TAIGI.first("taigihello").as_deref(), Some("taigihello"));
    }

    #[test]
    fn letters_that_find_a_taigi_word_without_spelling_it_are_english_only_if_listed() {
        let found = Case {
            has_taigi: true,
            ..NO_TAIGI
        };
        assert!(among_taigi(listed("god"), false) < price::UNSPELLED);
        assert_eq!(found.first("god").as_deref(), Some("god"));
        assert_eq!(found.first("xkcd"), None);
    }

    /// 惡 costs more than a word as common as `ok` does without a change of language, and less
    /// than one with it.
    #[test]
    fn ok_is_no_change_of_language() {
        let between = listed("ten") + price::CHANGE / 2.0;
        let case = Case {
            taigi: &[("ok", between), ("ten", between)],
            own: &["ok"],
            ..NO_TAIGI
        };
        assert_eq!(case.first("ok").as_deref(), Some("ok"));
        assert_eq!(case.first("ten"), None);
    }

    /// A word by the first letters of its syllables is weighed by how common it is itself.
    #[test]
    fn a_common_word_stays_in_front_by_its_first_letters_too() {
        let even = among_taigi(listed("ten"), false) - price::ABBREVIATED;
        let offers = |cost| {
            let case = Case {
                taigi: &[("taienng", cost)],
                has_taigi: true,
                abbreviated: Some("taienng"),
                ..NO_TAIGI
            };
            case.offers("ten").into_iter().next()
        };
        assert_eq!(offers(even - 0.5), Some(owned(("ten", 1))));
        assert_eq!(offers(even + 0.5), Some(owned(("ten", 0))));
    }

    #[test]
    fn a_taigi_candidate_that_keeps_its_place_is_followed_by_the_english_word() {
        let kept = Case {
            has_taigi: true,
            keeps_taigi: true,
            ..NO_TAIGI
        };
        assert_eq!(kept.offers("hello"), [owned(("hello", 1))]);
    }

    #[test]
    fn a_word_is_written_in_the_case_it_was_typed_in() {
        for (word, typed, written) in [
            ("hello", "helo", "hello"),
            ("hello", "Helo", "Hello"),
            ("hello", "HELO", "HELLO"),
            ("iPhone", "Iphone", "iPhone"),
            ("iPhone", "IPHONE", "IPHONE"),
            ("England", "england", "England"),
            ("a", "A", "A"),
            ("I", "i", "I"),
        ] {
            assert_eq!(cased(word, typed), written, "{word} {typed}");
        }
        assert_eq!(NO_TAIGI.first("Helko").as_deref(), Some("Hello"));
    }

    /// Capitals throughout are an abbreviation or shouted English, not Taigi.
    #[test]
    fn capitals_speak_for_english() {
        let even = among_taigi(listed("ten"), false);
        let taigi = &[("ten", even - price::CAPITALS / 2.0)];
        let case = Case { taigi, ..NO_TAIGI };
        assert_eq!(case.first("TEN").as_deref(), Some("TEN"));
        assert_eq!(case.first("Ten"), None);
    }

    #[test]
    fn what_is_more_than_a_word_is_not_read() {
        for typed in ["", "hello there", "h\u{e9}llo", "ho\u{358}", "hello."] {
            assert_eq!(NO_TAIGI.offers(typed), [], "{typed}");
        }
        assert_eq!(NO_TAIGI.offers(&"hello".repeat(5)), []);
    }

    #[test]
    fn digits_and_hyphens_are_the_tones_and_syllables_of_taigi() {
        let case = Case {
            taigi: &[("tai", 5.0), ("gi", 5.0), ("ten", 50.0)],
            ..NO_TAIGI
        };
        let taigi = ["tai5", "tai5gi2", "tai-gi", "tai--gi", "tai--", "tai-g"];
        // However rare a word, whoever types its tone means it.
        for typed in taigi.into_iter().chain(["ten5"]) {
            assert_eq!(case.offers(typed), [], "{typed}");
        }
        for typed in ["mp3", "B2B", "t-shirt", "help5x", "g5"] {
            assert_eq!(case.offers(typed), [owned((typed, 0))], "{typed}");
        }
        // With a slip in it: `o` for `i`, `h` for `g`.
        for typed in ["tao5gi2", "tai-hi"] {
            assert_eq!(case.offers(typed), [owned((typed, 1))], "{typed}");
        }
        let found = Case {
            has_taigi: true,
            ..case
        };
        assert_eq!(found.offers("t-shirt"), []);
    }

    #[test]
    fn a_listed_word_may_have_a_hyphen_or_a_number_in_it() {
        let first = |typed: &str, cost: f32| {
            let taigi = &[("go", cost / 2.0), ("od", cost / 2.0)];
            Case { taigi, ..NO_TAIGI }.first(typed)
        };
        let even = among_taigi(listed("good"), false);
        for typed in ["go-od", "good2"] {
            assert_eq!(first(typed, even + 0.5).as_deref(), Some(typed));
            assert_eq!(first(typed, even - 0.5), None, "{typed}");
        }
    }

    /// Whatever Taigi the letters would be without it.
    #[test]
    fn a_word_with_an_apostrophe_is_english() {
        let case = Case {
            taigi: &[("dont", 1.0), ("its", 1.0), ("it", 1.0)],
            of_one_key: &[("i", 1.0)],
            has_taigi: true,
            ..NO_TAIGI
        };
        for typed in ["it'", "i'", "it's", "don't", "don\u{2019}t", "xk'd"] {
            assert_eq!(case.first(typed).as_deref(), Some(typed));
        }
        let own = Case {
            own: &["I'm"],
            ..case
        };
        assert_eq!(own.first("i'm").as_deref(), Some("I'm"));
        assert_eq!(case.offers("'"), []);
    }

    fn costs_of(list: &[(f32, &str)]) -> Costs {
        let costs = list.iter();
        costs.map(|&(cost, text)| (cost, text.to_owned())).collect()
    }

    #[test]
    fn a_swipe_is_read_as_the_words_of_both_languages() {
        let taigi = [(1.0, "tau"), (2.0, "tai"), (3.0, "tsau")];
        let read = |english: &[(f32, &str)]| {
            let words = swiped(costs_of(&taigi), costs_of(english), 2).into_iter();
            words
                .map(|word| (word.reading.text, word.is_english))
                .collect::<Vec<_>>()
        };
        let word = |text: &str, is_english| (text.to_owned(), is_english);
        let taigi_alone = [word("tau", false), word("tai", false)];
        assert_eq!(read(&[]), taigi_alone);
        // What English there is takes no Taigi word's place, and far off it is not worth a cell.
        assert_eq!(read(&[(9.0, "tax")]), taigi_alone);
        assert_eq!(
            read(&[(1.5, "tax"), (0.5, "tau"), (2.5, "tad")]),
            [
                word("tau", true),
                word("tau", false),
                word("tax", true),
                word("tai", false)
            ]
        );
    }

    #[test]
    fn the_words_of_a_swipe_share_the_whole() {
        // e^-1 + e^-2 : e^-1.
        let words = swiped(
            costs_of(&[(1.0, "tau"), (2.0, "tai")]),
            costs_of(&[(1.0, "tax")]),
            5,
        );
        let (one, two) = ((-1f32).exp(), (-2f32).exp());
        for word in words {
            let share = if word.reading.text == "tai" { two } else { one };
            assert!((word.reading.probability - share / (2.0 * one + two)).abs() < 1e-6);
        }
    }

    /// Their shares then add up to a little more than 1.
    #[test]
    fn english_that_is_all_but_certain_leaves_the_taigi_words_in_their_order() {
        let taigi = [(30.0, "tau"), (30.5, "tai"), (31.0, "tsau")];
        for other in 0..200 {
            let english = [(1.0, "tax"), (3.0 + other as f32 * 0.01, "tad")];
            let words = swiped(costs_of(&taigi), costs_of(&english), 3);
            let taigi = words.iter().filter(|word| !word.is_english);
            let (mut texts, mut shares) = (Vec::new(), Vec::new());
            for word in taigi {
                texts.push(word.reading.text.as_str());
                shares.push(word.reading.probability);
            }
            assert_eq!(texts, ["tau", "tai", "tsau"], "{other}");
            assert!(shares.iter().all(|&share| share >= 0.0), "{shares:?}");
        }
    }

    #[test]
    fn a_swiped_english_word_is_offered_by_how_likely_it_is() {
        let swiped = |list: &[(&str, f32, bool)]| {
            let readings = list.iter().map(|&(text, probability, is_english)| Swiped {
                reading: Reading {
                    text: text.to_owned(),
                    probability,
                },
                is_english,
            });
            let offers = offers_of_swipe(readings.collect()).into_iter();
            offers
                .map(|offer| (offer.text, offer.place))
                .collect::<Vec<_>>()
        };
        let first = swiped(&[("tax", 0.6, true), ("tau", 0.3, false), ("tad", 0.1, true)]);
        assert_eq!(first, [("tax", 0), ("tad", 2)].map(owned));
        let second = swiped(&[("tau", 0.9, false), ("tax", 0.05, true)]);
        assert_eq!(second, [owned(("tax", 2))]);
        assert_eq!(swiped(&[("tau", 1.0, false)]), []);
        assert_eq!(swiped(&[]), []);
    }
}
