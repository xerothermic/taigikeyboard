//! English words among Taigi candidates (`INVARIANT_ENGLISH_IN_TAIGI`,
//! behavioral-invariants §70), against the shipped dictionary and the English
//! words that ship with it.

mod common;

use std::sync::{Mutex, PoisonError};

use common::keys::pressed;
use common::touch::{swipe, thumbs, Half};
use common::{composing, production_lexicon_ready, roundtrip, tl_config};
use protos::engine::{
    composing_request, pending_word, request, response, touch_request, touch_response, AppConfig,
    CandidateMessage, CellScript, CommitContinuous, CommitScript, DeleteBackward, ErrorCode,
    FetchAtPos, PendingWord, PrepareTouch, ReadSwipe, ReadTaps, Start, SwipeReadings, SwipedWord,
    TouchReading, TouchRequest,
};

const MODES: [&str; 2] = ["tl", "poj"];

/// The one keyboard of the process.
struct Keyboard {
    generation: u64,
    /// The input mode whose words are loaded: those of one at a time.
    loaded: String,
}

static KEYBOARD: Mutex<Keyboard> = Mutex::new(Keyboard {
    generation: 0,
    loaded: String::new(),
});

impl Keyboard {
    /// Loads the Taigi words of the input mode and the English ones.
    fn load(&mut self, config: &AppConfig) {
        if self.loaded == config.input_mode {
            return;
        }
        // Nothing waits for them.
        let early = self.list(config, "hello", None, false);
        assert!(!early.iter().any(is_english), "{}", config.input_mode);
        let path = |name: &str| {
            let folder = concat!(
                env!("CARGO_MANIFEST_DIR"),
                "/../../ios/Sources/TaigiKeyboard/Input/SwipeTyping/"
            );
            format!("{folder}{name}")
        };
        let prepare = touch_request::Method::Prepare(PrepareTouch {
            network_path: path("swipe_network.kvsw"),
            english_words_path: path("english_words.txt"),
            english_bigrams_path: path("english_bigrams.bin"),
        });
        let method = Some(prepare);
        let request = request::Payload::Touch(TouchRequest { method });
        let answer = roundtrip(config.clone(), 0, request);
        assert_eq!(answer.error, ErrorCode::Ok as i32);
        self.loaded.clone_from(&config.input_mode);
    }

    /// The list for `letters`, a composition of their own.
    fn list(
        &mut self,
        config: &AppConfig,
        letters: &str,
        pending_word: Option<PendingWord>,
        shows_typed_first: bool,
    ) -> Vec<CandidateMessage> {
        self.start(config, letters);
        self.fetch(config, pending_word, shows_typed_first)
    }

    fn start(&mut self, config: &AppConfig, letters: &str) {
        self.generation += 1;
        let text = letters.to_owned();
        let start = composing_request::Method::Start(Start { text });
        composing(config.clone(), self.generation, start, None);
    }

    fn fetch(
        &self,
        config: &AppConfig,
        pending_word: Option<PendingWord>,
        shows_typed_first: bool,
    ) -> Vec<CandidateMessage> {
        let fetch = composing_request::Method::FetchAtPos(FetchAtPos {
            literal_roman_candidate_disabled: !shows_typed_first,
            pending_word,
            ..FetchAtPos::default()
        });
        let answer = composing(config.clone(), self.generation, fetch, None);
        answer.continuous.unwrap_or_default().candidates
    }

    /// Picks `word` for the letters that begin the composition.
    fn pick(&self, config: &AppConfig, word: &CommitContinuous) {
        let pick = composing_request::Method::CommitContinuous(word.clone());
        composing(config.clone(), self.generation, pick, None);
    }

    /// What a swipe along `letters` may mean, where `previous` is sent as the word before it.
    fn read(&self, config: &AppConfig, letters: &str, previous: &str) -> Vec<TouchReading> {
        let swipe = ReadSwipe {
            previous_word: previous.to_owned(),
            ..swipe(letters)
        };
        self.answer(config, swipe).readings
    }

