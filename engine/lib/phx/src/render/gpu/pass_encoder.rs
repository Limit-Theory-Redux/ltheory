//! Pass recording (doc/engine/render-api-v2.md, sections 1.4 and 1.5).
//!
//! Between `beginPass` and `finish` the main thread records `PassCmd`s into
//! the `PassEncoder`. They are flushed to the render thread as one
//! `RenderCommand::PassCommands` (together with the uniform ring bytes they
//! reference) at `PASS_FLUSH_LIMIT` commands, at `finish`, and before any
//! non-pass command, so old and new commands in one pass execute in order.

use std::sync::Arc;

use super::{
    BindGroupId, CameraState, ImmLayout, PipelineId, RingChunk, RingOffset, SamplerId, TexView,
    ViewBlock,
};
use crate::render::ResourceId;

/// Commands recorded between flushes.
pub const PASS_FLUSH_LIMIT: usize = 512;
/// Recycled `PassCommands` batches kept in `PassEncoder`'s spare pool.
pub const PASS_BATCH_POOL_LIMIT: usize = 64;
/// Pass-input slots (group 3 texture units 12..15).
pub const MAX_INPUTS: usize = 4;

pub type PassInputs = [Option<(TexView, SamplerId)>; MAX_INPUTS];

/// One recorded pass command.
#[derive(Debug, Clone)]
pub enum PassCmd {
    SetPipeline(PipelineId),
    /// Bind a material-style bind group (group 1 or any other group).
    SetBindGroup {
        group: u8,
        id: BindGroupId,
    },
    /// Group 0 block: bind `size` bytes at `block` to the view binding.
    SetView {
        block: RingOffset,
        size: u32,
    },
    /// Group 0 textures. `None` unbinds the unit.
    SetEnvironment {
        env_map: Option<ResourceId>,
        ir_map: Option<ResourceId>,
    },
    /// Group 2 block: bind `size` bytes at `at` to the draw binding.
    SetDraw {
        at: RingOffset,
        size: u32,
    },
    /// Group 3 textures (pass inputs), indexed into `PassCommands::inputs`.
    SetInputs(u32),
    SetViewport([i32; 4]),
    SetScissor(Option<[i32; 4]>),
    DrawMesh {
        mesh: ResourceId,
        first_index: u32,
        index_count: u32,
    },
    /// The built-in unit quad (`VertexLayout::Fullscreen`).
    DrawFullscreen,
    /// Instanced draw whose per-instance attributes (`InstanceData`, 84
    /// bytes each, locations 4..9) were written into the vertex ring at
    /// `instances` (see `instanced.glsl`).
    DrawMeshInstanced {
        mesh: ResourceId,
        index_count: u32,
        instances: RingOffset,
        count: u32,
    },
    /// Texture-fetch instancing: `count` u32 indices (attribute location 10)
    /// into a static data texture, written into the vertex ring at `indices`.
    /// With `rel`, each index is followed by the instance's position relative
    /// to the eye (`InstanceItem`, location 11: 16 bytes an instance).
    DrawInstancedIndices {
        mesh: ResourceId,
        index_count: u32,
        indices: RingOffset,
        count: u32,
        rel: bool,
    },
    /// `count` vertices of `layout` from the vertex ring at `vertices`, drawn
    /// with the current pipeline's topology (see `ImmBatcher`).
    DrawImm {
        layout: ImmLayout,
        vertices: RingOffset,
        count: u32,
    },
}

impl PassCmd {
    pub fn is_draw(&self) -> bool {
        matches!(
            self,
            PassCmd::DrawMesh { .. }
                | PassCmd::DrawFullscreen
                | PassCmd::DrawMeshInstanced { .. }
                | PassCmd::DrawInstancedIndices { .. }
                | PassCmd::DrawImm { .. }
        )
    }
}

/// What `RenderCommand::PassCommands` carries.
#[derive(Debug, Clone)]
pub struct PassCommands {
    /// Frame slot the uniform chunks belong to.
    pub slot: u8,
    /// Uniform uploads that must happen before `cmds` run.
    pub uniforms: Vec<RingChunk>,
    /// Vertex-ring uploads (instance data, instanced index lists).
    pub vertices: Vec<RingChunk>,
    /// Side array for `PassCmd::SetInputs(index)`.
    pub inputs: Vec<PassInputs>,
    pub cmds: Vec<PassCmd>,
}

/// Main-thread recording state of the open pass.
#[derive(Default)]
pub struct PassEncoder {
    pub(crate) cmds: Vec<PassCmd>,
    /// Recorded `SetInputs` payloads for the current batch.
    pub(crate) recorded_inputs: Vec<PassInputs>,
    /// Recycled `PassCommands` batches returned by the executor.
    // Preserves the `Box` allocation required by `RenderCommand::PassCommands`
    // so recycled batches avoid re-boxing on every flush.
    #[allow(clippy::vec_box)]
    spare: Vec<Box<PassCommands>>,
    /// Staged group-3 inputs; sent as one `SetInputs` before the next draw.
    pub(crate) inputs: PassInputs,
    pub(crate) inputs_dirty: bool,
    #[cfg(test)]
    pub(crate) total_set_scissor: usize,
    #[cfg(test)]
    pub(crate) total_draw_imm: usize,
    #[cfg(test)]
    pub(crate) recorded_scissors: Vec<Option<[i32; 4]>>,
}

