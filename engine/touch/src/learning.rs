//! What a finished English word teaches: whether it is a word of the user's own, and how they
//! write it. After how many uses it counts as learned is for who keeps the words to say
//! (`engine/userdata/src/learned_english.rs`).

use protos::engine::WordFinish;
use unicode_normalization::UnicodeNormalization;

use crate::keyboard::plain_letter;
use crate::taps::{is_in_capitals, read, same_keys, Typed, Words, APOSTROPHES};
use crate::vocabulary::WordPath;

/// How likely another word must be for one that was merely typed to be taken for a slip.
const LIKELY_A_SLIP: f32 = 0.5;

/// A word the user has finished and left standing.
pub struct Finished<'a> {
    /// The word as it stands in the text, an accented letter typed on its plain key. Its touches
    /// matter only where it was typed.
    pub typed: Typed<'a>,
    /// How it came to stand there.
    pub finish: WordFinish,
    /// Whether a word has a capital in this place anyway, as at the beginning of a sentence.
    pub capital_is_given: bool,
}

/// One use of a word of the user's own.
#[derive(Debug, PartialEq, Eq)]
pub struct Use {
    /// The word, without quotes around it or `'s` behind it.
    pub word: String,
    /// Whether the capitals of `word`, or that it has none, say how the user writes it.
    pub shows_case: bool,
}

impl Finished<'_> {
    /// The use it makes of a word learned already, or of one that may be learned: the user chose
    /// it or typed it, nobody knows it, and a word typed is no likely slip for another, unless
    /// they took back what was written for it. None for any other, and for what no swipe and no
    /// search could find again: with digits, with a letter three times in a row or more, of one
    /// key only.
    pub fn teaches(&self, words: &Words) -> Option<Use> {
        let text: String = self.typed.text.nfc().collect();
        let typed = Typed {
            text: text.trim_matches(APOSTROPHES),
            ..self.typed
        };
        match typed.owner() {
            Some((owner, _)) if !typed.is_word(words) => {
                let touches = typed.touches;
                let touches = touches.first(touches.len().saturating_sub(1));
                let owner = Typed {
                    text: owner,
                    touches: &touches,
                    ..typed
                };
                self.teaches_of(&owner, words)
            }
            _ => self.teaches_of(&typed, words),
        }
    }

    fn teaches_of(&self, typed: &Typed, words: &Words) -> Option<Use> {
        if typed.learned(words).is_none() {
            WordPath::of_letters(&typed.touches.letters(0..typed.touches.len()))?;
            // Most words end here; what they may have been meant for takes a whole reading.
            if !typed.known_as.is_empty() || typed.is_word(words) {
                return None;
            }
            let may_be_learned = match self.finish {
                WordFinish::Typed => !is_likely_a_slip(typed, words),
                WordFinish::Chosen | WordFinish::TakenBack => true,
                WordFinish::Written => false,
            };
            if !may_be_learned {
                return None;
            }
        }
        let (word, shows_case) = self.spelling(typed);
        Some(Use { word, shows_case })
    }

    /// How the word is written, as far as its place and the word before it let one see, and
    /// whether they do.
    fn spelling(&self, typed: &Typed) -> (String, bool) {
        let text = typed.text.replace(APOSTROPHES, "'");
        let has_inner_capital = text.chars().skip(1).any(char::is_uppercase);
        let has_first_capital = text.starts_with(char::is_uppercase);
        // Who shouts does so for more than a word.
        let is_shouted = is_in_capitals(&text) && is_in_capitals(typed.previous);
        let is_given = self.capital_is_given && has_first_capital;
        if is_shouted || is_given && !has_inner_capital {
            return (text.to_lowercase(), false);
        }
        let is_telling = is_in_capitals(&text) || !is_given;
        (text, is_telling && self.finish != WordFinish::Written)
    }
}