    fn answer(&self, config: &AppConfig, swipe: ReadSwipe) -> SwipeReadings {
        let method = Some(touch_request::Method::ReadSwipe(swipe));
        let request = request::Payload::Touch(TouchRequest { method });
        let answer = roundtrip(config.clone(), self.generation, request);
        let Some(response::Payload::Touch(touch)) = answer.payload else {
            panic!("{answer:?}");
        };
        match touch.result {
            Some(touch_response::Result::SwipeReadings(swipe)) => swipe,
            other => panic!("{other:?}"),
        }
    }
}

/// The list without English words, as every keyboard has it that does not ask for them.
fn today(mode: &str, letters: &str) -> Vec<CandidateMessage> {
    taigi_alone(mode, letters, None)
}

fn taigi_alone(mode: &str, letters: &str, word: Option<PendingWord>) -> Vec<CandidateMessage> {
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    let config = AppConfig {
        input_mode: mode.to_owned(),
        ..tl_config(true)
    };
    if word.is_some() {
        keyboard.load(&with_english(mode));
    }
    keyboard.list(&config, letters, word, false)
}

fn with_english(mode: &str) -> AppConfig {
    AppConfig {
        input_mode: mode.to_owned(),
        english_in_taigi: true,
        ..tl_config(true)
    }
}

/// The list with English words.
fn mixed(mode: &str, letters: &str, word: Option<PendingWord>) -> Vec<CandidateMessage> {
    mixed_behind(mode, letters, word, false)
}

fn mixed_behind(
    mode: &str,
    letters: &str,
    word: Option<PendingWord>,
    shows_typed_first: bool,
) -> Vec<CandidateMessage> {
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    let config = with_english(mode);
    keyboard.load(&config);
    keyboard.list(&config, letters, word, shows_typed_first)
}

/// What a keyboard sends with typed letters whose touches it does not know.
fn typed(letters: &str, previous_word: &str) -> Option<PendingWord> {
    let nowhere = vec![f32::NAN; letters.chars().count()];
    let typed = ReadTaps {
        typed: letters.to_owned(),
        x: nowhere.clone(),
        y: nowhere,
        previous_word: previous_word.to_owned(),
        ..ReadTaps::default()
    };
    Some(PendingWord {
        origin: Some(pending_word::Origin::Typed(typed)),
        corrects_english: true,
        corrects_taigi: true,
    })
}

fn swiped(readings: &[(&str, f32, bool)]) -> Option<PendingWord> {
    let readings = readings.iter();
    let readings = readings.map(|&(text, probability, is_english)| TouchReading {
        text: text.to_owned(),
        probability,
        is_english,
    });
    let readings = readings.collect();
    Some(PendingWord {
        origin: Some(pending_word::Origin::Swiped(SwipeReadings {
            readings,
            ..Default::default()
        })),
        ..PendingWord::default()
    })
}

fn is_english(row: &CandidateMessage) -> bool {
    row.cell_script() == CellScript::English
}

/// The text of the first row, where that is an English one.
fn leading(rows: &[CandidateMessage]) -> Option<&str> {
    let first = rows.first().filter(|row| is_english(row));
    first.map(|row| &*row.roman)
}

fn without_english(mut rows: Vec<CandidateMessage>) -> Vec<CandidateMessage> {
    rows.retain(|row| !is_english(row));
    rows
}

fn texts(rows: Vec<CandidateMessage>) -> Vec<String> {
    rows.into_iter().map(|row| row.display_text).collect()
}

