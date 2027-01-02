//! Typing by touch (`engine/touch`) meets the dictionary and the composition
//! here: which Taigi words there are to swipe, and which word comes before.

use std::sync::Arc;

use composing::Preceding;
use lexicon::PreviousWord;
use phonetics::{InputMode, KeyFamily};
use protos::engine::{
    touch_request::Method, touch_response::Result as Answer, AppConfig, ErrorCode, LearnWord,
    LearnWordResult, PrepareTouch, PrepareTouchResult, ReadSwipe, ReadTaps, SetOwnWords,
    SetOwnWordsResult, SwipeReadings, TapReadings, ThumbTouches, TouchRequest, TouchResponse,
};
use touch::english::{own_words, English};
use touch::learning::Finished;
use touch::swipe::{candidates, contenders, rank, worth_showing, Candidate, SHORTLIST};
use touch::taps::{read, Touches, Typed, Words};
use touch::thumbs::{self, read_words, Before};
use touch::vocabulary::{Builder, Entry, Vocabulary, WordPath};
use touch::{requests, EngineHandle, Files, TaigiScope, TouchError};

use crate::user_data::learned_english;

/// Room for the Taigi words: about what the whole dictionary has.
const MOST_READINGS: usize = 1 << 17;

/// Answers one touch request — the `Touch` arm of `crate::run`.
pub(crate) fn handle(
    request: &TouchRequest,
    config: &AppConfig,
    generation: u64,
) -> Result<TouchResponse, TouchError> {
    let answer = match request.method.as_ref().ok_or(TouchError::MissingMethod)? {
        Method::Prepare(files) => Answer::PrepareResult(prepare(files, config)?),
        Method::ReadSwipe(swipe) => Answer::SwipeReadings(read_swipe(swipe, config, generation)?),
        Method::ReadTaps(taps) => Answer::TapReadings(read_taps(taps, config)?),
        Method::SetOwnWords(own) => Answer::SetOwnWordsResult(set_own_words(own)),
        Method::LearnWord(word) => Answer::LearnWordResult(learn_word(word, config)?),
    };
    Ok(TouchResponse {
        result: Some(answer),
    })
}

/// The wire code of a failure.
pub(crate) fn error_code(err: &TouchError) -> ErrorCode {
    match err {
        TouchError::File(_) => ErrorCode::FailIo,
        TouchError::Network(_) | TouchError::MalformedEnglish(_) => ErrorCode::FailParse,
        TouchError::Dictionary(_) => ErrorCode::FailInternal,
        TouchError::MissingMethod
        | TouchError::NotPrepared
        | TouchError::Malformed(_)
        | TouchError::UnsupportedMode => ErrorCode::FailInvariant,
    }
}

fn prepare(files: &PrepareTouch, config: &AppConfig) -> Result<PrepareTouchResult, TouchError> {
    let handle = EngineHandle::instance();
    handle.set_files(Files {
        network: files.network_path.as_str().into(),
        english_words: files.english_words_path.as_str().into(),
        english_bigrams: files.english_bigrams_path.as_str().into(),
    });
    if !files.network_path.is_empty() {
        handle.network()?;
    }
    match Language::of(config)? {
        Language::English => {
            handle.english()?;
            learned_english::refresh();
        }
        Language::Taigi(taigi) => drop(taigi.words(handle)?),
    }
    Ok(PrepareTouchResult {})
}

fn read_swipe(
    swipe: &ReadSwipe,
    config: &AppConfig,
    generation: u64,
) -> Result<SwipeReadings, TouchError> {
    if let Some(thumbs) = &swipe.thumbs {
        return read_thumbs(swipe, thumbs, config, generation);
    }
    let handle = EngineHandle::instance();
    let language = Language::of(config)?;
    let network = handle.network()?;
    let (keyboard, samples) = requests::swipe(swipe)?;
    let read = |words: &[&Vocabulary]| candidates(&network, &keyboard, &samples, words, SHORTLIST);
    let (found, gains) = match &language {
        Language::English => {
            let words = EnglishWords::now(handle)?;
            let found = read(&[&words.english.words, &words.own, &words.learned]);
            let gains = contenders(&found)
                .iter()
                .map(|word| words.english.gain(&swipe.previous_word, &word.text))
                .collect();
            (found, gains)
        }
        Language::Taigi(taigi) => {
            let words = taigi.words(handle)?;
            let found = read(&[&words]);
            let previous = previous_word(config, generation, swipe.now_ms, "");
            let gains = taigi.gains(previous.as_ref(), contenders(&found))?;
            (found, gains)
        }
    };
    let readings = rank(found, &gains, &swipe.taken_back);
    Ok(requests::swipe_readings(worth_showing(
        readings,
        language.always_shown(),
        swipe.limit as usize,
    )))
}

