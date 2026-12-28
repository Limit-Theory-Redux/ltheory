//! Pipelines made ahead of their first draw (`PassCmd::WarmPipeline`): on Metal, making a pipeline is
//! where its shaders compile, which a frame drawing it the first time used to wait for. A warmed
//! pipeline is queued to a small pool of threads; the frame that first needs it takes it made, or
//! makes it itself when no thread has begun it yet, or waits for the thread that is making it.

use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Condvar, Mutex};

use super::pass::VariantBuild;
use crate::render::{MAX_COLOR_ATTACHMENTS, PipelineId};

/// The pipelines a frame had to make itself, with the targets it drew to (`Targets::encode`), until
/// the game takes them (`Renderer::take_late_pipeline`) to have them warmed the next time. Bounded:
/// a game that never asks keeps the first ones.
static LATE: Mutex<Vec<(PipelineId, String)>> = Mutex::new(Vec::new());
const LATE_MAX: usize = 256;

pub(super) fn made_late(pipeline: PipelineId, targets: String) {
    let mut late = LATE.lock().expect("late pipelines");
    if late.len() < LATE_MAX {
        late.push((pipeline, targets));
    }
}

pub(in crate::render) fn take_late() -> Option<(PipelineId, String)> {
    LATE.lock().expect("late pipelines").pop()
}

/// What a pipeline draws to: the formats of a pass's attachments.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct Targets {
    pub colors: [Option<wgpu::TextureFormat>; MAX_COLOR_ATTACHMENTS],
    pub depth: Option<wgpu::TextureFormat>,
}

/// The formats passes draw to, for `Targets::decode`.
const FORMATS: [wgpu::TextureFormat; 22] = {
    use wgpu::TextureFormat::*;
    [
        R8Unorm,
        R16Unorm,
        R16Float,
        R32Float,
        Rg8Unorm,
        Rg16Unorm,
        Rg16Float,
        Rg32Float,
        Rgba8Unorm,
        Rgba8UnormSrgb,
        Bgra8Unorm,
        Bgra8UnormSrgb,
        Rgb10a2Unorm,
        Rgba16Unorm,
        Rgba16Float,
        Rgba32Float,
        Rg11b10Ufloat,
        Depth16Unorm,
        Depth24Plus,
        Depth24PlusStencil8,
        Depth32Float,
        Depth32FloatStencil8,
    ]
};

impl Targets {
    /// The formats by name, the colors in their order and then the depth, `-` for none, each after a
    /// `/`: what the game keeps across runs.
    pub fn encode(&self) -> String {
        let name =
            |f: &Option<wgpu::TextureFormat>| f.map_or("-".to_string(), |f| format!("{f:?}"));
        let mut names: Vec<String> = self.colors.iter().map(name).collect();
        names.push(name(&self.depth));
        names.join("/")
    }

    /// The targets `encode` wrote; `None` for a text it did not write, or a format unknown here.
    pub fn decode(text: &str) -> Option<Self> {
        let mut names = text.split('/').map(|name| match name {
            "-" => Some(None),
            _ => FORMATS
                .iter()
                .find(|f| format!("{f:?}") == name)
                .map(|f| Some(*f)),
        });
        let mut colors = [None; MAX_COLOR_ATTACHMENTS];
        for color in &mut colors {
            *color = names.next()??;
        }
        let depth = names.next()??;
        names.next().is_none().then_some(Self { colors, depth })
    }
}

/// How many threads make warmed pipelines: a third of the processor's, at least two and at most six, so
/// the game's own threads keep their cores.
fn workers() -> usize {
    std::thread::available_parallelism().map_or(2, |n| (n.get() / 3).clamp(2, 6))
}

enum WarmState {
    Queued(Box<VariantBuild>),
    Building,
    /// `None`: it could not be made (`VariantBuild::create`).
    Done(Option<wgpu::RenderPipeline>),
}

/// A pipeline on its way: queued, being made, or made.
pub(super) struct WarmSlot {
    state: Mutex<WarmState>,
    done: Condvar,
}

impl WarmSlot {
    /// The pipeline: as made, or made here if no thread has begun it, or waited for.
    pub fn take(&self, device: &wgpu::Device) -> Option<wgpu::RenderPipeline> {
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
        for i in 0..workers() {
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn targets_are_read_back_as_written() {
        let mut colors = [None; MAX_COLOR_ATTACHMENTS];
        colors[0] = Some(wgpu::TextureFormat::Rg16Float);
        for depth in [None, Some(wgpu::TextureFormat::Depth32Float)] {
            let targets = Targets { colors, depth };
            assert_eq!(Targets::decode(&targets.encode()), Some(targets));
        }
    }

    #[test]
    fn other_texts_are_no_targets() {
        for text in [
            "",
            "opaque",
            "Rg16Float",
            "-/-/-/-/-/-/-/-/-/-/-/-/-/-/-/-/-/-",
        ] {
            assert_eq!(Targets::decode(text), None, "{text}");
        }
    }
}
