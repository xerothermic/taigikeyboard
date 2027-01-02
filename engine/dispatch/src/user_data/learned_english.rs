//! The English words typing has taught the keyboard, for the touch reader
//! (`crate::touch`). Only a platform that reads English key presses keeps any
//! (`OpenUserData.learns_english`).

use std::sync::Arc;

use protos::engine::WordFinish;
use touch::english::{learned_words, Learned};
use touch::learning::Use;
use touch::vocabulary::Vocabulary;
use touch::TouchError;
use userdata::{LearnedEnglishStore, UserDataHandle};

fn store() -> Option<&'static LearnedEnglishStore> {
    let stores = UserDataHandle::instance().stores()?;
    stores.learned_english.as_ref()
}

/// The learned words, none until their file is open. Never waits for it.
pub(crate) fn words(touch: &touch::EngineHandle) -> Result<Arc<Vocabulary>, TouchError> {
    let learned = store().map(LearnedEnglishStore::words).unwrap_or_default();
    touch.learned_words(learned.version, || {
        learned_words(learned.words.iter().map(|word| Learned {
            written: &word.written,
            uses: word.count,
            days_unused: word.days_unused,
        }))
    })
}

/// Counts one use of a word. Queued on the store's worker.
pub(crate) fn record(used: &Use, finish: WordFinish) {
    if let Some(store) = store() {
        store.record(&used.word, used.shows_case, finish);
    }
}

/// Reads the words again, off this thread: another process may have changed
/// them.
pub(crate) fn refresh() {
    if let Some(store) = store() {
        store.refresh();
    }
}
