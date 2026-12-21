//! Bind groups of the wgpu executor: group layouts interned from what a shader
//! declares, the per-pass state of the four groups, and bind groups created
//! from that state and cached by content.
//!
//! A group's wgpu layout holds the blocks and samplers the shader declares
//! under that `#group` (bindings per `gpu/layout.rs`). The first block of
//! groups 0 and 2 is bound from a ring buffer with a dynamic offset (`SetView`
//! and `SetDraw`); every other block comes from a material arena slice. Two
//! shaders that declare the same things in a group share one layout, so a
//! bind group made for one stays valid for the other.

use std::fmt::Write as _;
use std::future::Future;
use std::task::{Context, Poll, Waker};

use super::*;
use crate::render::{TexDim, wgpu_block_binding, wgpu_sampler_binding, wgpu_texture_binding};

/// Poll a native wgpu `ErrorScopeGuard::pop` future, which resolves
/// synchronously on the first poll.
pub(super) fn resolved_now(
    future: impl Future<Output = Option<wgpu::Error>>,
) -> Option<wgpu::Error> {
    let mut future = std::pin::pin!(future);
    let mut cx = Context::from_waker(Waker::noop());
    match future.as_mut().poll(&mut cx) {
        Poll::Ready(err) => err,
        Poll::Pending => None,
    }
}

/// A uniform block of a group layout.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub(super) struct BlockSlot {
    pub index: u8,
    pub size: u32,
    pub dynamic: bool,
}

/// A sampler (texture plus sampler object) of a group layout.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub(super) struct TexSlot {
    pub index: u8,
    pub dim: TexDim,
    /// False for a texture the shader only fetches from: the slot then takes
    /// textures that cannot be filtered (32-bit floats without
    /// `FLOAT32_FILTERABLE`), with a non-filtering sampler.
    pub filterable: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub(super) struct GroupLayoutKey {
    blocks: Vec<BlockSlot>,
    textures: Vec<TexSlot>,
}

pub(super) struct GroupLayout {
    pub id: u32,
    pub bgl: wgpu::BindGroupLayout,
    pub blocks: Vec<BlockSlot>,
    pub textures: Vec<TexSlot>,
}

impl GroupLayout {
    pub fn has_dynamic(&self) -> bool {
        self.blocks.iter().any(|b| b.dynamic)
    }
}

/// The first block of the frame (0) and draw (2) groups comes from the
/// uniform ring.
pub(super) fn is_dynamic_block(group: u8, index: u8) -> bool {
    (group == 0 || group == 2) && index == 0
}

/// A created bind group and a serial that identifies it.
#[derive(Clone)]
pub(super) struct BoundBg {
    pub serial: u64,
    pub bg: wgpu::BindGroup,
}

pub(super) struct CachedBg {
    pub bound: BoundBg,
    pub last_used: u64,
}

fn dim_code(dim: TexDim) -> u64 {
    match dim {
        TexDim::D1 => 1,
        TexDim::D2 => 2,
        TexDim::D3 => 3,
        TexDim::Cube => 4,
    }
}

fn append_texture_key(
    key: &mut Vec<u64>,
    dim: TexDim,
    filterable: bool,
    resolved: Option<([u64; 6], SamplerId)>,
) {
    if let Some((view_key, sampler_id)) = resolved {
        key.extend(view_key);
        key.push(sampler_id.0 as u64);
    } else {
        key.extend([5, dim_code(dim)]);
    }
    if !filterable {
        key.push(6);
    }
}

/// What the commands of the open pass have bound to one group so far.
#[derive(Default)]
pub(super) struct GroupState {
    /// Dynamic block: ring `(slot, chunk)` and the offset into it.
    pub ring: Option<(u8, u16)>,
    pub dyn_offset: u32,
    /// Blocks from material arenas (`BindEntry::Uniform`) by block index.
    pub statics: [Option<(BufferId, u32, u32)>; 4],
    /// Samplers by index within the group.
    pub textures: [Option<(TexView, SamplerId)>; 8],
    /// The bind group built from the above for `bound_layout`.
    pub bound: Option<BoundBg>,
    pub bound_layout: u32,
    pub dirty: bool,
}

impl GroupState {
    pub fn new() -> Self {
        Self {
            dirty: true,
            ..Default::default()
        }
    }

