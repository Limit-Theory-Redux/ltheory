//! The music of one battle: composed and computed by a few threads in the background, and kept in memory until Lua lets
//! go of it.

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::Instant;

use battle_music::{Drums, Part, Piece, Track};
use tracing::{error, info};

use super::{Sound, bank};

/// Threads that compute a piece that is waited for, at most.
const MOST_THREADS: usize = 4;

/// What the threads work on. A part is there as soon as it is computed.
struct Work {
    seed: u64,
    /// The family of the piece before; this one is of another.
    last: String,
    /// The parts that are played, in the order they are computed.
    parts: Vec<Part>,
    written: OnceLock<(Piece, Drums)>,
    tracks: Vec<OnceLock<Arc<Track>>>,
    next: AtomicUsize,
    done: AtomicUsize,
    /// Nobody wants it any more.
    dropped: AtomicBool,
}

impl Work {
    fn new(seed: u64, last: &str, without: &str) -> Self {
        let parts: Vec<_> = Part::ALL
            .into_iter()
            .filter(|part| part.name() != without)
            .collect();
        Self {
            seed,
            last: last.into(),
            tracks: parts.iter().map(|_| OnceLock::new()).collect(),
            parts,
            written: OnceLock::new(),
            next: AtomicUsize::new(0),
            done: AtomicUsize::new(0),
            dropped: AtomicBool::new(false),
        }
    }

    /// The piece in notes, written by whoever asks first.
    fn written(&self) -> &(Piece, Drums) {
        self.written.get_or_init(|| {
            let piece = (0..)
                .map(|n| Piece::compose(self.seed.wrapping_add(n)))
                .find(|piece| piece.family().name() != self.last)
                .expect("a seed of every family");
            let drums = piece.drums();
            (piece, drums)
        })
    }

    /// Computes parts until none is left.
    fn run(&self, started: Instant) {
        loop {
            let at = self.next.fetch_add(1, Ordering::Relaxed);
            if at >= self.parts.len() || self.dropped.load(Ordering::Relaxed) {
                return;
            }
            let (piece, drums) = self.written();
            let track = piece.play(self.parts[at], drums);
            let _ = self.tracks[at].set(Arc::new(track));
            if self.done.fetch_add(1, Ordering::AcqRel) + 1 == self.parts.len() {
                info!(
                    "Made the battle music '{}' in {:.1} s",
                    piece.family().name(),
                    started.elapsed().as_secs_f32()
                );
            }
        }
    }

    fn is_ready(&self) -> bool {
        self.done.load(Ordering::Acquire) == self.parts.len()
    }
}

pub struct BattlePiece {
    work: Arc<Work>,
}

impl BattlePiece {
    fn start(work: Work, threads: usize) -> Self {
        let work = Arc::new(work);
        let started = Instant::now();
        for _ in 0..threads {
            let work = work.clone();
            if let Err(err) = std::thread::Builder::new()
                .name("battle-music".into())
                .spawn(move || work.run(started))
            {
                error!("Cannot start a thread to make music: {err}");
            }
        }
        Self { work }
    }
}

impl Drop for BattlePiece {
    fn drop(&mut self) {
        self.work.dropped.store(true, Ordering::Relaxed);
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl BattlePiece {
    /// Has a piece composed and computed in the background: always the same one for the same arguments.
    ///
    /// `last` is the family of the piece before, and this one is of another; `without` names a part that isn't made.
    /// Both can be empty. Its sounds take about a megabyte a second of music, and go with it: what plays plays on.
    ///
    /// With `is_hurried` several threads work on it, for a loading screen; else a single one does,
    /// beside the game.
    ///
    /// In a run nobody listens to (`LTHEORY_MUTE`, `LTHEORY_BACKGROUND`, no output device) it is never ready.
    pub fn compose(seed: u32, last: &str, without: &str, is_hurried: bool) -> Self {
        let threads = if !bank::heard() {
            0
        } else if is_hurried {
            let cores = std::thread::available_parallelism().map_or(2, |n| n.get());
            (cores / 2).clamp(1, MOST_THREADS)
        } else {
            1
        };
        Self::start(Work::new(seed.into(), last, without), threads)
    }

    /// Whether all of its parts are there.
    pub fn is_ready(&self) -> bool {
        self.work.is_ready()
    }

    /// What it feels like, in a word; empty until it is ready.
    pub fn get_family(&self) -> String {
        let written = self.is_ready().then(|| self.work.written());
        written.map_or_else(String::new, |(piece, _)| piece.family().name().into())
    }

    /// The length of a bar in seconds; 0 until it is ready.
    pub fn get_bar(&self) -> f64 {
        let written = self.is_ready().then(|| self.work.written());
        written.map_or(0.0, |(piece, _)| piece.bar())
    }

    /// A part of it by its name: "Ground", "Drive", "Bass", "Motion", "Chords", "Tune", "Crown" and "Danger" are equally
    /// long and loop; "Strike", a blow that opens or closes the piece, is played once.
    ///
    /// Nothing if the part isn't there, or not yet.
    pub fn get_sound(&self, part: &str) -> Option<Sound> {
        let work = &self.work;
        let at = work.parts.iter().position(|one| one.name() == part)?;
        let track = work.tracks[at].get()?;
        let name = format!("battle/{}/{part}", work.seed);
        Some(Sound::computed(name, track, work.parts[at] != Part::Strike))
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use kira::{Decibels, Tween};

    use super::*;

    #[test]
    fn a_piece_is_made_in_the_background() {
        let mut work = Work::new(3, "Siege", "Motion");
        // One part is enough here.
        work.parts = vec![Part::Strike, Part::Tune];
        let piece = BattlePiece::start(work, 2);
        assert!(piece.get_sound("Nobody").is_none());
        let started = Instant::now();
        while !piece.is_ready() && started.elapsed() < Duration::from_secs(60) {
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(piece.is_ready() && piece.get_bar() > 0.5);
        assert!(!["", "Siege"].contains(&piece.get_family().as_str()));
        let tune = piece.get_sound("Tune").expect("it is ready");
        let bars = f64::from(tune.get_duration()) / piece.get_bar();
        assert!((bars - bars.round()).abs() < 0.001 && bars > 8.0);
        assert!(piece.get_sound("Bass").is_none());
        // Its sounds go with it.
        drop(piece);
        assert!(
            tune.instantiate(Decibels::IDENTITY, Tween::default())
                .is_err()
        );
    }

    #[test]
    fn nothing_is_made_that_nobody_wants() {
        let piece = BattlePiece::start(Work::new(1, "", ""), 0);
        let work = piece.work.clone();
        assert!(!piece.is_ready() && piece.get_family().is_empty() && piece.get_bar() == 0.0);
        drop(piece);
        work.run(Instant::now());
        assert_eq!(work.done.load(Ordering::Relaxed), 0);
    }

    #[test]
    fn one_can_be_left_out() {
        assert_eq!(Work::new(1, "", "Motion").parts.len(), Part::ALL.len() - 1);
        assert_eq!(Work::new(1, "", "").parts.len(), Part::ALL.len());
    }
}