/// Whether the touches of a word nobody knows were likely meant for another one.
fn is_likely_a_slip(typed: &Typed, words: &Words) -> bool {
    // An accent is typed on purpose: the same letters without it are no other word.
    let plain: String = typed.text.chars().filter_map(plain_letter).collect();
    let has_accent = plain != typed.text;
    read(typed, true, words)
        .readings
        .iter()
        .find(|reading| {
            !typed.is(&reading.text) && !(has_accent && same_keys(&plain, &reading.text))
        })
        .is_some_and(|other| {
            other.probability >= LIKELY_A_SLIP && !typed.is_another_name(&other.text, words)
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::english::own_words;
    use crate::taps::tests::{english, learned, touches};
    use WordFinish::{Chosen, TakenBack, Typed as Pressed, Written};

    /// A finished word, by default one pressed key by key with nothing before it.
    struct Case<'a> {
        text: &'a str,
        previous: &'a str,
        known_as: &'a str,
        capital_is_given: bool,
        finish: WordFinish,
        learned: &'a [&'a str],
    }

    impl<'a> Case<'a> {
        fn of(text: &'a str) -> Self {
            Self {
                text,
                previous: "",
                known_as: "",
                capital_is_given: false,
                finish: Pressed,
                learned: &[],
            }
        }

        fn finished(finish: WordFinish, text: &'a str) -> Self {
            Self {
                finish,
                ..Self::of(text)
            }
        }

        fn teaches(&self) -> Option<(String, bool)> {
            let keys: String = self.text.chars().filter_map(plain_letter).collect();
            let finished = Finished {
                typed: Typed {
                    text: self.text,
                    touches: &touches(&keys, Some(&[])),
                    previous: self.previous,
                    known_as: self.known_as,
                },
                finish: self.finish,
                capital_is_given: self.capital_is_given,
            };
            let words = Words {
                english: &english(),
                own: &own_words(["Ragland", "Kwabo's"].into_iter()),
                learned: &learned(self.learned),
            };
            let taught = finished.teaches(&words)?;
            Some((taught.word, taught.shows_case))
        }

        fn word(&self) -> Option<String> {
            self.teaches().map(|(word, _)| word)
        }
    }

    #[test]
    fn a_word_nobody_knows_teaches_where_the_user_typed_or_chose_it() {
        assert_eq!(Case::of("kwame").word().as_deref(), Some("kwame"));
        for finish in [Pressed, Chosen] {
            let word = Case::finished(finish, "kwame").word();
            assert_eq!(word.as_deref(), Some("kwame"));
            // Listed, a contact's, and listed ones drawn out.
            for text in ["help", "monday", "ragland", "Kwabo's", "it's", "hellooo"] {
                assert_eq!(Case::finished(finish, text).word(), None, "{text}");
            }
            let known = Case {
                known_as: "Kwame",
                ..Case::finished(finish, "kwame")
            };
            assert_eq!(known.word(), None);
        }
        assert_eq!(Case::finished(Written, "kwame").word(), None);
    }

    #[test]
    fn a_likely_slip_teaches_only_where_the_user_insisted_on_it() {
        for text in ["thw", "teh", "ofthe", "definately", "dont"] {
            assert_eq!(Case::of(text).word(), None, "{text}");
            for finish in [Chosen, TakenBack] {
                let word = Case::finished(finish, text).word();
                assert_eq!(word.as_deref(), Some(text), "{finish:?}");
            }
        }
        // Two of a contact are no slip for one.
        assert_eq!(Case::of("raglands").word().as_deref(), Some("raglands"));
        // Nobody types an accent by accident.
        assert_eq!(Case::of("gód").word().as_deref(), Some("gód"));
        assert_eq!(Case::of("thẃ").word(), None);
    }

    #[test]
    fn another_name_is_no_slip_for_one_that_is_learned() {
        for (known, text) in [
            ("Jiahao", "Jiahui"),
            ("Chiawen", "Chiawei"),
            ("Xiulan", "Xiulin"),
        ] {
            let case = Case {
                previous: "with",
                learned: &[known],
                ..Case::of(text)
            };
            assert_eq!(case.word().as_deref(), Some(text), "beside {known}");
        }
    }

    #[test]
    fn what_could_not_be_found_again_teaches_nothing() {
        for text in ["kwame4", "kwaaame", "qq", "kwame-kwabo", "小明", ""] {
            assert_eq!(Case::finished(Chosen, text).word(), None, "{text}");
        }
    }

    #[test]
    fn a_learned_word_is_counted_however_it_came() {
        for (finish, shows_case) in [(Pressed, true), (Chosen, true), (Written, false)] {
            let case = Case {
                learned: &["teh"],
                ..Case::finished(finish, "teh")
            };
            assert_eq!(case.teaches(), Some(("teh".to_owned(), shows_case)));
        }
    }

    #[test]
    fn quotes_and_an_s_behind_a_word_are_no_part_of_it() {
        for (text, word) in [
            ("kwame's", "kwame"),
            ("kwame\u{2019}s", "kwame"),
            ("kwame'", "kwame"),
            ("'kwame'", "kwame"),
            ("o\u{2019}kwame", "o'kwame"),
            ("kwame\u{301}", "kwam\u{e9}"),
        ] {
            assert_eq!(Case::of(text).word().as_deref(), Some(word), "{text}");
        }
    }

    #[test]
    fn capitals_are_the_users_unless_the_place_or_a_shout_gives_them() {
        for (text, previous, capital_is_given, word, shows_case) in [
            ("kwame", "with", false, "kwame", true),
            ("Kwame", "with", false, "Kwame", true),
            ("Kwame", "", true, "kwame", false),
            // Written small where a capital stood ready.
            ("kwame", "", true, "kwame", true),
            ("HKP", "the", false, "HKP", true),
            ("HKP", "", true, "HKP", true),
            ("KWAME", "OH", false, "kwame", false),
            ("KWAME", "I", false, "KWAME", true),
            ("eKwame", "", true, "eKwame", true),
            // Its first capital may be the keyboard's, the next one is not.
            ("EKwame", "", true, "EKwame", false),
        ] {
            let case = Case {
                previous,
                capital_is_given,
                ..Case::finished(Chosen, text)
            };
            let taught = Some((word.to_owned(), shows_case));
            assert_eq!(case.teaches(), taught, "{previous} {text}");
        }
    }
}
