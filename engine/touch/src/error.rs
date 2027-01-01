//! Why typing by touch cannot answer.

use crate::network::NetworkError;

/// Why a request was not answered.
#[derive(Debug, thiserror::Error)]
pub enum TouchError {
    /// The request names no method.
    #[error("touch request without a method")]
    MissingMethod,
    /// A touch came before the data files were named.
    #[error("no touch can be read before `PrepareTouch`")]
    NotPrepared,
    /// The touches' request makes no sense.
    #[error("malformed touches: {0}")]
    Malformed(&'static str),
    /// The input mode does not read such touches.
    #[error("not in this input mode")]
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