impl PassEncoder {
    pub fn new() -> Self {
        Self {
            cmds: Vec::with_capacity(PASS_FLUSH_LIMIT + 8),
            recorded_inputs: Vec::new(),
            spare: Vec::new(),
            inputs: Default::default(),
            inputs_dirty: false,
            #[cfg(test)]
            total_set_scissor: 0,
            #[cfg(test)]
            total_draw_imm: 0,
            #[cfg(test)]
            recorded_scissors: Vec::new(),
        }
    }

    pub fn len(&self) -> usize {
        self.cmds.len()
    }

    pub fn is_empty(&self) -> bool {
        self.cmds.is_empty()
    }

    pub fn push(&mut self, cmd: PassCmd) {
        #[cfg(test)]
        match cmd {
            PassCmd::SetScissor(rect) => {
                self.total_set_scissor += 1;
                self.recorded_scissors.push(rect);
            }
            PassCmd::DrawImm { .. } => self.total_draw_imm += 1,
            _ => {}
        }
        self.cmds.push(cmd);
    }

    /// Record a `SetInputs` command, storing `inputs` in the batch's side array.
    pub fn push_inputs(&mut self, inputs: PassInputs) {
        let index = u32::try_from(self.recorded_inputs.len())
            .expect("PassEncoder::push_inputs: input index overflow");
        self.recorded_inputs.push(inputs);
        self.push(PassCmd::SetInputs(index));
    }

    #[cfg(test)]
    pub(crate) fn reset_test_counters(&mut self) {
        self.total_set_scissor = 0;
        self.total_draw_imm = 0;
        self.recorded_scissors.clear();
    }

    /// Return a finished `PassCommands` batch to the spare pool for reuse.
    /// Excess batches beyond [`PASS_BATCH_POOL_LIMIT`] are dropped.
    pub fn recycle(&mut self, mut batch: Box<PassCommands>) {
        batch.cmds.clear();
        batch.inputs.clear();
        batch.uniforms.clear();
        batch.vertices.clear();
        if self.spare.len() < PASS_BATCH_POOL_LIMIT {
            self.spare.push(batch);
        }
    }

    /// Package the recorded commands and inputs with the given ring uploads
    /// into a `Box<PassCommands>`, reusing a pooled batch when available.
    pub fn take_batch(
        &mut self,
        slot: u8,
        uniforms: Vec<RingChunk>,
        vertices: Vec<RingChunk>,
    ) -> Box<PassCommands> {
        if let Some(mut batch) = self.spare.pop() {
            batch.cmds.clear();
            batch.inputs.clear();
            batch.slot = slot;
            batch.uniforms = uniforms;
            batch.vertices = vertices;
            std::mem::swap(&mut self.cmds, &mut batch.cmds);
            std::mem::swap(&mut self.recorded_inputs, &mut batch.inputs);
            batch
        } else {
            let cmds = std::mem::replace(&mut self.cmds, Vec::with_capacity(PASS_FLUSH_LIMIT + 8));
            let inputs = std::mem::take(&mut self.recorded_inputs);
            Box::new(PassCommands {
                slot,
                uniforms,
                vertices,
                inputs,
                cmds,
            })
        }
    }

    /// Recycled `PassCommands` batches currently on hand.
    pub fn spare_batches(&self) -> usize {
        self.spare.len()
    }

    /// Stage input `slot`; `None` clears it.
    pub fn set_input(&mut self, slot: usize, input: Option<(TexView, SamplerId)>) {
        assert!(
            slot < MAX_INPUTS,
            "pass input slot {slot} out of range (max {MAX_INPUTS})"
        );
        self.inputs[slot] = input;
        self.inputs_dirty = true;
    }
}

/// The open pass (one at a time) and the target size last drawn to.
pub struct PassState {
    /// Label of the open pass, if any.
    pub open: Option<Arc<str>>,
    /// Serial number of the open (or last) pass; a `RenderPass` handle
    /// records only into the pass whose serial it carries.
    pub serial: u64,
    /// Size of the last pass's attachments (kept after `finish`).
    pub extent: [u32; 2],
    pub is_window: bool,
    /// `[x, y, w, h]` of the current viewport.
    pub viewport: [i32; 4],
    /// The pass's current group-0 block; re-allocated when it changes.
    pub view: ViewBlock,
    /// The pipeline the caller set with `pass:setPipeline`, and the one the
    /// executor will have bound once the recorded commands run (the batcher
    /// binds its own shape pipelines in between).
    pub user_pipeline: Option<PipelineId>,
    pub bound_pipeline: Option<PipelineId>,
    /// The pass's own scissor (`pass:setScissor`), `[x, y, w, h]`. The
    /// scissor a draw gets is this intersected with the `ClipRect` stack.
    pub scissor: Option<[i32; 4]>,
    /// The group-2 block of the caller's last `RenderPass:alloc`, sent again
    /// after a batch that binds its own (the shape parameter block).
    pub draw_block: Option<(RingOffset, u32)>,
}

impl Default for PassState {
    fn default() -> Self {
        Self {
            open: None,
            serial: 0,
            extent: [0, 0],
            is_window: false,
            viewport: [0, 0, 0, 0],
            view: ViewBlock::new(&CameraState::default(), [0, 0, 1, 1], false),
            user_pipeline: None,
            bound_pipeline: None,
            scissor: None,
            draw_block: None,
        }
    }
}

/// The environment cube maps of group 0. The `TexCube`s are held so the
/// textures outlive the passes that sample them.
#[derive(Default)]
pub struct Environment {
    pub env_map: Option<crate::render::TexCube>,
    pub ir_map: Option<crate::render::TexCube>,
}
