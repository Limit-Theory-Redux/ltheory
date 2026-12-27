//! The game's computed sounds: cooked from their recipes by a few threads in the background and kept in
//! memory from then on.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock, RwLock};
use std::time::Instant;

use kira::Frame;
use kira::sound::static_sound::{StaticSoundData, StaticSoundSettings};
use tracing::{error, info};

use super::synth::{Recipe, SAMPLE_RATE, cook};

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
    /// Takes that are done, and all there are.
    pub fn progress(&self) -> (usize, usize) {
        (self.cooked.load(Ordering::Acquire), self.total)
    }

    /// A bank with every take cooked before it returns.
    #[cfg(test)]
    pub fn cooked(recipes: Vec<(String, Recipe)>) -> Self {
        let (bank, jobs) = Self::empty(recipes);
        for job in &jobs {
            bank.cook(job);
        }
        bank
    }

    fn empty(recipes: Vec<(String, Recipe)>) -> (Self, Vec<Job>) {
        let mut sounds = Vec::with_capacity(recipes.len());
        let mut jobs = Vec::new();
        for (sound, (name, recipe)) in recipes.into_iter().enumerate() {
            let takes = recipe.takes.max(1);
            sounds.push(BankSound {
                looped: recipe.looped,
                loudness: recipe.loudness,
                level: recipe.level,
                takes: (0..takes).map(|_| OnceLock::new()).collect(),
            });
            let (name, recipe) = (Arc::new(name), Arc::new(recipe));
            jobs.extend((0..takes).map(|take| Job {
                sound,
                take,
                name: name.clone(),
                recipe: recipe.clone(),
            }));
        }
        // The first take of every sound, then the second: each sound can be heard as early as possible.
        jobs.sort_by_key(|job| job.take);
        let bank = Self {
            sounds,
            cooked: AtomicUsize::new(0),
            total: jobs.len(),
        };
        (bank, jobs)
    }

    fn cook(&self, job: &Job) {
        match cook(&job.recipe, job.take) {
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
    recipe: Arc<Recipe>,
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

/// Whether nobody listens to this run.
fn unheard() -> bool {
    ["LTHEORY_MUTE", "LTHEORY_BACKGROUND"]
        .iter()
        .any(|name| std::env::var_os(name).is_some())
}

/// Puts these sounds in place of the ones there were, and starts to cook them.
pub(crate) fn fill(recipes: Vec<(String, Recipe)>) {
    let (bank, jobs) = Bank::empty(recipes);
    let bank = Arc::new(bank);
    *CURRENT.write().unwrap_or_else(|err| err.into_inner()) = Some(bank.clone());
    if jobs.is_empty() || unheard() {
        return;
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
}