#[test]
fn nothing_changes_for_a_keyboard_that_does_not_ask() {
    if !production_lexicon_ready() {
        return;
    }
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    for mode in ["tl", "poj", "tps", "english"] {
        let config = AppConfig {
            input_mode: mode.to_owned(),
            ..tl_config(true)
        };
        for letters in ["hello", "taigi", "ok", "mp3", "i"] {
            let plain = keyboard.list(&config, letters, None, true);
            let word = typed(letters, "the");
            let sent = keyboard.list(&config, letters, word, true);
            assert_eq!(plain, sent, "{mode} {letters}");
        }
    }
}

#[test]
fn other_input_modes_have_no_english_among_others() {
    if !production_lexicon_ready() {
        return;
    }
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    for mode in ["tps", "english"] {
        let config = AppConfig {
            input_mode: mode.to_owned(),
            english_in_taigi: true,
            ..tl_config(true)
        };
        let rows = keyboard.list(&config, "hello", typed("hello", ""), true);
        assert!(!rows.iter().any(is_english), "{mode}");
    }
}

/// Half of these would become Hanji: 彼llo, 細nd, 五d, 的mail, 五gle.
#[test]
fn letters_that_are_no_taigi_lead_as_the_english_word_they_are() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        for (letters, word) in [
            ("hello", "hello"),
            ("send", "send"),
            ("good", "good"),
            ("email", "email"),
            ("google", "Google"),
            ("typing", "typing"),
            ("facebook", "Facebook"),
            ("Hello", "Hello"),
            ("HELLO", "HELLO"),
            // In no list, and with a slip in it.
            ("qwrtz", "qwrtz"),
            ("helko", "hello"),
            // Beside the sign stands no syllable of Taigi.
            ("mp3", "mp3"),
            ("t-shirt", "t-shirt"),
            // 一's.
            ("it's", "it's"),
            ("i'm", "I'm"),
        ] {
            let rows = mixed(mode, letters, typed(letters, ""));
            assert_eq!(leading(&rows), Some(word), "{mode} {letters}");
            assert_eq!(rows[0].consumed_span_end as usize, letters.len());
            // The Taigi candidates are there as before, behind it.
            assert_eq!(
                without_english(rows),
                today(mode, letters),
                "{mode} {letters}"
            );
        }
    }
}

#[test]
fn taigi_keeps_its_candidates_and_has_an_english_word_near_them() {
    if !production_lexicon_ready() {
        return;
    }
    for (letters, is_word) in [
        ("taigi", false),
        ("gua", false),
        ("beh", false),
        ("tsiah", false),
        ("bangkah", false),
        ("gualaikhuann", false),
        ("tai5gi2", false),
        ("tai-gi", false),
        ("i", false),
        ("line", true),
        ("single", true),
        ("ai", true),
        ("in", true),
    ] {
        let rows = mixed("tl", letters, typed(letters, ""));
        let mut today = today("tl", letters);
        assert_eq!(rows[0], today[0], "{letters}");
        let mut near = rows[..6.min(rows.len())].iter();
        let found = near.any(|row| is_english(row) && row.roman.eq_ignore_ascii_case(letters));
        assert_eq!(found, is_word, "{letters}");
        // 𪜶 is also listed by its romanization alone: one `in` is enough.
        today.retain(|row| !found || row.hanji.is_some() || row.roman != letters);
        assert!(without_english(rows) == today, "{letters}");
    }
}

/// 惡 and 屋 alone are rarer than a word that is said in both languages.
#[test]
fn ok_comes_before_the_taigi_words_it_spells() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        let rows = mixed(mode, "ok", typed("ok", ""));
        assert_eq!(leading(&rows), Some("ok"), "{mode}");
        assert_eq!(rows[1].hanji.as_deref(), Some("惡"), "{mode}");
        assert_eq!(without_english(rows), today(mode, "ok"), "{mode}");
    }
}