    pub fn set_ring(&mut self, slot: u8, chunk: u16, offset: u32) {
        if self.ring != Some((slot, chunk)) {
            self.ring = Some((slot, chunk));
            self.dirty = true;
        }
        self.dyn_offset = offset;
    }

    /// `SetBindGroup`: the group's entries replace what was bound before.
    pub fn set_entries(&mut self, entries: &[BindEntry]) {
        self.statics = Default::default();
        self.textures = Default::default();
        for entry in entries {
            match entry {
                BindEntry::Uniform {
                    index,
                    buffer,
                    offset,
                    size,
                } => {
                    if let Some(slot) = self.statics.get_mut(*index as usize) {
                        *slot = Some((*buffer, *offset, *size));
                    }
                }
                BindEntry::Texture {
                    index,
                    view,
                    sampler,
                } => {
                    if let Some(slot) = self.textures.get_mut(*index as usize) {
                        *slot = Some((*view, *sampler));
                    }
                }
            }
        }
        self.dirty = true;
    }

    pub fn set_texture(&mut self, index: usize, value: Option<(TexView, SamplerId)>) {
        if let Some(slot) = self.textures.get_mut(index)
            && *slot != value
        {
            *slot = value;
            self.dirty = true;
        }
    }
}

/// 1x1 textures and a sampler for what a shader declares but nothing bound.
pub(super) struct Defaults {
    pub d1: wgpu::TextureView,
    pub d2: wgpu::TextureView,
    pub d3: wgpu::TextureView,
    pub cube: wgpu::TextureView,
    pub sampler: wgpu::Sampler,
    /// Nearest filtering: what a fetch-only slot binds, whatever sampler the
    /// caller gave (`texelFetch` does not read it, and the slot accepts only a
    /// non-filtering one).
    pub point: wgpu::Sampler,
    /// A block of zeros for uniform bindings nothing filled.
    pub zero: wgpu::Buffer,
    /// 32 zero bytes the constant vertex attributes read (stride 0).
    pub vertex_zero: wgpu::Buffer,
}

impl WgpuCommandExecutor {
    /// The group layouts of a shader: what it declares per `#group`.
    pub(super) fn shader_group_layouts(
        &mut self,
        layout: &ShaderLayout,
        blocks: &[BlockLayout],
        fetch_only: &[String],
    ) -> [Arc<GroupLayout>; 4] {
        std::array::from_fn(|g| {
            let g = g as u8;
            let mut key = GroupLayoutKey {
                blocks: Vec::new(),
                textures: Vec::new(),
            };
            for decl in layout.blocks.iter().filter(|b| b.group == g) {
                // A block naga dropped (declared, never used) has no binding.
                if let Some(reflected) = blocks.iter().find(|b| b.name == decl.name) {
                    key.blocks.push(BlockSlot {
                        index: decl.index,
                        size: reflected.size,
                        dynamic: is_dynamic_block(g, decl.index),
                    });
                }
            }
            for decl in layout.textures.iter().filter(|t| t.group == g) {
                key.textures.push(TexSlot {
                    index: decl.index,
                    dim: decl.dim,
                    filterable: !fetch_only.contains(&decl.name),
                });
            }
            key.blocks.sort_by_key(|b| b.index);
            key.textures.sort_by_key(|t| t.index);
            self.group_layout(key)
        })
    }

