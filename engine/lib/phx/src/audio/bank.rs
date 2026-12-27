//! The game's computed sounds: cooked from their recipes by a few threads in the background and kept in
//! memory from then on.

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock, RwLock};
use std::time::Instant;

use kira::Frame;
use kira::sound::static_sound::{StaticSoundData, StaticSoundSettings};
use tracing::{error, info};

use super::synth::{Blend, SAMPLE_RATE};

/// Threads that cook, at most: the game goes on starting meanwhile.
const MOST_COOKS: usize = 4;

/// One sound of the bank, with what its playing needs of its recipe.
pub(crate) struct BankSound {
    pub looped: bool,
    /// How loud its samples are, and how much of that it plays at beside the other sounds, in dB.
    pub loudness: f32,
    pub level: f32,
    /// Its takes, each there as soon as it is cooked.
    takes: Vec<OnceLock<StaticSoundData>>,
}

impl BankSound {
    /// A take that is ready, other than `last` if there is a choice. `dice` is any number.
    pub fn take(&self, dice: usize, last: usize) -> Option<(usize, &StaticSoundData)> {
        let count = self.takes.len();
        let choices = if count > 1 { count - 1 } else { 1 };
        let mut at = dice % choices;
        if count > 1 && at >= last {
            at += 1;
        }
        (0..count)
            .map(|n| (at + n) % count)
            .find_map(|n| self.takes[n].get().map(|data| (n, data)))
    }
}

#[derive(Default)]
pub(crate) struct Bank {
    pub sounds: Vec<BankSound>,
    cooked: AtomicUsize,
    total: usize,
}

impl Bank {
    /// Takes that are done, and all there are. A take nobody will hear is done without being made.
    pub fn progress(&self) -> (usize, usize) {
        (self.cooked.load(Ordering::Acquire), self.total)
    }

    /// A bank with every take cooked before it returns.
    #[cfg(test)]
    pub fn cooked(sounds: Vec<(String, Blend)>) -> Self {
        let (bank, jobs) = Self::empty(sounds);
        for job in &jobs {
            bank.cook(job);
        }
        bank
    }

    fn empty(sounds: Vec<(String, Blend)>) -> (Self, Vec<Job>) {
        let mut made = Vec::with_capacity(sounds.len());
        let mut jobs = Vec::new();
        for (sound, (name, blend)) in sounds.into_iter().enumerate() {
            let takes = blend.takes();
            made.push(BankSound {
                looped: blend.looped,
                loudness: blend.loudness(),
                level: blend.level(),
                takes: (0..takes).map(|_| OnceLock::new()).collect(),
            });
            let (name, blend) = (Arc::new(name), Arc::new(blend));
            jobs.extend((0..takes).map(|take| Job {
                sound,
                take,
                name: name.clone(),
                blend: blend.clone(),
            }));
        }
        // The first take of every sound, then the second: each sound can be heard as early as possible.
        jobs.sort_by_key(|job| job.take);
        let bank = Self {
            sounds: made,
            cooked: AtomicUsize::new(0),
            total: jobs.len(),
        };
        (bank, jobs)
    }

    fn cook(&self, job: &Job) {
        match job.blend.cook(job.take) {
            Ok(sound) => {
                let data = StaticSoundData {
                    sample_rate: SAMPLE_RATE,
                    frames: sound
                        .frames
                        .iter()
                        .map(|f| Frame::new(f[0], f[1]))
                        .collect(),
                    settings: StaticSoundSettings::default(),
                    slice: None,
                };
                let _ = self.sounds[job.sound].takes[job.take as usize].set(data);
            }
            Err(err) => error!("Cannot make the sound '{}': {err}", job.name),
        }
        self.cooked.fetch_add(1, Ordering::Release);
    }
}

struct Job {
    sound: usize,
    take: u32,
    name: Arc<String>,
    blend: Arc<Blend>,
}

static CURRENT: RwLock<Option<Arc<Bank>>> = RwLock::new(None);

/// The sounds there are now; an empty bank before the first [`fill`].
pub(crate) fn current() -> Arc<Bank> {
    CURRENT
        .read()
        .unwrap_or_else(|err| err.into_inner())
        .clone()
        .unwrap_or_default()
}

static DEVICE: AtomicBool = AtomicBool::new(true);

/// Tells whether there is an output device. Without one, [`fill`] cooks nothing.
pub(crate) fn set_device(there: bool) {
    DEVICE.store(there, Ordering::Relaxed);
}

/// Whether somebody may listen to this run.
fn heard() -> bool {
    DEVICE.load(Ordering::Relaxed)
        && ["LTHEORY_MUTE", "LTHEORY_BACKGROUND"]
            .iter()
            .all(|name| std::env::var_os(name).is_none())
}

/// Puts these sounds in place of the ones there were, and starts to cook them.
pub(crate) fn fill(sounds: Vec<(String, Blend)>) {
    let bank = start(sounds, heard());
    *CURRENT.write().unwrap_or_else(|err| err.into_inner()) = Some(bank);
}

/// A bank that is being cooked; or one that stays silent, if nobody listens.
fn start(sounds: Vec<(String, Blend)>, heard: bool) -> Arc<Bank> {
    let (bank, jobs) = Bank::empty(sounds);
    let bank = Arc::new(bank);
    if !heard {
        bank.cooked.store(bank.total, Ordering::Release);
        return bank;
    }

    let started = Instant::now();
    let jobs = Arc::new(jobs);
    let next = Arc::new(AtomicUsize::new(0));
    let cores = std::thread::available_parallelism().map_or(2, |n| n.get());
    for _ in 0..(cores / 2).clamp(1, MOST_COOKS).min(jobs.len()) {
        let (bank, jobs, next) = (bank.clone(), jobs.clone(), next.clone());
        let work = move || {
            while let Some(job) = jobs.get(next.fetch_add(1, Ordering::Relaxed)) {
                bank.cook(job);
                let (cooked, total) = bank.progress();
                if cooked == total {
                    info!(
                        "Made {total} sounds in {:.1} s",
                        started.elapsed().as_secs_f32()
                    );
                }
            }
        };
        if let Err(err) = std::thread::Builder::new()
            .name("sound-cook".into())
            .spawn(work)
        {
            error!("Cannot start a thread to make sounds: {err}");
        }
    }
    bank
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    fn sounds() -> Vec<(String, Blend)> {
        let recipe = "{ seconds = 0.05, takes = 3, layers = { { source = 'noise' } } }";
        let lua = mlua::Lua::new();
        let table = lua.load(recipe).eval().expect("valid Lua");
        let recipe = super::super::recipe_from_lua("test", table).expect("a valid recipe");
        vec![
            ("one".into(), recipe.clone().into()),
            ("two".into(), recipe.into()),
        ]
    }

    #[test]
    fn sounds_nobody_hears_are_done_without_being_made() {
        let bank = start(sounds(), false);
        assert_eq!(bank.progress(), (6, 6));
        assert!(bank.sounds.iter().all(|sound| sound.take(0, 0).is_none()));
    }

    #[test]
    fn sounds_are_made_in_the_background() {
        let bank = start(sounds(), true);
        let started = Instant::now();
        while bank.progress().0 < 6 && started.elapsed() < Duration::from_secs(30) {
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(bank.progress(), (6, 6));
        assert!(bank.sounds.iter().all(|sound| sound.take(0, 0).is_some()));
    }
}