/// 半暝 by the first letters of its syllables is common enough to stay in front, 山葵 is not.
#[test]
fn a_common_word_stays_in_front_by_its_first_letters_too() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        let rows = mixed(mode, "pm", typed("pm", ""));
        assert_eq!(rows[0].canonical_tl, "puànn-mî", "{mode}");
        assert_eq!(leading(&rows[1..]), Some("pm"), "{mode}");
        assert_eq!(without_english(rows), today(mode, "pm"), "{mode}");
    }
    assert_eq!(today("tl", "usb")[0].canonical_tl, "ua-sá-bih");
    let rows = mixed("tl", "usb", typed("usb", ""));
    assert_eq!(leading(&rows), Some("USB"));
}

/// One key beside the one meant: 看覓, 彼號聲, 台語, 我欲. And 台語 with an English word behind it.
/// What was typed is the next candidate, in case it was meant.
#[test]
fn taigi_with_a_slip_in_it_stays_in_front() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        for letters in ["khusnnbe", "hitlohwsiann", "taj-gi", "gusbeh", "taigihello"] {
            let rows = mixed(mode, letters, typed(letters, ""));
            let today = today(mode, letters);
            assert_eq!(rows[0], today[0], "{mode} {letters}");
            assert_eq!(leading(&rows[1..]), Some(letters), "{mode} {letters}");
            assert_eq!(without_english(rows), today, "{mode} {letters}");
        }
    }
}

/// The same where it is known that the key was hit on the line to the one meant (§71): 台語 is the
/// list's own then, and no Space leaves the letter in the text.
#[test]
fn taigi_hit_beside_its_keys_is_put_right_in_front_of_english() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        // `r` beside `t`.
        let word = pressed("raigi", &[(0, 0.45)]);
        let rows = mixed(mode, "raigi", Some(word.clone()));
        let first = (rows[0].hanji.as_deref(), rows[0].buffer_index);
        assert_eq!(first, (Some("台語"), 1), "{mode}");
        assert_eq!(leading(&rows[1..]), Some("raigi"), "{mode}");
        let alone = taigi_alone(mode, "raigi", Some(word));
        assert_eq!(without_english(rows), alone, "{mode}");
    }
}

/// `out` with its `o` hit on the side of the `p` is `put`, 不, if the letters are no word of
/// anything. But they are one.
#[test]
fn an_english_word_is_no_slip_in_taigi() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        let word = pressed("out", &[(0, 0.4)]);
        let alone = taigi_alone(mode, "out", Some(word.clone()));
        assert_eq!(alone[0].hanji.as_deref(), Some("不"), "{mode}");
        let rows = mixed(mode, "out", Some(word));
        assert_eq!(leading(&rows), Some("out"), "{mode}");
        // `k` beside `l`.
        let hello = mixed(mode, "helko", Some(pressed("helko", &[(3, 0.45)])));
        assert_eq!(leading(&hello), Some("hello"), "{mode}");
    }
}

/// Nor are Taigi words with an English one typed on to them: 快樂 York, one key of which was hit a
/// third of a key off its middle, and 一 as long as `designer` is being typed behind it.
#[test]
fn an_english_word_typed_on_to_a_taigi_one_is_no_slip_either() {
    if !production_lexicon_ready() {
        return;
    }
    for (mode, letters, hanji) in [
        ("tl", "khuailokyork", "快樂"),
        ("tl", "tsitdesig", "一"),
        ("poj", "khoailokyork", "快樂"),
        ("poj", "chitdesig", "一"),
    ] {
        for at in 0..letters.len() {
            for beside in [-0.3, 0.3] {
                let word = pressed(letters, &[(at, beside)]);
                let first = &mixed(mode, letters, Some(word))[0];
                let read = (first.buffer_index, first.hanji.as_deref());
                assert_eq!(read, (0, Some(hanji)), "{mode} {letters} {at} {beside}");
            }
        }
    }
}

