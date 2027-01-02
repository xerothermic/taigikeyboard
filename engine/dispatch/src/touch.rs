//! Typing by touch (`engine/touch`) meets the dictionary and the composition
//! here: which Taigi words there are to swipe, and which word comes before.
//! The English words among Taigi candidates are in `english_rows`.

use std::sync::Arc;

use composing::Preceding;
use lexicon::PreviousWord;
use phonetics::{InputMode, KeyFamily};
use protos::engine::{
    touch_request::Method, touch_response::Result as Answer, AppConfig, ErrorCode, LearnWord,
    LearnWordResult, PrepareTouch, PrepareTouchResult, ReadSwipe, ReadTaps, SetOwnWords,
    SetOwnWordsResult, SwipeReadings, TapReadings, TouchRequest, TouchResponse,
};
use touch::english::{own_words, English};
use touch::learning::Finished;
use touch::mixed::{at_most_as_common, changing, swiped, TaigiWords};
use touch::swipe::{contenders, rank, weigh, worth_showing, Candidate, Drawn, SHORTLIST};
use touch::taps::{read, Costs, Touches, Typed, Words};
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
    let language = Language::of(config)?;
    if let Language::Taigi(taigi) = &language {
        drop(taigi.words(handle)?);
    }
    // After the Taigi words: those are what the mode is for.
    if matches!(language, Language::English) || config.english_in_taigi {
        handle.english()?;
        learned_english::refresh();
    }
    Ok(PrepareTouchResult {})
}

fn read_swipe(
    swipe: &ReadSwipe,
    config: &AppConfig,
    generation: u64,
) -> Result<SwipeReadings, TouchError> {
    let handle = EngineHandle::instance();
    let language = Language::of(config)?;
    let network = handle.network()?;
    let (keyboard, samples) = requests::swipe(swipe)?;
    let Some(mut drawn) = Drawn::read(&network, &keyboard, &samples) else {
        return Ok(SwipeReadings::default());
    };
    let limit = swipe.limit as usize;
    // How many words are shown however unlikely: the English strip has room for the next best one,
    // the Taigi one would push a Hanji candidate aside.
    Ok(match &language {
        Language::English => {
            let words = EnglishWords::now(handle)?;
            let (found, gains) = words.swiped(&mut drawn, &swipe.previous_word);
            let readings = rank(found, &gains, &swipe.taken_back);
            requests::swipe_readings(worth_showing(readings, 2, limit))
        }
        Language::Taigi(taigi) => {
            let words = taigi.words(handle)?;
            let found = drawn.candidates(&[&words.words], SHORTLIST);
            let gains = taigi.gains(&found, previous_word(config, generation, swipe.now_ms))?;
            if config.english_in_taigi {
                let picked = composing::EngineHandle::instance()
                    .engine_at(generation)
                    .and_then(|composition| composition.english_before_next().map(str::to_owned));
                let previous = picked.as_deref().unwrap_or(&swipe.previous_word);
                let english = EnglishWords::now(handle)?;
                let english = english.swiped_among_taigi(&mut drawn, previous, &swipe.taken_back);
                let taigi = weigh(found, &gains, &swipe.taken_back);
                requests::mixed_readings(swiped(taigi, english, limit))
            } else {
                let readings = rank(found, &gains, &swipe.taken_back);
                requests::swipe_readings(worth_showing(readings, 1, limit))
            }
        }
    })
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
pub(crate) struct EnglishWords {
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

    /// The words if they are loaded, for the fetch: it must not wait for them.
    pub(crate) fn at_hand(handle: &EngineHandle) -> Option<Self> {
        Some(Self {
            english: handle.english_at_hand()?,
            own: handle.own_words(),
            learned: learned_english::words(handle).ok()?,
        })
    }

    pub(crate) fn as_read(&self) -> Words<'_> {
        Words {
            english: &self.english,
            own: &self.own,
            learned: &self.learned,
        }
    }

    /// What a swipe may mean, and what the word `previous` adds to the likeliest of them.
    fn swiped(&self, drawn: &mut Drawn, previous: &str) -> (Vec<Candidate>, Vec<f32>) {
        let words: [&Vocabulary; 3] = [&self.english.words, &self.own, &self.learned];
        let found = drawn.candidates(&words, SHORTLIST);
        let gains = contenders(&found)
            .iter()
            .map(|word| self.english.gain(previous, &word.text))
            .collect();
        (found, gains)
    }

    /// The same at what they cost in a Taigi input mode, where `previous` is an English word or
    /// nothing.
    fn swiped_among_taigi(
        &self,
        drawn: &mut Drawn,
        previous: &str,
        taken_back: &[String],
    ) -> Costs {
        let follows_english = !previous.is_empty();
        let (mut found, gains) = self.swiped(drawn, previous);
        for word in &mut found {
            word.cost = at_most_as_common(word.cost, follows_english);
        }
        let mut costs = weigh(found, &gains, taken_back);
        for (cost, _) in &mut costs {
            *cost += changing(follows_english);
        }
        costs
    }
}

