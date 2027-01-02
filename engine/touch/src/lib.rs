#![forbid(unsafe_code)]
#![warn(missing_docs)]

//! Typing by touch: which words a finger drawn across the letter keys may
//! mean.
//!
//! A network reads the path and says for each stretch of it which key was
//! meant ([`network`]); an exact search finds the words that spell it best
//! ([`search`], [`vocabulary`]); how closely the path follows each word's keys
//! ([`alignment`]), how common the word is and what the word before makes of
//! it decide their order ([`swipe`]). Keys pressed one by one are read from
//! where each was hit: English words in [`taps`], Taigi in [`taigi`].
//! Everything the process shares is in [`EngineHandle`]; `engine/dispatch`
//! brings in the Taigi words.
//!
//! Spec: `docs/engine/touch.md`.

pub mod alignment;
pub mod english;
mod error;
pub mod geometry;
mod handle;
pub mod keyboard;
pub mod learning;
pub mod mixed;
pub mod network;
pub mod reading;
pub mod requests;
mod run;
pub mod search;
pub mod swipe;
pub mod taigi;
pub mod taps;
pub mod thumbs;
pub mod vocabulary;

pub use error::TouchError;
pub use handle::{EngineHandle, Files, TaigiScope};