/// The words that both thumbs drew.
fn read_thumbs(
    swipe: &ReadSwipe,
    thumbs: &ThumbTouches,
    config: &AppConfig,
    generation: u64,
) -> Result<SwipeReadings, TouchError> {
    let handle = EngineHandle::instance();
    let language = Language::of(config)?;
    let network = handle.network()?;
    let drawn = requests::thumbs(swipe, thumbs)?;
    let standing = &thumbs.standing_text;
    let mut found = match &language {
        Language::English => {
            let words = EnglishWords::now(handle)?;
            let gains = |before: Before<'_>, found: &[Candidate]| {
                let before = match before {
                    Before::Everything => &swipe.previous_word,
                    Before::Standing => standing,
                    Before::Word(word) => word,
                };
                let gain = |word: &Candidate| words.english.gain(before, &word.text);
                Ok(found.iter().map(gain).collect())
            };
            let words = thumbs::Words {
                vocabularies: &[&words.english.words, &words.own, &words.learned],
                of_one_key: &units(b"ai"),
            };
            read_words(&network, &drawn, words, &swipe.taken_back, gains)
        }
        Language::Taigi(taigi) => {
            let words = taigi.words(handle)?;
            let previous = previous_word(config, generation, swipe.now_ms, standing);
            let gains = |before: Before<'_>, found: &[Candidate]| match before {
                Before::Everything => taigi.gains(previous.as_ref(), found),
                Before::Standing => taigi.gains(open_word(standing, config).as_ref(), found),
                Before::Word(word) => taigi.gains(open_word(word, config).as_ref(), found),
            };
            let words = thumbs::Words {
                vocabularies: &[&words],
                of_one_key: &units(b"aeioum"),
            };
            read_words(&network, &drawn, words, &swipe.taken_back, gains)
        }
    }?;
    for word in &mut found {
        let readings = std::mem::take(&mut word.readings);
        word.readings = worth_showing(readings, language.always_shown(), swipe.limit as usize);
    }
    Ok(requests::swiped_words(found))
}

/// The keys of `letters`.
fn units<const COUNT: usize>(letters: &[u8; COUNT]) -> [u8; COUNT] {
    letters.map(|letter| letter - b'a')
}

fn read_taps(request: &ReadTaps, config: &AppConfig) -> Result<TapReadings, TouchError> {
    let Language::English = Language::of(config)? else {
        return Err(TouchError::UnsupportedMode);
    };
    let words = EnglishWords::now(EngineHandle::instance())?;
    let words = words.as_read();
    let (keyboard, taps) = requests::taps(request)?;
    let typed = Typed {
        text: &request.typed,
        touches: &Touches::new(&keyboard, &taps),
        previous: &request.previous_word,
        known_as: &request.known_as,
    };
    let meanings = read(&typed, request.is_finished, &words);
    let mut readings = meanings.readings;
    readings.truncate(request.limit as usize);
    let correction = if request.may_finish {
        meanings.completion
    } else {
        meanings.correction
    };
    Ok(requests::tap_readings(
        readings,
        correction,
        typed.is_word(&words),
    ))
}

fn set_own_words(own: &SetOwnWords) -> SetOwnWordsResult {
    let words = own_words(own.words.iter().map(String::as_str));
    EngineHandle::instance().set_own_words(words);
    SetOwnWordsResult {}
}

fn learn_word(request: &LearnWord, config: &AppConfig) -> Result<LearnWordResult, TouchError> {
    let Language::English = Language::of(config)? else {
        return Err(TouchError::UnsupportedMode);
    };
    if config.learning_paused {
        return Ok(LearnWordResult {});
    }
    let word = request
        .word
        .as_ref()
        .ok_or(TouchError::Malformed("no word to learn from"))?;
    let words = EnglishWords::now(EngineHandle::instance())?;
    let (keyboard, taps) = requests::taps_of_any_letters(word)?;
    let finished = Finished {
        typed: Typed {
            text: &word.typed,
            touches: &Touches::new(&keyboard, &taps),
            previous: &word.previous_word,
            known_as: &word.known_as,
        },
        finish: request.finish(),
        capital_is_given: request.capital_is_given,
    };
    if let Some(used) = finished.teaches(&words.as_read()) {
        learned_english::record(&used, finished.finish);
    }
    Ok(LearnWordResult {})
}