/// A name that is in no list stays in front of the Taigi words that are nearly it.
#[test]
fn a_name_is_no_slip_in_taigi() {
    if !production_lexicon_ready() {
        return;
    }
    // 君真 `kun-tsin`, 評斷 `phîng-tuàn` and 法 `hoat` with slips in them.
    for (mode, name, at) in [
        ("tl", "knutson", 1),
        ("tl", "zhongyuan", 0),
        ("poj", "hyatt", 0),
    ] {
        let rows = mixed(mode, name, Some(pressed(name, &[(at, 0.3)])));
        assert_eq!(leading(&rows), Some(name));
        let typed = rows.iter().filter(|row| row.roman == name).count();
        assert_eq!(typed, 1, "{name} is there twice");
        assert!(rows.iter().any(|row| row.buffer_index > 0), "{name}");
    }
}

/// `in` is 𪜶 until the word before it is English.
#[test]
fn an_english_word_is_followed_by_another() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        let alone = mixed(mode, "in", typed("in", ""));
        assert_eq!(leading(&alone), None);
        let after = mixed(mode, "in", typed("in", "typing"));
        assert_eq!(leading(&after), Some("in"));
    }
}

/// The pick of an English word with the space behind it.
fn english_pick(word: &str) -> CommitContinuous {
    CommitContinuous {
        canonical_text: word.to_owned(),
        roman: word.to_owned(),
        consumed_bytes: word.len() as u32 + 1,
        script: CommitScript::English as i32,
        ..CommitContinuous::default()
    }
}

/// The pick of 台語 with the space behind it.
fn taigi_pick() -> CommitContinuous {
    CommitContinuous {
        canonical_text: "台語".to_owned(),
        roman: "tâi-gí".to_owned(),
        association_tl: "tâi-gí".to_owned(),
        hanji: Some("台語".to_owned()),
        consumed_bytes: 6,
        syllable_count: 2,
        script: CommitScript::Lead as i32,
        ..CommitContinuous::default()
    }
}

/// The word picked in front of the letters is the one before them, whatever the document ends in.
#[test]
fn a_word_picked_within_the_composition_counts_as_the_one_before() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        // What the keyboard sends of the document is the other word each time.
        for (letters, pick, before, is_first) in [
            ("typing in", english_pick("typing"), "", true),
            ("taigi in", taigi_pick(), "typing", false),
        ] {
            let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
            let config = AppConfig {
                input_mode: mode.to_owned(),
                english_in_taigi: true,
                ..tl_config(true)
            };
            keyboard.load(&config);
            keyboard.start(&config, letters);
            keyboard.pick(&config, &pick);
            let rows = keyboard.fetch(&config, typed("in", before), false);
            let lead = is_first.then_some("in");
            assert_eq!(leading(&rows), lead, "{mode} {letters}");
        }
    }
}

/// The letters count, whatever the keyboard says was typed.
#[test]
fn what_is_sent_of_other_letters_is_passed_over() {
    if !production_lexicon_ready() {
        return;
    }
    let plain = mixed("tl", "hello", None);
    assert_eq!(leading(&plain), Some("hello"));
    assert_eq!(mixed("tl", "hello", typed("help", "typing")), plain);
    let moved_on = swiped(&[("ten", 0.7, true), ("tan", 0.2, false)]);
    assert_eq!(mixed("tl", "hello", moved_on), plain);
}

#[test]
fn a_word_without_its_touches_lists_no_english() {
    if !production_lexicon_ready() {
        return;
    }
    let mut word = typed("hello", "");
    let origin = word.as_mut().and_then(|word| word.origin.as_mut());
    if let Some(pending_word::Origin::Typed(typed)) = origin {
        typed.x.clear();
    }
    assert_eq!(mixed("tl", "hello", word), today("tl", "hello"));
}

#[test]
fn the_letters_as_typed_are_there_once() {
    if !production_lexicon_ready() {
        return;
    }
    let list = |letters: &str| texts(mixed_behind("tl", letters, typed(letters, ""), true));
    let times = |list: &[String], word: &str| list.iter().filter(|text| *text == word).count();
    let hello = list("hello");
    assert_eq!((&*hello[0], times(&hello, "hello")), ("hello", 1));
    assert_eq!(list("taigi")[..2], ["taigi", "台語"]);
    let ok = list("ok");
    assert_eq!((&*ok[0], times(&ok, "ok")), ("ok", 1));
}

