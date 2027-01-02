//! English words among Taigi ones: which language the letters of a composition are.

use crate::reading::{ranked, Reading};
use crate::taps::{correction, costs, same_keys, Typed, Words, UNLISTED};
use crate::vocabulary::Vocabulary;

/// PROTOTYPE: prices that the fitting changes.
fn price(name: &str, default: f32) -> f32 {
    std::env::var(name)
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(default)
}

/// The Taigi words there are to write.
#[derive(Default)]
pub struct TaigiWords {
    /// Those a swipe can write.
    pub words: Vocabulary,
    /// Those of one key, which no swipe writes, with their costs.
    pub of_one_key: Vec<(Box<str>, f32)>,
}

/// What letters cost as Taigi, as −ln p.
struct Cut {
    /// `upto[i]`: the least the first `i` of them cost as words typed in one run.
    upto: Vec<f32>,
    /// The least all of them cost where the last word is not finished.
    unfinished: f32,
}

impl TaigiWords {
    fn cut(&self, letters: &str) -> Cut {
        let mut upto = vec![f32::INFINITY; letters.len() + 1];
        upto[0] = 0.0;
        let mut unfinished = f32::INFINITY;
        for start in 0..letters.len() {
            if upto[start].is_infinite() {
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
                upto[end] = upto[end].min(upto[start] + cost);
            }
            unfinished = unfinished.min(upto[start] + along.longer);
        }
        Cut { upto, unfinished }
    }

    /// What `letters` (a-z) cost as Taigi that ends here; infinite where they can be none.
    fn cost(&self, letters: &str) -> f32 {
        let Cut { upto, unfinished } = self.cut(letters);
        upto[letters.len()].min(unfinished + price("STOPPED", 6.0))
    }
}

/// What the letters of a composition may be.
#[derive(Debug, Default)]
pub struct Mixed {
    /// The word a space is to write, where the letters are English rather than Taigi.
    pub first: Option<String>,
    /// The English words to offer beside it or beside the Taigi ones, likeliest first, each with how likely it
    /// is what is being typed.
    pub others: Vec<Reading>,
    pub taigi: f32,
    pub english: f32,
}

/// What is known of the letters besides themselves.
pub struct Known {
    /// Whether the word before is an English one.
    pub follows_english: bool,
    /// Whether a Taigi word takes in all the letters, though they do not spell it.
    pub has_taigi_row: bool,
    /// Whether a word may be corrected unasked.
    pub corrects: bool,
}

