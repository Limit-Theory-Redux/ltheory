//! Sounds computed from recipes.
//!
//! A [`Recipe`] describes a sound as a stack of layers: a source (noise, a tone, a blast, a strike, pulses,
//! crackle), shaped by filters, an envelope, saturation and a body that rings, then placed in a space of
//! early reflections and a tail. [`cook`] turns it into stereo samples. Nothing here knows an output device
//! or a script, and equal recipes give equal samples, so a sound can be measured ([`measure`]) and
//! compared.

mod body;
mod cook;
mod dsp;
pub mod measure;
mod recipe;
mod source;
mod space;

pub use cook::{Cooked, cook, master};
pub use dsp::SAMPLE_RATE;
pub use recipe::*;
