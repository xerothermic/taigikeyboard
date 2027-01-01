//! Why typing by touch cannot answer.

use crate::network::NetworkError;

/// Why a request was not answered.
#[derive(Debug, thiserror::Error)]
pub enum TouchError {
    /// The request names no method.
    #[error("touch request without a method")]
    MissingMethod,
    /// A swipe came before the data files were named.
    #[error("no swipe can be read before `PrepareTouch`")]
    NotPrepared,
    /// The swipe's request makes no sense.
    #[error("malformed swipe: {0}")]
    MalformedSwipe(&'static str),
    /// The input mode has no swipes.
    #[error("no swipes in this input mode")]
    UnsupportedMode,
    /// A data file could not be opened.
    #[error(transparent)]
    File(#[from] mmap_host::MmapError),
    /// The network file is no network.
    #[error(transparent)]
    Network(#[from] NetworkError),
    /// An English data file is malformed.
    #[error("malformed English data: {0}")]
    MalformedEnglish(&'static str),
    /// The dictionary could not name its words.
    #[error("the dictionary's words are not available: {0}")]
    Dictionary(String),
}
