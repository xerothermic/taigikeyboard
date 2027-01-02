//! The English words typing has taught the keyboard, in a
//! `learned_english.db` of their own: learning data, cleared with the rest of
//! it and not part of the `.taigi` backup. What a finished word may teach is
//! the touch reader's to say (`touch::learning`); how many uses it takes is
//! decided here, by what the file holds at that moment: the iOS app and its
//! keyboard have it open at the same time.
//!
//! Reading touches asks for the words at every key, so they are held in
//! memory too ([`LearnedEnglishStore::words`]), read from the file by the
//! store's worker alone: once it is open, after each change made here, and
//! where the other process may have made one
//! ([`LearnedEnglishStore::refresh`]).

use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};

use protos::engine::WordFinish;
use rusqlite::{params, Connection, OptionalExtension};

use crate::database::{
    immediate_transaction, migrate_to_version, JournalMode, StoreSchema, UserDataDatabase,
    UserDataDatabaseError,
};

const TABLE_NAME: &str = "learned_english";
/// The words typed once so far: a second time and they are learned.
const SEEN_TABLE_NAME: &str = "seen_english";
const SCHEMA_VERSION: i64 = 1;

/// The learned words as the Learning Records page reads them.
pub(crate) const LEARNING_TABLE: crate::learning_records::Table = crate::learning_records::Table {
    name: TABLE_NAME,
    identity: ["written", "''"],
    count: "count",
    count_share: None,
    last_used: "last_used",
    delete_dependents: None,
};

/// One learned word.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LearnedEnglishWord {
    /// The word the way the user writes it.
    pub written: String,
    /// How often it was used.
    pub count: u32,
    /// Whole days since it was last used.
    pub days_unused: u32,
}

/// The learned words at one moment.
#[derive(Debug, Default)]
pub struct LearnedEnglish {
    /// Another number for other words, for who makes something of them.
    pub version: u64,
    /// The words, in no order that says anything.
    pub words: Vec<LearnedEnglishWord>,
}

/// Counts the uses of the user's own English words and keeps those used
/// often enough.
pub struct LearnedEnglishStore {
    pub(crate) database: UserDataDatabase,
    words: Arc<Mutex<Arc<LearnedEnglish>>>,
    most_words: usize,
    most_seen: usize,
}

/// One use of a word, by its spelling in lower case.
struct WordUse {
    word: String,
    written: String,
    shows_case: bool,
    finish: WordFinish,
}

impl LearnedEnglishStore {
    /// Learned words kept; past it the one unused for longest goes.
    pub const MAX_ENTRIES: usize = 2_000;
    /// Words kept that were typed once; past it the oldest goes.
    pub const MAX_SEEN: usize = 500;
    /// For how many days they are.
    const DAYS_SEEN: u32 = 30;
    /// Largest count a word can carry.
    const MAX_COUNT: u32 = 1_000_000;

    /// The caps are injectable ONLY so a test can reach them.
    pub fn new(path: PathBuf, journal: JournalMode, most_words: usize, most_seen: usize) -> Self {
        Self {
            database: UserDataDatabase::new(
                "LearnedEnglishStore",
                path,
                journal,
                StoreSchema {
                    apply: apply_schema,
                    max_known_version: SCHEMA_VERSION,
                    marks_takeover_on_open: true,
                },
            ),
            words: Arc::default(),
            most_words,
            most_seen,
        }
    }

    /// True once the file is open.
    pub fn is_ready(&self) -> bool {
        self.database.is_ready()
    }

    /// Opens the file and reads its words, off the calling thread.
    pub fn open(&self) {
        self.database.open();
        self.refresh();
    }

    /// The same, waiting for it and for every use recorded so far.
    pub fn open_blocking(&self) {
        self.open();
        self.database.wait_for_queued_writes();
    }

    /// The learned words as last read from the file; none until it is open.
    /// Never waits for the file.
    pub fn words(&self) -> Arc<LearnedEnglish> {
        Arc::clone(&self.words.lock().unwrap_or_else(PoisonError::into_inner))
    }

    /// Reads the words again, off the calling thread: another process may
    /// have changed the file.
    pub fn refresh(&self) {
        let words = Arc::clone(&self.words);
        self.database
            .write(move |connection| publish(connection, &words));
    }