/// The English words there are at one moment: everybody's, and the user's.
struct EnglishWords {
    english: Arc<English>,
    own: Arc<Vocabulary>,
    learned: Arc<Vocabulary>,
}

impl EnglishWords {
    fn now(handle: &EngineHandle) -> Result<Self, TouchError> {
        Ok(Self {
            english: handle.english()?,
            own: handle.own_words(),
            learned: learned_english::words(handle)?,
        })
    }

    fn as_read(&self) -> Words<'_> {
        Words {
            english: &self.english,
            own: &self.own,
            learned: &self.learned,
        }
    }
}

/// What is typed.
enum Language {
    English,
    Taigi(Taigi),
}

/// The Taigi words of a request: the readings of a romanization, from the
/// dictionaries switched on.
struct Taigi {
    mode: InputMode,
    sources: u32,
}

impl Language {
    fn of(config: &AppConfig) -> Result<Self, TouchError> {
        match phonetics::api::parse_input_mode(&config.input_mode) {
            InputMode::English => Ok(Self::English),
            mode @ (InputMode::Tl | InputMode::Poj) => Ok(Self::Taigi(Taigi {
                mode,
                sources: lexicon::api::source_filter_bitmask(config),
            })),
            InputMode::Tps => Err(TouchError::UnsupportedMode),
        }
    }

    /// How many words of a swipe are shown however unlikely: the English strip has room for the
    /// next best one, the Taigi one would push a Hanji candidate aside.
    fn always_shown(&self) -> usize {
        match self {
            Self::English => 2,
            Self::Taigi(_) => 1,
        }
    }
}

impl Taigi {
    /// What the word before adds to the ln p of each of `found`; nothing where none is known.
    fn gains(
        &self,
        previous: Option<&PreviousWord>,
        found: &[Candidate],
    ) -> Result<Vec<f32>, TouchError> {
        let Some(previous) = previous else {
            return Ok(Vec::new());
        };
        let readings: Vec<String> = found.iter().map(|word| word.text.clone()).collect();
        lexicon::gains_after(previous, &readings, self.mode, self.sources).map_err(dictionary)
    }

    fn words(&self, handle: &EngineHandle) -> Result<Arc<Vocabulary>, TouchError> {
        let poj = self.mode == InputMode::Poj;
        let scope = TaigiScope {
            poj,
            sources: self.sources,
            installation: lexicon::EngineHandle::installation(),
        };
        handle.taigi(scope, || {
            let mut words = Builder::with_capacity(MOST_READINGS);
            lexicon::for_each_reading(self.mode, self.sources, |reading, cost| {
                // `oo` is two touches of `o`, or one of the key POJ layouts have for it.
                let with_key = poj
                    .then(|| WordPath::of_letters_with_o_dot_key(reading))
                    .flatten();
                for path in WordPath::of_letters(reading).into_iter().chain(with_key) {
                    words.add(Entry {
                        path,
                        cost,
                        written: None,
                    });
                }
            })
            .map_err(dictionary)?;
            Ok(words.finish())
        })
    }
}

fn dictionary(err: lexicon::LexiconError) -> TouchError {
    TouchError::Dictionary(err.to_string())
}

/// The word a swipe follows that is written now in place of `written`, the end
/// of the pending text: the last one before it there, which may still be any
/// word of its reading, else the last one settled on (§56). None where the
/// swipe goes on with a word, and where nothing is known.
fn previous_word(
    config: &AppConfig,
    generation: u64,
    now_ms: i64,
    written: &str,
) -> Option<PreviousWord> {
    let composition = composing::EngineHandle::instance().engine_at(generation)?;
    match composition.preceding_in_place_of(written) {
        Preceding::Pending(letters) => open_word(&letters, config),
        Preceding::Settled(context) => {
            let (hanji, tl) = crate::context::settled_word(&context, now_ms)?;
            Some(PreviousWord::Written { hanji, tl })
        }
    }
}

/// `typed` in the letters of the dictionary's toneless readings.
fn open_word(typed: &str, config: &AppConfig) -> Option<PreviousWord> {
    let family = KeyFamily::for_input_mode(phonetics::api::parse_input_mode(&config.input_mode));
    let reading: String = family.search_key(typed)[family.prefix().len()..]
        .chars()
        .filter(|letter| !letter.is_ascii_digit())
        .collect();
    (!reading.is_empty()).then_some(PreviousWord::Open(reading))
}