/// PROTOTYPE: what the searches find, whatever the prices.
pub struct Found { pub whole: Vec<(f32, String)>, pub begun: Vec<(f32, String)>, pub near: Vec<(f32, String)>, pub cut: (Vec<f32>, f32) }
pub fn find_mixed(typed: &Typed, known: &Known, taigi: &TaigiWords, words: &Words) -> Found {
    let letters = typed.text.to_ascii_lowercase();
    if letters.is_empty() || typed.touches.len() != letters.len() { return Found { whole: vec![], begun: vec![], near: vec![], cut: (vec![], 0.0) }; }
    let typed = &Typed { previous: if known.follows_english { typed.previous } else { "" }, ..*typed };
    let (whole, begun) = costs(typed, true, words);
    let cut = taigi.cut(&letters);
    let near = if cut.upto[letters.len()].min(cut.unfinished).is_finite() { vec![] } else { crate::taps::near(typed, &taigi.words) };
    Found { whole, begun, near, cut: (cut.upto, cut.unfinished) }
}
pub fn read_mixed(typed: &Typed, known: &Known, taigi: &TaigiWords, words: &Words) -> Mixed { weigh(typed, known, &find_mixed(typed, known, taigi, words), words) }
pub fn weigh(typed: &Typed, known: &Known, found: &Found, words: &Words) -> Mixed {
    let letters = typed.text.to_ascii_lowercase();
    if letters.is_empty() || typed.touches.len() != letters.len() {
        return Mixed::default();
    }
    let change = if known.follows_english { price("AFTER", 1.0) } else { price("CHANGE", 4.0) };
    let commonest = if known.follows_english { 0.0 } else { price("COMMONEST", 5.5) };
    let typed = &Typed { previous: if known.follows_english { typed.previous } else { "" }, ..*typed };
    let as_typed = typed.touches.as_typed(0..letters.len());
    let cut = Cut { upto: found.cut.0.clone(), unfinished: found.cut.1 };
    let capitals = if letters.len() > 1 && typed.text.chars().all(char::is_uppercase) { price("CAPITALS", 8.0) } else { 0.0 };
    let mut whole_taigi = cut.upto[letters.len()].min(cut.unfinished + price("STOPPED", 6.0)) + as_typed + capitals;
    let begun_taigi = cut.upto[letters.len()].min(cut.unfinished) + as_typed + capitals;
    let can_be_taigi = whole_taigi.is_finite();
    if !can_be_taigi && known.has_taigi_row {
        whole_taigi = price("ROW", 15.0);
    }
    let is_listed = words.find(&letters).is_some();
    let (mut whole, mut begun) = (found.whole.clone(), found.begun.clone());
    let dear = |costs: &mut Vec<(f32, String)>| {
        for (cost, text) in costs {
            let plain = text.to_lowercase().replace('\'', "");
            let common = words.find(&plain).map_or(0.0, |(_, cost)| (commonest - cost).max(0.0));
            *cost += change + common;
        }
    };
    dear(&mut whole);
    dear(&mut begun);
    // Taigi words the touches are near to count among what may be meant.
    let mut all = whole.clone();
    if price("NEAR", 1.0) > 0.0 { all.extend(found.near.iter().map(|(cost, text)| (*cost, format!("{text}~")))); }
    let mut readings = ranked(all);
    readings.retain(|reading| !reading.text.ends_with('~'));
    let better = correction(typed, &readings, words).filter(|better| known.corrects || same_keys(better, typed.text));
    let text = better.unwrap_or_else(|| typed.text.to_owned());
    let least = |costs: &[(f32, String)], text: &str| costs.iter().filter(|(_, other)| same_keys(other, text)).map(|(cost, _)| *cost).fold(f32::INFINITY, f32::min);
    let english = least(&whole, &text);
    let leads = if whole_taigi.is_finite() {
        (is_listed && same_keys(&text, &letters) && english < whole_taigi)
            || (!same_keys(&text, &letters) && english + price("MARGIN", 99.0) < whole_taigi)
    } else {
        // Taigi with a slip in it: words in front that are worth more than all the letters as one English word.
        let front = (1..letters.len())
            .filter(|&end| cut.upto[end].is_finite())
            .map(|end| {
                let rest = &letters[end..];
                let listed = words.find(rest).map_or(f32::INFINITY, |(_, cost)| cost.max(commonest));
                cut.upto[end] + price("NO_SPACE", 6.5) + change + listed.min(UNLISTED + words.english.spelling.cost(rest, true))
            })
            .fold(f32::INFINITY, f32::min);
        english < front + as_typed
    };
    let first = leads.then(|| text.clone());
    // What is being typed, finished or not.
    let total: f32 = (-begun_taigi).exp() + begun.iter().map(|(cost, _)| (-cost).exp()).sum::<f32>();
    let mut others: Vec<Reading> = ranked(begun.clone())
        .into_iter()
        .map(|reading| {
            let cost = begun.iter().filter(|(_, text)| *text == reading.text).map(|(cost, _)| *cost).fold(f32::INFINITY, f32::min);
            Reading { probability: (-cost).exp() / total, text: reading.text }
        })
        .filter(|reading| first.as_ref() != Some(&reading.text) && (is_listed || !same_keys(&reading.text, &letters)))
        .collect();
    others.truncate(8);
    Mixed { first, others, taigi: whole_taigi, english }
}
