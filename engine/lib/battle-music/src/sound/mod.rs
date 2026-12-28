//! Turns the notes of a piece into sound, part by part.

mod drums;
mod fft;
mod lanes;
mod master;
mod mix;
mod parts;
mod players;
mod space;
mod synth;

pub use parts::{Drums, Part, Track};