    /// Counts one use of the word `written`, which `finish` brought into the
    /// text. A word not learned yet is learned at once where the user chose
    /// it, else the second time it was typed. `shows_case`: its capitals are
    /// the user's. Queued and best-effort.
    pub fn record(&self, written: &str, shows_case: bool, finish: WordFinish) {
        let word_use = WordUse {
            word: written.to_lowercase(),
            written: written.to_owned(),
            shows_case,
            finish,
        };
        let (most_words, most_seen) = (self.most_words, self.most_seen);
        let words = Arc::clone(&self.words);
        self.database.write(move |connection| {
            immediate_transaction::<_, rusqlite::Error>(connection, |connection| {
                forget_seen_long_ago(connection)?;
                // What the keyboard wrote was learned; here it is forgotten since.
                if word_use.count(connection)? || word_use.finish == WordFinish::Written {
                    return Ok(());
                }
                match word_use.take_seen(connection)? {
                    None if word_use.finish != WordFinish::Chosen => {
                        word_use.note_seen(connection)?;
                        evict_past(SEEN_TABLE_NAME, connection, most_seen)
                    }
                    seen => {
                        word_use.learn(connection, seen)?;
                        evict_past(TABLE_NAME, connection, most_words)
                    }
                }
            })?;
            publish(connection, &words)
        });
    }

    /// Forgets every word, learned or typed once.
    pub fn delete_all(&self) -> Result<(), UserDataDatabaseError> {
        let words = Arc::clone(&self.words);
        self.database.perform(move |connection| {
            immediate_transaction::<_, rusqlite::Error>(connection, |connection| {
                connection.execute(&format!("DELETE FROM {TABLE_NAME};"), [])?;
                connection.execute(&format!("DELETE FROM {SEEN_TABLE_NAME};"), [])?;
                Ok(())
            })?;
            connection.execute("VACUUM;", []).ok();
            Ok(publish(connection, &words)?)
        })
    }
}

impl WordUse {
    /// Counts it where the word is learned already; whether it is.
    fn count(&self, connection: &Connection) -> rusqlite::Result<bool> {
        let known: Option<String> = connection
            .query_row(
                &format!("SELECT written FROM {TABLE_NAME} WHERE word = ?1;"),
                params![self.word],
                |row| row.get(0),
            )
            .optional()?;
        let Some(known) = known else {
            return Ok(false);
        };
        connection.execute(
            &format!(
                "UPDATE {TABLE_NAME}\nSET written = ?2, count = MIN(count + 1, {}), last_used = CURRENT_TIMESTAMP\nWHERE word = ?1;",
                LearnedEnglishStore::MAX_COUNT
            ),
            params![self.word, self.spelling(&known)],
        )?;
        Ok(true)
    }

    /// How the word was written the one time it was typed before, taken from
    /// the words seen once.
    fn take_seen(&self, connection: &Connection) -> rusqlite::Result<Option<String>> {
        connection
            .query_row(
                &format!("DELETE FROM {SEEN_TABLE_NAME} WHERE word = ?1 RETURNING written;"),
                params![self.word],
                |row| row.get(0),
            )
            .optional()
    }

    fn note_seen(&self, connection: &Connection) -> rusqlite::Result<()> {
        connection.execute(
            &format!("INSERT INTO {SEEN_TABLE_NAME} (word, written, last_used)\nVALUES (?1, ?2, CURRENT_TIMESTAMP);"),
            params![self.word, self.written],
        )?;
        Ok(())
    }

    fn learn(&self, connection: &Connection, seen: Option<String>) -> rusqlite::Result<()> {
        let (written, count) = match &seen {
            Some(seen) => (self.spelling(seen), 2),
            None => (self.written.as_str(), 1),
        };
        connection.execute(
            &format!("INSERT INTO {TABLE_NAME} (word, written, count, last_used)\nVALUES (?1, ?2, ?3, CURRENT_TIMESTAMP);"),
            params![self.word, written, count],
        )?;
        Ok(())
    }