    fn group_layout(&mut self, key: GroupLayoutKey) -> Arc<GroupLayout> {
        if let Some(layout) = self.group_layouts.get(&key) {
            return layout.clone();
        }
        let visibility = wgpu::ShaderStages::VERTEX | wgpu::ShaderStages::FRAGMENT;
        let mut entries = Vec::new();
        for block in &key.blocks {
            entries.push(wgpu::BindGroupLayoutEntry {
                binding: wgpu_block_binding(block.index),
                visibility,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: block.dynamic,
                    min_binding_size: wgpu::BufferSize::new(block.size as u64),
                },
                count: None,
            });
        }
        for tex in &key.textures {
            entries.push(wgpu::BindGroupLayoutEntry {
                binding: wgpu_texture_binding(tex.index),
                visibility,
                ty: wgpu::BindingType::Texture {
                    sample_type: wgpu::TextureSampleType::Float {
                        filterable: tex.filterable,
                    },
                    view_dimension: shader::view_dimension(tex.dim),
                    multisampled: false,
                },
                count: None,
            });
            entries.push(wgpu::BindGroupLayoutEntry {
                binding: wgpu_sampler_binding(tex.index),
                visibility,
                ty: wgpu::BindingType::Sampler(if tex.filterable {
                    wgpu::SamplerBindingType::Filtering
                } else {
                    wgpu::SamplerBindingType::NonFiltering
                }),
                count: None,
            });
        }
        let bgl = self
            .device
            .create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some("phx-group-layout"),
                entries: &entries,
            });
        let layout = Arc::new(GroupLayout {
            id: self.next_layout_id,
            bgl,
            blocks: key.blocks.clone(),
            textures: key.textures.clone(),
        });
        self.next_layout_id += 1;
        self.group_layouts.insert(key, layout.clone());
        layout
    }

    pub(super) fn defaults(&mut self) -> &Defaults {
        if self.defaults.is_none() {
            let make = |dimension: wgpu::TextureDimension,
                        view_dimension: wgpu::TextureViewDimension,
                        layers: u32| {
                let texture = self.device.create_texture(&wgpu::TextureDescriptor {
                    label: Some("phx-default-texture"),
                    size: wgpu::Extent3d {
                        width: 1,
                        height: 1,
                        depth_or_array_layers: layers,
                    },
                    mip_level_count: 1,
                    sample_count: 1,
                    dimension,
                    format: wgpu::TextureFormat::Rgba8Unorm,
                    usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
                    view_formats: &[],
                });
                let white = vec![255u8; 4 * layers as usize];
                self.queue.write_texture(
                    wgpu::TexelCopyTextureInfo {
                        texture: &texture,
                        mip_level: 0,
                        origin: wgpu::Origin3d::ZERO,
                        aspect: wgpu::TextureAspect::All,
                    },
                    &white,
                    wgpu::TexelCopyBufferLayout {
                        offset: 0,
                        bytes_per_row: Some(4),
                        rows_per_image: Some(1),
                    },
                    wgpu::Extent3d {
                        width: 1,
                        height: 1,
                        depth_or_array_layers: layers,
                    },
                );
                texture.create_view(&wgpu::TextureViewDescriptor {
                    dimension: Some(view_dimension),
                    ..Default::default()
                })
            };
            let defaults = Defaults {
                d1: make(
                    wgpu::TextureDimension::D1,
                    wgpu::TextureViewDimension::D1,
                    1,
                ),
                d2: make(
                    wgpu::TextureDimension::D2,
                    wgpu::TextureViewDimension::D2,
                    1,
                ),
                d3: make(
                    wgpu::TextureDimension::D3,
                    wgpu::TextureViewDimension::D3,
                    1,
                ),
                cube: make(
                    wgpu::TextureDimension::D2,
                    wgpu::TextureViewDimension::Cube,
                    6,
                ),
                sampler: self.device.create_sampler(&wgpu::SamplerDescriptor {
                    label: Some("phx-default-sampler"),
                    mag_filter: wgpu::FilterMode::Linear,
                    min_filter: wgpu::FilterMode::Linear,
                    ..Default::default()
                }),
                point: self.device.create_sampler(&wgpu::SamplerDescriptor {
                    label: Some("phx-point-sampler"),
                    ..Default::default()
                }),
                zero: self.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("phx-zero-block"),
                    size: 64 * 1024,
                    usage: wgpu::BufferUsages::UNIFORM,
                    mapped_at_creation: false,
                }),
                vertex_zero: self.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("phx-zero-attributes"),
                    size: 32,
                    usage: wgpu::BufferUsages::VERTEX,
                    mapped_at_creation: false,
                }),
            };
            self.defaults = Some(defaults);
        }
        self.defaults.as_ref().expect("created above")
    }

    /// The bind group of group `g` for the state `gs` under `layout`:
    /// created on a cache miss, shared with every state that has the same
    /// content.
    ///
    /// The cache key is worked out first, from ids and sizes, in a key buffer
    /// kept between calls; the wgpu buffers, views and samplers are gathered
    /// only on a miss. Most calls are hits (a material bound again), so they
    /// cost only the key and one lookup, with zero heap allocations and no
    /// texture view clones.
    pub(super) fn resolve_group(
        &mut self,
        g: u8,
        gs: &GroupState,
        layout: &Arc<GroupLayout>,
    ) -> BoundBg {
        let mut key = std::mem::take(&mut self.bg_key_scratch);
        key.clear();
        key.push(layout.id as u64);

        for block in &layout.blocks {
            if block.dynamic {
                if let Some((slot, chunk)) = gs.ring.filter(|(slot, chunk)| {
                    self.ring_uniform[*slot as usize]
                        .get(*chunk as usize)
                        .is_some()
                }) {
                    key.extend([1, slot as u64, chunk as u64, block.size as u64]);
                    continue;
                }
            } else if let Some((buffer_id, offset, size)) = gs.statics[block.index as usize]
                && self.buffers.contains_key(&buffer_id)
            {
                let size = (size.max(block.size)) as u64;
                key.extend([2, buffer_id.0 as u64, offset as u64, size]);
                continue;
            }
            // Nothing was bound: a block of zeros, so the result is
            // deterministic.
            key.extend([3, block.size as u64]);
        }

        for tex in &layout.textures {
            let resolved = gs.textures[tex.index as usize].and_then(|(tv, sampler_id)| {
                if !self.samplers.contains_key(&sampler_id) {
                    return None;
                }
                let (_, view_key) = self.sampling_view_key(&tv, tex.dim)?;
                Some((view_key, sampler_id))
            });
            append_texture_key(&mut key, tex.dim, tex.filterable, resolved);
        }

        let frame = self.frame_index;
        if self.diag.no_bg_cache {
            // Diagnostics: a key no other resolve has, so nothing is shared.
            key.push(self.next_bg_serial);
        }
        if let Some(hit) = self.bg_cache.get_mut(key.as_slice()) {
            hit.last_used = frame;
            let bound = hit.bound.clone();
            self.bg_key_scratch = key;
            return bound;
        }

        // A miss: now gather the wgpu objects themselves.
        self.defaults();
        enum Res {
            Buffer(wgpu::Buffer, u64, u64),
            View(wgpu::TextureView),
            Sampler(wgpu::Sampler),
        }
        let mut resources: Vec<(u32, Res)> =
            Vec::with_capacity(layout.blocks.len() + layout.textures.len() * 2);
        for block in &layout.blocks {
            let binding = wgpu_block_binding(block.index);
            let res = if block.dynamic {
                if let Some((slot, chunk)) = gs.ring.filter(|(slot, chunk)| {
                    self.ring_uniform[*slot as usize]
                        .get(*chunk as usize)
                        .is_some()
                }) {
                    Res::Buffer(
                        self.ring_uniform[slot as usize][chunk as usize].clone(),
                        0,
                        block.size as u64,
                    )
                } else {
                    let defaults = self.defaults.as_ref().expect("defaults");
                    Res::Buffer(defaults.zero.clone(), 0, block.size as u64)
                }
            } else if let Some((buffer_id, offset, size)) = gs.statics[block.index as usize] {
                if let Some(buffer) = self.buffers.get(&buffer_id) {
                    let size = (size.max(block.size)) as u64;
                    Res::Buffer(buffer.clone(), offset as u64, size)
                } else {
                    let defaults = self.defaults.as_ref().expect("defaults");
                    Res::Buffer(defaults.zero.clone(), 0, block.size as u64)
                }
            } else {
                let defaults = self.defaults.as_ref().expect("defaults");
                Res::Buffer(defaults.zero.clone(), 0, block.size as u64)
            };
            resources.push((binding, res));
        }
        for tex in &layout.textures {
            let mut resolved = None;
            if let Some((tv, sampler_id)) = gs.textures[tex.index as usize]
                && self.samplers.contains_key(&sampler_id)
                && let Some((view_key, _)) = self.sampling_view_key(&tv, tex.dim)
                && let Some(view) = self.resolve_sampling_view(view_key)
            {
                resolved = Some((view, self.samplers[&sampler_id].clone()));
            }
            let (view, sampler) = resolved.unwrap_or_else(|| {
                let defaults = self.defaults.as_ref().expect("defaults");
                (
                    match tex.dim {
                        TexDim::D1 => defaults.d1.clone(),
                        TexDim::D2 => defaults.d2.clone(),
                        TexDim::D3 => defaults.d3.clone(),
                        TexDim::Cube => defaults.cube.clone(),
                    },
                    defaults.sampler.clone(),
                )
            });
            let sampler = if tex.filterable {
                sampler
            } else {
                self.defaults.as_ref().expect("defaults").point.clone()
            };
            resources.push((wgpu_texture_binding(tex.index), Res::View(view)));
            resources.push((wgpu_sampler_binding(tex.index), Res::Sampler(sampler)));
        }

        let entries: Vec<wgpu::BindGroupEntry> = resources
            .iter()
            .map(|(binding, res)| wgpu::BindGroupEntry {
                binding: *binding,
                resource: match res {
                    Res::Buffer(buffer, offset, size) => {
                        wgpu::BindingResource::Buffer(wgpu::BufferBinding {
                            buffer,
                            offset: *offset,
                            size: wgpu::BufferSize::new(*size),
                        })
                    }
                    Res::View(view) => wgpu::BindingResource::TextureView(view),
                    Res::Sampler(sampler) => wgpu::BindingResource::Sampler(sampler),
                },
            })
            .collect();
        let label = match g {
            0 => "phx-group0",
            1 => "phx-group1",
            2 => "phx-group2",
            _ => "phx-group3",
        };
        let scope = self.device.push_error_scope(wgpu::ErrorFilter::Validation);
        let mut bg = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some(label),
            layout: &layout.bgl,
            entries: &entries,
        });
        drop(entries);
        drop(resources);
        if let Some(err) = resolved_now(scope.pop()) {
            if self.fatal_errors {
                panic!("wgpu error (MERIDIAN_WGPU_FATAL): {err}");
            }
            let desc = self.describe_group(g, gs, layout);
            self.warn_once(format!(
                "bind group {g} rejected, binding defaults ({desc}): {err}"
            ));
            bg = self.fallback_bind_group(g, label, gs, layout);
        }
        let bound = BoundBg {
            serial: self.next_bg_serial,
            bg,
        };
        self.next_bg_serial += 1;
        self.bg_cache.insert(
            key.clone(),
            CachedBg {
                bound: bound.clone(),
                last_used: frame,
            },
        );
        self.bg_key_scratch = key;
        bound
    }

    /// Format the block and texture slots bound to group `g` for diagnostics.
    fn describe_group(&self, g: u8, gs: &GroupState, layout: &GroupLayout) -> String {
        let mut out = format!("group {g}:");
        for block in &layout.blocks {
            if block.dynamic {
                match gs.ring {
                    Some((slot, chunk)) => {
                        let _ = write!(
                            out,
                            " block[{}]=ring({slot},{chunk},size={})",
                            block.index, block.size
                        );
                    }
                    None => {
                        let _ = write!(
                            out,
                            " block[{}]=default(dyn,size={})",
                            block.index, block.size
                        );
                    }
                }
            } else if let Some((buffer_id, offset, size)) = gs.statics[block.index as usize] {
                let actual = self.buffers.get(&buffer_id).map(|b| b.size());
                let _ = write!(
                    out,
                    " block[{}]=buf({:?},off={},req={},min={},actual={:?})",
                    block.index, buffer_id, offset, size, block.size, actual
                );
            } else {
                let _ = write!(out, " block[{}]=default(size={})", block.index, block.size);
            }
        }
        for tex in &layout.textures {
            if let Some((tv, sampler_id)) = gs.textures[tex.index as usize] {
                let res_desc = match self.resources.get(&tv.tex) {
                    Some(WgpuResource::Texture { desc, .. }) => format!(
                        "{:?}/{:?}/{}x{}x{}/mips={}",
                        desc.dim, desc.format, desc.size[0], desc.size[1], desc.size[2], desc.mips
                    ),
                    Some(_) => "non-texture".to_string(),
                    None => "missing".to_string(),
                };
                let _ = write!(
                    out,
                    " tex[{}]=({:?} {:?} slot={:?}/filter={}, res={}, smp={:?})",
                    tex.index, tv.tex, tv.dim, tex.dim, tex.filterable, res_desc, sampler_id
                );
            } else {
                let _ = write!(
                    out,
                    " tex[{}]=default({:?}/filter={})",
                    tex.index, tex.dim, tex.filterable
                );
            }
        }
        out
    }

    /// Build a valid fallback bind group for `layout`: dynamic ring buffers stay
    /// intact (draw calls still pass dynamic offsets for them), while static
    /// buffers, textures, and samplers are replaced by `defaults`.
    fn fallback_bind_group(
        &mut self,
        g: u8,
        label: &'static str,
        gs: &GroupState,
        layout: &GroupLayout,
    ) -> wgpu::BindGroup {
        self.defaults();
        enum Res {
            Buffer(wgpu::Buffer, u64, u64),
            View(wgpu::TextureView),
            Sampler(wgpu::Sampler),
        }
        let mut resources: Vec<(u32, Res)> =
            Vec::with_capacity(layout.blocks.len() + layout.textures.len() * 2);
        for block in &layout.blocks {
            let binding = wgpu_block_binding(block.index);
            let res = if block.dynamic
                && let Some((slot, chunk)) = gs.ring.filter(|(slot, chunk)| {
                    self.ring_uniform[*slot as usize]
                        .get(*chunk as usize)
                        .is_some()
                }) {
                Res::Buffer(
                    self.ring_uniform[slot as usize][chunk as usize].clone(),
                    0,
                    block.size as u64,
                )
            } else {
                let defaults = self.defaults.as_ref().expect("defaults");
                Res::Buffer(defaults.zero.clone(), 0, block.size as u64)
            };
            resources.push((binding, res));
        }
        for tex in &layout.textures {
            let defaults = self.defaults.as_ref().expect("defaults");
            let view = match tex.dim {
                TexDim::D1 => defaults.d1.clone(),
                TexDim::D2 => defaults.d2.clone(),
                TexDim::D3 => defaults.d3.clone(),
                TexDim::Cube => defaults.cube.clone(),
            };
            let sampler = if tex.filterable {
                defaults.sampler.clone()
            } else {
                defaults.point.clone()
            };
            resources.push((wgpu_texture_binding(tex.index), Res::View(view)));
            resources.push((wgpu_sampler_binding(tex.index), Res::Sampler(sampler)));
        }
        let entries: Vec<wgpu::BindGroupEntry> = resources
            .iter()
            .map(|(binding, res)| wgpu::BindGroupEntry {
                binding: *binding,
                resource: match res {
                    Res::Buffer(buffer, offset, size) => {
                        wgpu::BindingResource::Buffer(wgpu::BufferBinding {
                            buffer,
                            offset: *offset,
                            size: wgpu::BufferSize::new(*size),
                        })
                    }
                    Res::View(view) => wgpu::BindingResource::TextureView(view),
                    Res::Sampler(sampler) => wgpu::BindingResource::Sampler(sampler),
                },
            })
            .collect();
        let scope = self.device.push_error_scope(wgpu::ErrorFilter::Validation);
        let bg = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some(label),
            layout: &layout.bgl,
            entries: &entries,
        });
        drop(entries);
        drop(resources);
        if let Some(err) = resolved_now(scope.pop()) {
            self.warn_once(format!("fallback bind group {g} rejected: {err}"));
        }
        bg
    }

    /// Drop bind groups nothing has used for a few frames (they hold their
    /// textures alive).
    pub(super) fn sweep_bind_groups(&mut self) {
        let frame = self.frame_index;
        self.bg_cache.retain(|_, c| c.last_used + 4 >= frame);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::thread::command_executor_wgpu::pass::{
        compute_sampling_view_key, view_key_words,
    };

    #[test]
    fn texture_key_matches_default_when_unbound_or_missing_sampler() {
        let tv = TexView::full(ResourceId(42), ViewDim::D2, [16, 16]);
        let view_key = compute_sampling_view_key(&tv, TexDim::D2, 4, 1, TexDim::D2).unwrap();
        let words = view_key_words(&view_key);

        let mut valid_key = Vec::new();
        append_texture_key(
            &mut valid_key,
            TexDim::D2,
            true,
            Some((words, SamplerId(7))),
        );
        assert_eq!(valid_key, [4, 42, 1, 1, 4, 0, 7]);

        // Unbound texture and missing-sampler fallback both encode [5, dim_code].
        let mut unbound_key = Vec::new();
        append_texture_key(&mut unbound_key, TexDim::D2, true, None);
        assert_eq!(unbound_key, [5, dim_code(TexDim::D2)]);

        // Non-filterable slots append tag 6 regardless of whether a texture matched.
        let mut fetch_valid = Vec::new();
        append_texture_key(
            &mut fetch_valid,
            TexDim::D2,
            false,
            Some((words, SamplerId(7))),
        );
        assert_eq!(fetch_valid, [4, 42, 1, 1, 4, 0, 7, 6]);

        let mut fetch_default = Vec::new();
        append_texture_key(&mut fetch_default, TexDim::Cube, false, None);
        assert_eq!(fetch_default, [5, dim_code(TexDim::Cube), 6]);
    }

    /// Record a minimal render pass that sets `bg` and verify wgpu emits no
    /// validation errors.
    fn sets_cleanly(
        ex: &WgpuCommandExecutor,
        bg: &wgpu::BindGroup,
        dynamic_offsets: &[u32],
    ) -> bool {
        let target = ex.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("test-set-bg-target"),
            size: wgpu::Extent3d {
                width: 1,
                height: 1,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let view = target.create_view(&Default::default());
        let scope = ex.device.push_error_scope(wgpu::ErrorFilter::Validation);
        let mut enc = ex.device.create_command_encoder(&Default::default());
        {
            let mut rpass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("test-set-bg"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
                multiview_mask: None,
            });
            rpass.set_bind_group(0, bg, dynamic_offsets);
        }
        ex.queue.submit(Some(enc.finish()));
        resolved_now(scope.pop()).is_none()
    }

    /// A bind group rejected by wgpu validation logs once and caches a valid
    /// default fallback so subsequent draws set it cleanly.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_rejected_bind_group_binds_defaults_once() {
        let Some(mut ex) = super::super::tests::headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;

        let layout = ex.group_layout(GroupLayoutKey {
            blocks: vec![BlockSlot {
                index: 0,
                size: 64,
                dynamic: false,
            }],
            textures: Vec::new(),
        });
        // Buffer smaller than `min_binding_size` (64) triggers a validation error.
        ex.execute(RenderCommand::CreateBuffer {
            id: BufferId(1),
            size: 16,
        });

        let mut gs = GroupState::new();
        gs.set_entries(&[BindEntry::Uniform {
            index: 0,
            buffer: BufferId(1),
            offset: 0,
            size: 16,
        }]);

        let first = ex.resolve_group(1, &gs, &layout);
        assert!(
            sets_cleanly(&ex, &first.bg, &[]),
            "fallback bind group must be valid"
        );
        assert_eq!(ex.warned.len(), 1);

        // Cache hit reuses the valid fallback without logging again.
        let second = ex.resolve_group(1, &gs, &layout);
        assert_eq!(second.serial, first.serial);
        assert!(sets_cleanly(&ex, &second.bg, &[]));
        assert_eq!(ex.warned.len(), 1);
    }

    /// A texture rejected by wgpu validation is not stored in `resources`
    /// (and evicts any prior texture under the same id), so bind groups that
    /// sample it cleanly fall back to the default texture.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_rejected_texture_samples_the_default() {
        use crate::render::Samplers;
        let Some(mut ex) = super::super::tests::headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;

        ex.execute(RenderCommand::CreateSampler {
            id: SamplerId(1),
            desc: Samplers::LinearClamp.desc(),
        });
        let layout = ex.group_layout(GroupLayoutKey {
            blocks: Vec::new(),
            textures: vec![TexSlot {
                index: 0,
                dim: TexDim::D2,
                filterable: true,
            }],
        });

        // First create a valid texture and cache a view/bind group for it.
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(TexDesc::d2(4, 4, TexFormat::RGBA8)),
            data: None,
        });
        let mut gs = GroupState::new();
        gs.set_texture(
            0,
            Some((
                TexView::full(ResourceId(2), ViewDim::D2, [4, 4]),
                SamplerId(1),
            )),
        );
        let initial = ex.resolve_group(1, &gs, &layout);
        assert!(sets_cleanly(&ex, &initial.bg, &[]));
        assert_eq!(ex.views.len(), 1);
        let gen_before = ex.generation_of(ResourceId(2));

        // Recreate under the same id with invalid dimensions (width 0).
        let mut bad_desc = TexDesc::d2(4, 4, TexFormat::RGBA8);
        bad_desc.size[0] = 0;
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(bad_desc),
            data: None,
        });
        assert!(!ex.resources.contains_key(&ResourceId(2)));
        assert!(ex.views.is_empty());
        assert!(ex.generation_of(ResourceId(2)) > gen_before);
        assert_eq!(ex.warned.len(), 1);

        // Sampling the rejected id now resolves to the valid default bind group.
        let after = ex.resolve_group(1, &gs, &layout);
        assert!(sets_cleanly(&ex, &after.bg, &[]));
        let unbound = ex.resolve_group(1, &GroupState::new(), &layout);
        assert_eq!(after.serial, unbound.serial);
    }
}