/// What is typed.
pub(crate) enum Language {
    English,
    Taigi(Taigi),
}

/// The Taigi words of a request: the readings of a romanization, from the
/// dictionaries switched on.
pub(crate) struct Taigi {
    mode: InputMode,
    sources: u32,
}

impl Language {
    pub(crate) fn of(config: &AppConfig) -> Result<Self, TouchError> {
        match phonetics::api::parse_input_mode(&config.input_mode) {
            InputMode::English => Ok(Self::English),
            mode @ (InputMode::Tl | InputMode::Poj) => Ok(Self::Taigi(Taigi {
                mode,
                sources: lexicon::api::source_filter_bitmask(config),
            })),
            InputMode::Tps => Err(TouchError::UnsupportedMode),
        }
    }
}

impl Taigi {
    fn scope(&self) -> TaigiScope {
        TaigiScope {
            poj: self.mode == InputMode::Poj,
            sources: self.sources,
            installation: lexicon::EngineHandle::installation(),
        }
    }

    /// The words if they are loaded, for the fetch: it must not wait for them.
    pub(crate) fn words_at_hand(&self, handle: &EngineHandle) -> Option<Arc<TaigiWords>> {
        handle.taigi_at_hand(self.scope())
    }

    fn words(&self, handle: &EngineHandle) -> Result<Arc<TaigiWords>, TouchError> {
        let scope = self.scope();
        handle.taigi(scope, || {
            let mut words = Builder::with_capacity(MOST_READINGS);
            let mut of_one_key: Vec<(Box<str>, f32)> = Vec::new();
            lexicon::for_each_reading(self.mode, self.sources, |reading, cost| {
                let path = WordPath::of_letters(reading);
                if path.is_none() && reading.len() < 3 {
                    of_one_key.push((reading.into(), cost));
                }
                // `oo` is two touches of `o`, or one of the key POJ layouts have for it.
                let with_key = scope
                    .poj
                    .then(|| WordPath::of_letters_with_o_dot_key(reading))
                    .flatten();
                for path in path.into_iter().chain(with_key) {
                    words.add(Entry {
                        path,
                        cost,
                        written: None,
                    });
                }
            })
            .map_err(dictionary)?;
            Ok(TaigiWords {
                words: words.finish(),
                of_one_key,
            })
        })
    }

    /// What the word before adds to the likeliest words of a swipe.
    fn gains(
        &self,
        found: &[Candidate],
        previous: Option<PreviousWord>,
    ) -> Result<Vec<f32>, TouchError> {
        let Some(previous) = previous else {
            return Ok(Vec::new());
        };
        let readings: Vec<String> = contenders(found)
            .iter()
            .map(|word| word.text.clone())
            .collect();
        lexicon::gains_after(&previous, &readings, self.mode, self.sources).map_err(dictionary)
    }
}

fn dictionary(err: lexicon::LexiconError) -> TouchError {
    TouchError::Dictionary(err.to_string())
}

/// The word a swipe written now follows: the last one of the pending text,
/// which may still be any word of its reading, else the last one settled on
/// (§56). None where the swipe goes on with a word, and where nothing is known.
fn previous_word(config: &AppConfig, generation: u64, now_ms: i64) -> Option<PreviousWord> {
    let composition = composing::EngineHandle::instance().engine_at(generation)?;
    match composition.preceding() {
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
