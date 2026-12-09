//! Pipelines made ahead of their first draw (`PassCmd::WarmPipeline`): on Metal, making a pipeline is
//! where its shaders compile, which a frame drawing it the first time used to wait for. A warmed
//! pipeline is queued to a small pool of threads; the frame that first needs it takes it made, or
//! makes it itself when no thread has begun it yet, or waits for the thread that is making it.

use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex};

use super::pass::VariantBuild;

/// How many threads make warmed pipelines: a few, so the game's own threads keep their cores.
const WORKERS: usize = 2;

enum WarmState {
    Queued(Box<VariantBuild>),
    Building,
    Done(wgpu::RenderPipeline),
}

/// A pipeline on its way: queued, being made, or made.
pub(super) struct WarmSlot {
    state: Mutex<WarmState>,
    done: Condvar,
}

impl WarmSlot {
    /// The pipeline: as made, or made here if no thread has begun it, or waited for.
    pub fn take(&self, device: &wgpu::Device) -> wgpu::RenderPipeline {
        let mut state = self.state.lock().expect("warm slot");
        loop {
            match std::mem::replace(&mut *state, WarmState::Building) {
                WarmState::Done(pipeline) => return pipeline,
                WarmState::Queued(build) => {
                    drop(state);
                    return build.create(device);
                }
                WarmState::Building => state = self.done.wait(state).expect("warm slot"),
            }
        }
    }
}

/// The threads that make warmed pipelines, and the queue to them.
pub(super) struct WarmPool {
    queue: Sender<Arc<WarmSlot>>,
}

impl WarmPool {
    pub fn new(device: &wgpu::Device) -> Self {
        let (queue, jobs) = channel::<Arc<WarmSlot>>();
        let jobs = Arc::new(Mutex::new(jobs));
        for i in 0..WORKERS {
            let device = device.clone();
            let jobs = jobs.clone();
            let spawned = std::thread::Builder::new()
                .name(format!("phx-pipeline-{i}"))
                .spawn(move || work(&device, &jobs));
            if let Err(e) = spawned {
                tracing::warn!("wgpu: no thread to make pipelines on: {e}");
            }
        }
        Self { queue }
    }

    /// Queues `build`; the slot gives the pipeline (`WarmSlot::take`).
    pub fn queue(&self, build: VariantBuild) -> Arc<WarmSlot> {
        let slot = Arc::new(WarmSlot {
            state: Mutex::new(WarmState::Queued(Box::new(build))),
            done: Condvar::new(),
        });
        // A pool without threads leaves the slot queued: the frame that needs it makes it.
        let _ = self.queue.send(slot.clone());
        slot
    }
}

/// A pool thread: makes the queued pipelines no frame has taken yet, until the queue is dropped.
fn work(device: &wgpu::Device, jobs: &Mutex<Receiver<Arc<WarmSlot>>>) {
    loop {
        let slot = match jobs.lock().expect("warm queue").recv() {
            Ok(slot) => slot,
            Err(_) => return,
        };
        let build = {
            let mut state = slot.state.lock().expect("warm slot");
            match std::mem::replace(&mut *state, WarmState::Building) {
                WarmState::Queued(build) => build,
                other => {
                    *state = other;
                    continue;
                }
            }
        };
        let pipeline = build.create(device);
        *slot.state.lock().expect("warm slot") = WarmState::Done(pipeline);
        slot.done.notify_all();
    }
}