    /// How the word is written from now on that was written `known` until
    /// now: as it was written last, where that says anything. Capitals
    /// throughout are shouted as often as they are the spelling, and two
    /// before small letters are mostly a Shift held for too long: only the
    /// user's own choice puts them over others.
    fn spelling<'a>(&'a self, known: &'a str) -> &'a str {
        let has_small = |text: &str| text.contains(char::is_lowercase);
        let may_be_shouted = has_small(known) && !has_small(&self.written);
        let is_meant = self.finish == WordFinish::Chosen
            || !may_be_shouted && !has_shift_held_too_long(&self.written);
        if self.shows_case && is_meant {
            &self.written
        } else {
            known
        }
    }
}

/// Whether `text` begins with two capitals and goes on in small letters.
fn has_shift_held_too_long(text: &str) -> bool {
    let mut letters = text.chars();
    let mut has_capital = || letters.next().is_some_and(char::is_uppercase);
    has_capital() && has_capital() && letters.as_str().starts_with(char::is_lowercase)
}

/// Drops the words typed once, and not a second time in
/// [`LearnedEnglishStore::DAYS_SEEN`] days.
fn forget_seen_long_ago(connection: &Connection) -> rusqlite::Result<()> {
    connection.execute(
        &format!(
            "DELETE FROM {SEEN_TABLE_NAME} WHERE last_used < datetime('now', '-{} days');",
            LearnedEnglishStore::DAYS_SEEN
        ),
        [],
    )?;
    Ok(())
}

/// Drops the rows of `table` past the `most` used last.
fn evict_past(table: &str, connection: &Connection, most: usize) -> rusqlite::Result<()> {
    connection.execute(
        &format!(
            "DELETE FROM {table} WHERE id IN (\n    SELECT id FROM {table} ORDER BY last_used DESC, id DESC LIMIT -1 OFFSET ?1\n);"
        ),
        params![most as i64],
    )?;
    Ok(())
}

