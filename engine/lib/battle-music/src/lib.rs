//! Music for battles, written and played by the computer: no recordings, and another piece for every seed.
//!
//! [`Piece::compose`] writes a piece in notes, by the rules of harmony. [`Piece::play`] turns one [`Part`] of it into
//! sound: war drums as struck skins, dark synthesizers, and an orchestra far behind them, in a hall of stone. The
//! parts fit each other whoever plays, and go round and round.

mod compose;
mod rng;
mod sound;

pub use compose::{Family, Piece};
pub use sound::{Drums, Part, Track};