#[test]
fn a_swiped_word_brings_its_english_readings() {
    if !production_lexicon_ready() {
        return;
    }
    let english = mixed(
        "tl",
        "ten",
        swiped(&[("ten", 0.7, true), ("tan", 0.2, false)]),
    );
    assert_eq!(leading(&english), Some("ten"));
    assert_eq!(without_english(english), today("tl", "ten"));
    let taigi = mixed(
        "tl",
        "tan",
        swiped(&[("tan", 0.9, false), ("ten", 0.1, true)]),
    );
    assert!(!is_english(&taigi[0]) && taigi[1].roman == "ten");
}

/// What a swipe along `letters` may mean where nothing is composed, after the word `previous`.
fn read(mode: &str, english_in_taigi: bool, letters: &str, previous: &str) -> Vec<TouchReading> {
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    let config = |english_in_taigi| AppConfig {
        input_mode: mode.to_owned(),
        english_in_taigi,
        ..tl_config(true)
    };
    keyboard.load(&config(true));
    keyboard.generation += 1;
    keyboard.read(&config(english_in_taigi), letters, previous)
}

/// How likely `too` is among `readings`, which `way` in front of it makes likelier.
fn share_of_too(readings: &[TouchReading]) -> f32 {
    let too = readings
        .iter()
        .find(|word| word.is_english && word.text == "too");
    too.map_or(0.0, |word| word.probability)
}

#[test]
fn a_swipe_is_read_as_the_words_of_both_languages() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        for word in ["friday", "facebook", "because"] {
            let first = &read(mode, true, word, "")[0];
            assert!(first.is_english, "{mode} {word}: {first:?}");
            assert_eq!(first.text.to_lowercase(), word);
        }
        // The word before counts as in English.
        let share = |previous| share_of_too(&read(mode, true, "to", previous));
        assert!(share("way") > 2.0 * share(""), "{mode}");
    }
}

/// Where a swipe was taken back, the word picked before it is the one before the next.
#[test]
fn a_swipe_follows_the_word_picked_within_the_composition() {
    if !production_lexicon_ready() {
        return;
    }
    for mode in MODES {
        let alone = share_of_too(&read(mode, true, "to", ""));
        // What the keyboard sends of the document is the other word each time.
        for (letters, pick, sent, is_after_way) in [
            ("way t", english_pick("way"), "", true),
            ("taigi t", taigi_pick(), "way", false),
        ] {
            let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
            let config = AppConfig {
                input_mode: mode.to_owned(),
                english_in_taigi: true,
                ..tl_config(true)
            };
            keyboard.load(&config);
            keyboard.start(&config, letters);
            keyboard.pick(&config, &pick);
            let delete = composing_request::Method::DeleteBackward(DeleteBackward {});
            composing(config.clone(), keyboard.generation, delete, None);
            let share = share_of_too(&keyboard.read(&config, "to", sent));
            assert_eq!(share > 2.0 * alone, is_after_way, "{mode} {letters}");
        }
    }
}

/// Swiping Taigi with the English words on gives the words it gives without them, in their order.
/// The words of both thumbs, behind `standing_text` that the first `standing` touches wrote.
fn drawn(
    mode: &str,
    touches: &[(Half, f32, &str)],
    standing: u32,
    standing_text: &str,
) -> Vec<SwipedWord> {
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    let config = AppConfig {
        input_mode: mode.to_owned(),
        english_in_taigi: true,
        ..tl_config(true)
    };
    keyboard.load(&config);
    keyboard.generation += 1;
    let mut swipe = thumbs(touches);
    let thumbs = swipe.thumbs.as_mut().unwrap();
    (thumbs.standing, thumbs.standing_text) = (standing, standing_text.to_owned());
    keyboard.answer(&config, swipe).words
}