/// Puts the words of the file in place of `published`, where they differ.
fn publish(
    connection: &Connection,
    published: &Mutex<Arc<LearnedEnglish>>,
) -> rusqlite::Result<()> {
    let mut statement = connection.prepare_cached(&format!(
        "SELECT written, count, MAX(0, CAST(julianday('now') - julianday(last_used) AS INTEGER))\nFROM {TABLE_NAME} ORDER BY id;"
    ))?;
    let words = statement
        .query_map([], |row| {
            Ok(LearnedEnglishWord {
                written: row.get(0)?,
                count: row.get(1)?,
                days_unused: row.get(2)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    let mut published = published.lock().unwrap_or_else(PoisonError::into_inner);
    if published.words != words {
        let version = published.version + 1;
        *published = Arc::new(LearnedEnglish { version, words });
    }
    Ok(())
}

/// `word` is the word in lower case.
fn apply_schema(connection: &Connection) -> rusqlite::Result<()> {
    migrate_to_version(connection, SCHEMA_VERSION, |connection| {
        connection.execute_batch(&format!(
            "CREATE TABLE {TABLE_NAME} (\n    id INTEGER PRIMARY KEY,\n    word TEXT NOT NULL UNIQUE,\n    written TEXT NOT NULL,\n    count INTEGER NOT NULL,\n    last_used TEXT NOT NULL\n);\nCREATE INDEX idx_learned_english_last_used ON {TABLE_NAME}(last_used);\nCREATE TABLE {SEEN_TABLE_NAME} (\n    id INTEGER PRIMARY KEY,\n    word TEXT NOT NULL UNIQUE,\n    written TEXT NOT NULL,\n    last_used TEXT NOT NULL\n);\nCREATE INDEX idx_seen_english_last_used ON {SEEN_TABLE_NAME}(last_used);"
        ))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{UserDataPaths, UserDataStores, LEARNED_ENGLISH_FILE, TAIGI_APPLICATION_ID};
    use std::path::Path;
    use WordFinish::{Chosen, TakenBack, Typed, Written};

    fn file(directory: &tempfile::TempDir) -> PathBuf {
        directory.path().join(LEARNED_ENGLISH_FILE)
    }

    fn store(directory: &tempfile::TempDir, journal: JournalMode) -> LearnedEnglishStore {
        capped(directory, journal, (100, 100))
    }

    fn capped(
        directory: &tempfile::TempDir,
        journal: JournalMode,
        (most_words, most_seen): (usize, usize),
    ) -> LearnedEnglishStore {
        let store = LearnedEnglishStore::new(file(directory), journal, most_words, most_seen);
        store.open_blocking();
        assert!(store.is_ready());
        store
    }

    /// The learned words with their counts, once every use so far is recorded.
    fn learned(store: &LearnedEnglishStore) -> Vec<(String, u32)> {
        store.database.wait_for_queued_writes();
        let words = &store.words().words;
        words
            .iter()
            .map(|word| (word.written.clone(), word.count))
            .collect()
    }

    fn word(written: &str, count: u32) -> (String, u32) {
        (written.to_owned(), count)
    }

    fn sql(path: &Path, statement: &str) {
        Connection::open(path)
            .unwrap()
            .execute_batch(statement)
            .unwrap();
    }

    fn pragma(path: &Path, name: &str) -> i64 {
        Connection::open(path)
            .unwrap()
            .pragma_query_value(None, name, |row| row.get(0))
            .unwrap()
    }

    #[test]
    fn a_word_is_learned_the_second_time_it_is_typed_or_at_once_when_chosen() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);

        store.record("yeet", true, Typed);
        assert_eq!(learned(&store), []);
        store.record("yeet", true, Typed);
        assert_eq!(learned(&store), [word("yeet", 2)]);

        store.record("Xiulan", true, Chosen);
        assert_eq!(learned(&store), [word("yeet", 2), word("Xiulan", 1)]);

        // Typed once, then insisted on.
        store.record("kubectl", true, Typed);
        store.record("kubectl", true, Chosen);
        assert_eq!(learned(&store)[2], word("kubectl", 2));

        // One Backspace behind a correction may have been for the space.
        store.record("teh", true, TakenBack);
        assert_eq!(learned(&store).len(), 3);
        store.record("teh", true, TakenBack);
        assert_eq!(learned(&store)[3], word("teh", 2));
    }

    #[test]
    fn a_word_typed_once_is_forgotten_after_a_month() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        for (seen, days_ago) in [("recent", 29), ("old", 31)] {
            store.record(seen, true, Typed);
            store.database.wait_for_queued_writes();
            last_used(&file(&directory), "seen_english", seen, days_ago);
        }
        // Any use of any word.
        store.record("any", true, Written);
        store.database.wait_for_queued_writes();
        for (seen, is_learned) in [("old", false), ("recent", true)] {
            store.record(seen, true, Typed);
            let words = learned(&store);
            assert_eq!(words.contains(&word(seen, 2)), is_learned, "{seen}");
        }
    }

    #[test]
    fn every_use_of_a_learned_word_counts_and_none_of_another_the_keyboard_wrote() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        store.record("yeet", true, Chosen);
        for finish in [Typed, Chosen, Written] {
            store.record("yeet", false, finish);
        }
        store.record("gone", false, Written);
        store.record("gone", false, Written);
        assert_eq!(learned(&store), [word("yeet", 4)]);
    }

    #[test]
    fn a_word_is_spelled_the_way_it_was_last_written_on_purpose() {
        // How the word was written at each use, whether that shows its
        // capitals, and how it is spelled then.
        type Use = (&'static str, bool, WordFinish, &'static str);
        let cases: [&[Use]; 6] = [
            // At the start of a sentence the keyboard gives the capital.
            &[
                ("xiulan", false, Chosen, "xiulan"),
                ("Xiulan", true, Typed, "Xiulan"),
                ("xiulan", false, Typed, "Xiulan"),
                ("xiulan", true, Typed, "xiulan"),
            ],
            // Shouted, and insisted on.
            &[
                ("Xiulan", true, Chosen, "Xiulan"),
                ("XIULAN", true, Typed, "Xiulan"),
                ("XIULAN", true, Chosen, "XIULAN"),
                ("XIULAN", false, Written, "XIULAN"),
            ],
            &[("HDR", true, Chosen, "HDR"), ("hdr", false, Typed, "HDR")],
            &[("HDR", true, Chosen, "HDR"), ("Hdr", true, Typed, "Hdr")],
            &[
                ("zo\u{eb}", false, Chosen, "zo\u{eb}"),
                ("ZO\u{cb}", true, Typed, "zo\u{eb}"),
                ("Zo\u{eb}", true, Typed, "Zo\u{eb}"),
            ],
            // Shift held for too long, and the name that is written so.
            &[
                ("Kwame", true, Chosen, "Kwame"),
                ("KWame", true, Typed, "Kwame"),
                ("KWame", true, Chosen, "KWame"),
            ],
        ];
        for uses in cases {
            let directory = tempfile::tempdir().unwrap();
            let store = store(&directory, JournalMode::Delete);
            for (at, (written, shows_case, finish, spelled)) in uses.iter().enumerate() {
                store.record(written, *shows_case, *finish);
                let count = at as u32 + 1;
                assert_eq!(learned(&store), [word(spelled, count)], "{uses:?} {at}");
            }
        }
    }

    #[test]
    fn the_first_of_two_uses_shows_the_spelling_where_the_second_does_not() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        for (first, second, learned_as) in [
            (("Xiulan", true), ("xiulan", false), "Xiulan"),
            (("taiuan", false), ("Taiuan", true), "Taiuan"),
            (("yeet", true), ("YEET", true), "yeet"),
            (("KWame", true), ("Kwame", true), "Kwame"),
        ] {
            store.record(first.0, first.1, Typed);
            store.record(second.0, second.1, Typed);
            assert_eq!(learned(&store).last(), Some(&word(learned_as, 2)));
        }
    }

    /// `CURRENT_TIMESTAMP` tells seconds apart: a test dates its rows itself.
    fn last_used(path: &Path, table: &str, word: &str, days_ago: i32) {
        sql(
            path,
            &format!(
                "UPDATE {table} SET last_used = datetime('now', '{} days') WHERE word = '{word}';",
                -days_ago
            ),
        );
    }

    #[test]
    fn past_the_cap_the_word_unused_for_longest_is_forgotten() {
        let directory = tempfile::tempdir().unwrap();
        let path = file(&directory);
        let store = capped(&directory, JournalMode::Delete, (2, 2));
        store.record("oldest", true, Chosen);
        store.record("Older", true, Chosen);
        store.database.wait_for_queued_writes();
        last_used(&path, "learned_english", "oldest", 9);
        last_used(&path, "learned_english", "older", 3);
        // Used again: the other one is the oldest now.
        store.record("oldest", true, Typed);
        store.record("newest", true, Chosen);
        assert_eq!(learned(&store), [word("oldest", 2), word("newest", 1)]);

        // The same for the words typed once.
        store.record("first", true, Typed);
        store.record("second", true, Typed);
        store.database.wait_for_queued_writes();
        last_used(&path, "seen_english", "first", 1);
        store.record("third", true, Typed);
        store.record("second", true, Typed);
        assert_eq!(learned(&store), [word("newest", 1), word("second", 2)]);
        store.record("first", true, Typed);
        assert_eq!(learned(&store).len(), 2, "its first time is forgotten");
        assert!(!learned(&store).contains(&word("first", 2)));
    }

    #[test]
    fn the_words_have_another_version_only_when_they_are_others() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        let version = || {
            learned(&store);
            store.words().version
        };
        assert_eq!(version(), 0, "a file without words");
        store.record("yeet", true, Typed);
        assert_eq!(version(), 0, "seen once is not learned");
        store.record("yeet", true, Typed);
        let learned_once = version();
        assert_ne!(learned_once, 0);
        store.refresh();
        assert_eq!(version(), learned_once);
        store.record("yeet", true, Typed);
        assert_ne!(version(), learned_once, "the count counts");
    }

    #[test]
    fn a_word_says_how_many_days_it_was_not_used() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        // The last one by a clock that was ahead.
        let days = [("today", 0), ("lately", 1), ("long", 400), ("tomorrow", -5)];
        for (word, _) in days {
            store.record(word, true, Chosen);
        }
        store.database.wait_for_queued_writes();
        for (word, days_ago) in days {
            last_used(&file(&directory), "learned_english", word, days_ago);
        }
        store.refresh();
        store.database.wait_for_queued_writes();
        let words = store.words();
        let unused: Vec<u32> = words.words.iter().map(|word| word.days_unused).collect();
        assert_eq!(unused, [0, 1, 400, 0]);
    }

    /// The app and its keyboard have the file open at the same time.
    #[test]
    fn two_processes_count_together_and_each_sees_the_other_once_it_looks() {
        for journal in [JournalMode::Delete, JournalMode::Wal] {
            let directory = tempfile::tempdir().unwrap();
            let (keyboard, app) = (store(&directory, journal), store(&directory, journal));
            keyboard.record("yeet", true, Typed);
            assert_eq!(learned(&keyboard), []);
            app.record("yeet", true, Typed);
            assert_eq!(learned(&app), [word("yeet", 2)], "{journal:?}");
            assert_eq!(learned(&keyboard), []);
            keyboard.refresh();
            assert_eq!(learned(&keyboard), [word("yeet", 2)], "{journal:?}");

            // Emptied in the app: a word the keyboard still offers is not
            // learned again by being written.
            app.delete_all().unwrap();
            assert!(app.words().words.is_empty());
            assert_eq!(keyboard.words().words.len(), 1);
            keyboard.record("yeet", false, Written);
            assert_eq!(learned(&keyboard), [], "{journal:?}");
        }
    }

    #[test]
    fn clearing_forgets_the_words_typed_once_as_well() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        store.record("yeet", true, Chosen);
        store.record("once", true, Typed);
        store.delete_all().unwrap();
        store.record("once", true, Typed);
        assert_eq!(learned(&store), []);
    }

    #[test]
    fn a_use_waits_out_the_other_process_writing() {
        let directory = tempfile::tempdir().unwrap();
        let store = store(&directory, JournalMode::Delete);
        let holder = Connection::open(file(&directory)).unwrap();
        holder.execute_batch("BEGIN EXCLUSIVE;").unwrap();
        store.record("yeet", true, Chosen);
        std::thread::sleep(std::time::Duration::from_millis(60));
        holder.execute_batch("COMMIT;").unwrap();
        assert_eq!(learned(&store), [word("yeet", 1)]);
    }

    #[test]
    fn the_file_is_marked_and_journaled_like_the_others() {
        for (journal, mode) in [(JournalMode::Delete, "delete"), (JournalMode::Wal, "wal")] {
            let directory = tempfile::tempdir().unwrap();
            let path = file(&directory);
            drop(store(&directory, journal));
            assert_eq!(pragma(&path, "user_version"), 1);
            assert_eq!(
                pragma(&path, "application_id"),
                i64::from(TAIGI_APPLICATION_ID)
            );
            let stored: String = Connection::open(&path)
                .unwrap()
                .pragma_query_value(None, "journal_mode", |row| row.get(0))
                .unwrap();
            assert_eq!(stored, mode);
            let files = std::fs::read_dir(directory.path()).unwrap();
            let copies = files
                .filter_map(|file| file.unwrap().file_name().into_string().ok())
                .filter(|name| name.contains("pre-engine"));
            assert_eq!(copies.count(), 0, "nothing was there to copy");
        }
    }

    #[test]
    fn a_file_from_a_later_build_stays_closed_and_untouched() {
        let directory = tempfile::tempdir().unwrap();
        let path = file(&directory);
        sql(
            &path,
            "CREATE TABLE learned_english (id INTEGER PRIMARY KEY); PRAGMA user_version = 2;",
        );
        let store = LearnedEnglishStore::new(path.clone(), JournalMode::Delete, 9, 9);
        store.open_blocking();
        assert!(!store.is_ready());
        store.record("yeet", true, Chosen);
        store.open_blocking();
        assert!(store.words().words.is_empty());
        assert!(store.delete_all().is_err());
        assert_eq!(pragma(&path, "user_version"), 2);
        assert_eq!(pragma(&path, "application_id"), 0);
    }

    #[test]
    fn the_file_exists_only_where_it_is_asked_for() {
        let directory = tempfile::tempdir().unwrap();
        let mut paths = UserDataPaths::in_directory(directory.path());
        let stores = UserDataStores::at(paths.clone(), JournalMode::Delete);
        stores.open_blocking();
        assert!(stores.learned_english.is_none());
        assert!(!file(&directory).exists());

        paths.learned_english = Some(file(&directory));
        let stores = UserDataStores::at(paths, JournalMode::Delete);
        stores.open_blocking();
        assert!(stores.learned_english.unwrap().is_ready());
        assert!(file(&directory).exists());
    }
}
