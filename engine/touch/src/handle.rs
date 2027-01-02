//! `EngineHandle`: what reading swipes needs, loaded once and shared by every
//! thread. A part is loaded under its own lock, so a swipe that comes while
//! the background still loads waits for that load instead of starting one.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use mmap_host::MmapHandle;
use once_cell::sync::OnceCell;

use crate::english::English;
use crate::error::TouchError;
use crate::mixed::TaigiWords;
use crate::network::Network;
use crate::vocabulary::Vocabulary;

/// The bundled data files.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Files {
    /// The network that reads a path.
    pub network: PathBuf,
    /// The English words.
    pub english_words: PathBuf,
    /// The English word pairs.
    pub english_bigrams: PathBuf,
}

/// The dictionary the Taigi words were made from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TaigiScope {
    /// Whether its readings are POJ rather than TL.
    pub poj: bool,
    /// The dictionary sources switched on.
    pub sources: u32,
    /// Which installation of the dictionary.
    pub installation: u64,
}

/// The loaded parts; [`EngineHandle::instance`] is the process's one.
#[derive(Default)]
pub struct EngineHandle {
    files: Mutex<Option<Files>>,
    network: Slot<PathBuf, Network>,
    english: Slot<(PathBuf, PathBuf), English>,
    taigi: Slot<TaigiScope, TaigiWords>,
    own_words: Mutex<Arc<Vocabulary>>,
    learned_words: Slot<u64, Vocabulary>,
}

impl EngineHandle {
    /// The process-wide handle, made on first use.
    pub fn instance() -> &'static Self {
        static HANDLE: OnceCell<EngineHandle> = OnceCell::new();
        HANDLE.get_or_init(Self::default)
    }

    /// Names the data files; each is opened when it is first needed.
    pub fn set_files(&self, files: Files) {
        *self.files.lock().expect("touch files mutex poisoned") = Some(files);
    }

    fn files(&self) -> Result<Files, TouchError> {
        self.files
            .lock()
            .expect("touch files mutex poisoned")
            .clone()
            .ok_or(TouchError::NotPrepared)
    }

    /// The network.
    pub fn network(&self) -> Result<Arc<Network>, TouchError> {
        self.network.get(self.files()?.network, |path: &PathBuf| {
            Ok(Network::from_bytes(
                MmapHandle::open_readonly(Path::new(path))?.as_slice(),
            )?)
        })
    }

    /// The English words.
    pub fn english(&self) -> Result<Arc<English>, TouchError> {
        let files = self.files()?;
        self.english.get(
            (files.english_words, files.english_bigrams),
            |(words, pairs)| English::open(words, pairs),
        )
    }

    /// The English words if they are loaded: for a caller that must not wait for them.
    pub fn english_at_hand(&self) -> Option<Arc<English>> {
        let files = self.files().ok()?;
        self.english
            .at_hand(&(files.english_words, files.english_bigrams))
    }

    /// The user's own English words.
    pub fn own_words(&self) -> Arc<Vocabulary> {
        Arc::clone(&self.own_words.lock().expect("own words mutex poisoned"))
    }

    /// Takes the user's own English words, in place of the ones before.
    pub fn set_own_words(&self, words: Vocabulary) {
        *self.own_words.lock().expect("own words mutex poisoned") = Arc::new(words);
    }

    /// The English words the keyboard has learned, made by `make` where the last ones were of
    /// another `version`.
    pub fn learned_words(
        &self,
        version: u64,
        make: impl FnOnce() -> Vocabulary,
    ) -> Result<Arc<Vocabulary>, TouchError> {
        self.learned_words.get(version, |_| Ok(make()))
    }

    /// The Taigi words of `scope`, made by `make` where the last ones were of another.
    pub fn taigi(
        &self,
        scope: TaigiScope,
        make: impl FnOnce() -> Result<TaigiWords, TouchError>,
    ) -> Result<Arc<TaigiWords>, TouchError> {
        self.taigi.get(scope, |_| make())
    }

    /// The Taigi words of `scope` if they are loaded: for a caller that must not wait for them.
    pub fn taigi_at_hand(&self, scope: TaigiScope) -> Option<Arc<TaigiWords>> {
        self.taigi.at_hand(&scope)
    }
}