#[test]
fn both_thumbs_write_words_of_both_languages() {
    if !production_lexicon_ready() {
        return;
    }
    let (left, right) = (Half::Left, Half::Right);
    let something = [(left, 0.0, "setg"), (right, 0.06, "omhin")];
    let tsiah = [(left, 0.0, "tsa"), (right, 0.14, "ih")];
    let later = |strokes: [(Half, f32, &'static str); 2]| {
        strokes.map(|(half, start, keys)| (half, start + 2.5, keys))
    };
    for mode in MODES {
        let tsiah = if mode == "tl" {
            tsiah
        } else {
            [(left, 0.0, "ca"), (right, 0.03, "hih")]
        };
        let taigi = if mode == "tl" { "tsiah" } else { "chiah" };
        for (strokes, expected) in [
            (something.to_vec(), vec![("something", true)]),
            (tsiah.to_vec(), vec![(taigi, false)]),
            (
                [tsiah, later(something)].concat(),
                vec![(taigi, false), ("something", true)],
            ),
            (
                [something, later(tsiah)].concat(),
                vec![("something", true), (taigi, false)],
            ),
        ] {
            let words = drawn(mode, &strokes, 0, "");
            assert!(words.iter().all(|word| word.touches == 2), "{words:?}");
            let best = words.iter().map(|word| &word.readings[0]);
            let best: Vec<_> = best.map(|word| (&word.text[..], word.is_english)).collect();
            assert_eq!(best, expected);
        }
    }
}

/// `to` after `way`, which is no Taigi, whether the touches drew it just now or it stands already.
#[test]
fn a_word_of_both_thumbs_follows_an_english_one() {
    if !production_lexicon_ready() {
        return;
    }
    let to = |before: &'static str, standing: u32| {
        let strokes = [(Half::Left, 0.0, before), (Half::Left, 0.9, "to")];
        let words = drawn("tl", &strokes, standing, before);
        assert_eq!(words.len(), 2, "{words:?}");
        share_of_too(&words[1].readings)
    };
    for standing in [0, 1] {
        let (english, taigi) = (to("way", standing), to("gua", standing));
        assert!(english > taigi, "{english} {taigi}");
    }
}

#[test]
fn taigi_swipes_keep_their_readings() {
    if !production_lexicon_ready() {
        return;
    }
    for letters in ["taigi", "gua", "pah", "tsit", "lang", "beh"] {
        let today = read("tl", false, letters, "");
        assert!(!today.iter().any(|word| word.is_english));
        let mut both = read("tl", true, letters, "");
        assert!(!both[0].is_english, "{letters}: {both:?}");
        both.retain(|word| !word.is_english);
        let texts = |words: &[TouchReading]| -> Vec<String> {
            words.iter().map(|word| word.text.clone()).collect()
        };
        assert_eq!(texts(&both), texts(&today), "{letters}");
    }
}

/// Whoever files 哈囉 in their dictionary wants it written for its letters.
#[cfg(feature = "user-data")]
#[test]
fn a_word_of_the_users_dictionary_stays_first() {
    if !production_lexicon_ready() {
        return;
    }
    let directory = tempfile::tempdir().unwrap();
    common::open_user_data(directory.path());
    let stores = common::user_data_stores();
    let entry = userdata::CustomDictionaryRow::new("hà-lóo", "哈囉");
    stores.custom_dictionary.upsert(&entry).unwrap();
    for mode in MODES {
        let rows = mixed(mode, "haloo", typed("haloo", ""));
        assert_eq!(rows[0].hanji.as_deref(), Some("哈囉"), "{mode}");
        // What only begins it is not the word.
        let begun = mixed(mode, "halo", typed("halo", ""));
        assert_eq!(leading(&begun), Some("halo"), "{mode}");
    }
}