/// One loaded part, and what it was loaded from.
struct Slot<K, T> {
    /// Held for as long as a part is loaded: who wants one waits for it.
    loading: Mutex<()>,
    /// Never held for longer than it takes to look.
    loaded: Mutex<Option<(K, Arc<T>)>>,
}

impl<K, T> Default for Slot<K, T> {
    fn default() -> Self {
        Self {
            loading: Mutex::new(()),
            loaded: Mutex::new(None),
        }
    }
}

impl<K: PartialEq, T> Slot<K, T> {
    fn get(
        &self,
        key: K,
        load: impl FnOnce(&K) -> Result<T, TouchError>,
    ) -> Result<Arc<T>, TouchError> {
        let _loading = self.loading.lock().expect("touch slot mutex poisoned");
        if let Some(part) = self.at_hand(&key) {
            return Ok(part);
        }
        // The old part goes first: two at once would double the memory.
        self.set(None);
        let part = Arc::new(load(&key)?);
        self.set(Some((key, Arc::clone(&part))));
        Ok(part)
    }

    /// The part if it is the one of `key`. None while another thread loads one.
    fn at_hand(&self, key: &K) -> Option<Arc<T>> {
        let slot = self.loaded.lock().expect("touch slot mutex poisoned");
        let (loaded, part) = slot.as_ref()?;
        (loaded == key).then(|| Arc::clone(part))
    }

    fn set(&self, part: Option<(K, Arc<T>)>) {
        *self.loaded.lock().expect("touch slot mutex poisoned") = part;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    fn scope(sources: u32) -> TaigiScope {
        TaigiScope {
            poj: false,
            sources,
            installation: 1,
        }
    }

    #[test]
    fn nothing_is_read_before_the_files_are_named() {
        let handle = EngineHandle::default();
        assert!(matches!(handle.network(), Err(TouchError::NotPrepared)));
        assert!(matches!(handle.english(), Err(TouchError::NotPrepared)));
        handle.set_files(Files {
            network: "/no/such/file".into(),
            ..Files::default()
        });
        assert!(matches!(handle.network(), Err(TouchError::File(_))));
    }

    #[test]
    fn a_part_is_made_once_for_what_it_is_made_from() {
        let handle = EngineHandle::default();
        let made = Cell::new(0);
        let words = |sources| {
            let make = || {
                made.set(made.get() + 1);
                Ok(TaigiWords::default())
            };
            handle.taigi(scope(sources), make).unwrap();
            made.get()
        };
        assert_eq!(
            [words(1), words(1), words(2), words(2), words(1)],
            [1, 1, 2, 2, 3]
        );
    }

    #[test]
    fn a_failed_load_is_tried_again() {
        let handle = EngineHandle::default();
        let failed = handle.taigi(scope(1), || {
            Err(TouchError::Dictionary("closed".to_owned()))
        });
        assert!(failed.is_err());
        assert!(handle.taigi(scope(1), || Ok(TaigiWords::default())).is_ok());
    }

    #[test]
    fn who_must_not_wait_gets_what_is_there() {
        let handle = EngineHandle::default();
        assert!(handle.english_at_hand().is_none());
        assert!(handle.taigi_at_hand(scope(1)).is_none());
        let while_loading = || {
            assert!(handle.taigi_at_hand(scope(1)).is_none());
            Ok(TaigiWords::default())
        };
        let loaded = handle.taigi(scope(1), while_loading).unwrap();
        let at_hand = handle.taigi_at_hand(scope(1)).unwrap();
        assert!(Arc::ptr_eq(&loaded, &at_hand));
        assert!(handle.taigi_at_hand(scope(2)).is_none());
        // Another thread asks for the part at this moment, or waits for it.
        let _asking = handle.taigi.loading.lock().unwrap();
        assert!(handle.taigi_at_hand(scope(1)).is_some());
    }
}
