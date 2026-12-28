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

use super::*;
use crate::render::{TexDim, wgpu_block_binding, wgpu_sampler_binding, wgpu_texture_binding};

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

    /// Whether `layout` has a block that a bind group must fill and none did (the ring's blocks come
    /// with `alloc`).
    pub fn misses_block(&self, layout: &GroupLayout) -> bool {
        layout
            .blocks
            .iter()
            .any(|b| !b.dynamic && matches!(self.statics.get(b.index as usize), Some(None)))
    }

    pub fn set_texture(&mut self, index: usize, value: Option<(TexView, SamplerId)>) {
        if let Some(slot) = self.textures.get_mut(index) {
            if *slot != value {
                *slot = value;
                self.dirty = true;
            }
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
    pub(super) fn resolve_group(
        &mut self,
        g: u8,
        gs: &GroupState,
        layout: &Arc<GroupLayout>,
    ) -> BoundBg {
        enum Res {
            Buffer(wgpu::Buffer, u64, u64),
            View(wgpu::TextureView),
            Sampler(wgpu::Sampler),
        }
        let mut key: Vec<u64> =
            Vec::with_capacity(4 + layout.blocks.len() * 4 + layout.textures.len() * 8);
        key.push(layout.id as u64);
        // (binding, resource) in layout order.
        let mut resources: Vec<(u32, Res)> = Vec::new();
        self.defaults();

        for block in &layout.blocks {
            let binding = wgpu_block_binding(block.index);
            if block.dynamic {
                if let Some(((slot, chunk), buffer)) = gs.ring.and_then(|(slot, chunk)| {
                    self.ring_uniform[slot as usize]
                        .get(chunk as usize)
                        .map(|b| ((slot, chunk), b))
                }) {
                    key.extend([1, slot as u64, chunk as u64, block.size as u64]);
                    resources.push((binding, Res::Buffer(buffer.clone(), 0, block.size as u64)));
                    continue;
                }
            } else if let Some((buffer_id, offset, size)) = gs.statics[block.index as usize] {
                if let Some(buffer) = self.buffers.get(&buffer_id) {
                    let size = (size.max(block.size)) as u64;
                    key.extend([2, buffer_id.0 as u64, offset as u64, size]);
                    resources.push((binding, Res::Buffer(buffer.clone(), offset as u64, size)));
                    continue;
                }
            }
            // Nothing was bound: a block of zeros, so the result is
            // deterministic.
            key.extend([3, block.size as u64]);
            let zero = self.defaults.as_ref().expect("defaults").zero.clone();
            resources.push((binding, Res::Buffer(zero, 0, block.size as u64)));
        }

        for tex in &layout.textures {
            let tex_binding = wgpu_texture_binding(tex.index);
            let bound = gs.textures[tex.index as usize];
            let mut view = None;
            let mut sampler = None;
            if let Some((tv, sampler_id)) = bound {
                if let Some((v, view_key)) = self.sampling_view(&tv, tex.dim) {
                    key.extend(view_key);
                    view = Some(v);
                    sampler = self.samplers.get(&sampler_id).cloned();
                    key.push(sampler_id.0 as u64);
                }
            }
            let (view, sampler) = match (view, sampler) {
                (Some(v), Some(s)) => (v, s),
                _ => {
                    let defaults = self.defaults.as_ref().expect("defaults");
                    key.extend([5, dim_code(tex.dim)]);
                    let v = match tex.dim {
                        TexDim::D1 => defaults.d1.clone(),
                        TexDim::D2 => defaults.d2.clone(),
                        TexDim::D3 => defaults.d3.clone(),
                        TexDim::Cube => defaults.cube.clone(),
                    };
                    (v, defaults.sampler.clone())
                }
            };
            let sampler = if tex.filterable {
                sampler
            } else {
                key.push(6);
                self.defaults.as_ref().expect("defaults").point.clone()
            };
            resources.push((tex_binding, Res::View(view)));
            resources.push((wgpu_sampler_binding(tex.index), Res::Sampler(sampler)));
        }

        let frame = self.frame_index;
        if self.diag.no_bg_cache {
            // Diagnostics: a key no other resolve has, so nothing is shared.
            key.push(self.next_bg_serial);
        }
        if let Some(hit) = self.bg_cache.get_mut(&key) {
            hit.last_used = frame;
            return hit.bound.clone();
        }
        let label = match g {
            0 => "phx-group0",
            1 => "phx-group1",
            2 => "phx-group2",
            _ => "phx-group3",
        };
        let create = |device: &wgpu::Device, resources: &[(u32, Res)]| {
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
            let scope = device.push_error_scope(wgpu::ErrorFilter::Validation);
            let bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some(label),
                layout: &layout.bgl,
                entries: &entries,
            });
            (bg, resolved_now(scope.pop()))
        };
        let (mut bg, error) = create(&self.device, &resources);
        if let Some(error) = error {
            // An invalid bind group fails every command buffer that sets it,
            // and the cache would hand it out every frame. Say once what it
            // held, and bind defaults in its place: the ring blocks stay (the
            // draw's dynamic offset needs them), everything else is replaced.
            let what = self.describe_group(gs, layout);
            if self.fatal_errors {
                panic!("wgpu error (LTHEORY_WGPU_FATAL): {label}: {error}\n{what}");
            }
            self.warn_once(format!(
                "{label} could not be made, defaults are bound instead: {error}\n{what}"
            ));
            let defaults = self.defaults.as_ref().expect("defaults");
            let fallback: Vec<(u32, Res)> = layout
                .blocks
                .iter()
                .map(|block| {
                    let binding = wgpu_block_binding(block.index);
                    let kept = block.dynamic.then(|| {
                        resources.iter().find_map(|(b, res)| match res {
                            Res::Buffer(buffer, offset, size) if *b == binding => {
                                Some(Res::Buffer(buffer.clone(), *offset, *size))
                            }
                            _ => None,
                        })
                    });
                    let res = kept.flatten().unwrap_or_else(|| {
                        Res::Buffer(defaults.zero.clone(), 0, block.size as u64)
                    });
                    (binding, res)
                })
                .chain(layout.textures.iter().flat_map(|tex| {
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
                    [
                        (wgpu_texture_binding(tex.index), Res::View(view)),
                        (wgpu_sampler_binding(tex.index), Res::Sampler(sampler)),
                    ]
                }))
                .collect();
            let (fallback_bg, fallback_error) = create(&self.device, &fallback);
            if let Some(fallback_error) = fallback_error {
                self.warn_once(format!(
                    "{label}: the bind group of defaults could not be made either: {fallback_error}"
                ));
            }
            bg = fallback_bg;
        }
        let bound = BoundBg {
            serial: self.next_bg_serial,
            bg,
        };
        self.next_bg_serial += 1;
        self.bg_cache.insert(
            key,
            CachedBg {
                bound: bound.clone(),
                last_used: frame,
            },
        );
        bound
    }

    /// What the state `gs` puts in each slot of `layout`, one slot a line:
    /// the buffer ranges of the blocks, and the textures (format, usage,
    /// samples, size) and samplers. For the log when a bind group fails.
    fn describe_group(&self, gs: &GroupState, layout: &GroupLayout) -> String {
        let mut lines = Vec::new();
        for block in &layout.blocks {
            let bound = if block.dynamic {
                format!("ring {:?}", gs.ring)
            } else {
                match gs.statics[block.index as usize] {
                    Some((id, offset, size)) => match self.buffers.get(&id) {
                        Some(buffer) => format!(
                            "buffer {} bytes {offset}..+{size} of {}",
                            id.0,
                            buffer.size()
                        ),
                        None => format!("buffer {} (not created)", id.0),
                    },
                    None => "nothing".into(),
                }
            };
            lines.push(format!(
                "  block {} ({} bytes): {bound}",
                block.index, block.size
            ));
        }
        for tex in &layout.textures {
            let bound = match gs.textures[tex.index as usize] {
                Some((tv, sampler)) => match self.texture_and_desc(tv.tex) {
                    Some((texture, desc)) => format!(
                        "texture {} (gen {}, {:?} {:?} {:?}, usage {:?}, {} samples, {:?}, {} mips; view {:?} mips {}+{}), sampler {}",
                        tv.tex.0,
                        self.generation_of(tv.tex),
                        desc.dim,
                        desc.format,
                        texture.format(),
                        texture.usage(),
                        texture.sample_count(),
                        texture.size(),
                        texture.mip_level_count(),
                        tv.dim,
                        tv.base_mip,
                        tv.mip_count,
                        sampler.0
                    ),
                    None => format!("texture {} (not found), sampler {}", tv.tex.0, sampler.0),
                },
                None => "nothing".into(),
            };
            lines.push(format!(
                "  sampler {} ({:?}, {}): {bound}",
                tex.index,
                tex.dim,
                if tex.filterable {
                    "filterable"
                } else {
                    "fetch only"
                }
            ));
        }
        lines.join("\n")
    }

    /// Drop bind groups nothing has used for a few frames (they hold their
    /// textures alive).
    pub(super) fn sweep_bind_groups(&mut self) {
        let frame = self.frame_index;
        self.bg_cache.retain(|_, c| c.last_used + 4 >= frame);
    }
}

/// The value of a future that is already done when made, as wgpu's native
/// error scopes are (`ErrorScopeGuard::pop`); `None` if it is not.
pub(super) fn resolved_now<T>(future: impl std::future::Future<Output = Option<T>>) -> Option<T> {
    let mut future = std::pin::pin!(future);
    let mut cx = std::task::Context::from_waker(std::task::Waker::noop());
    match future.as_mut().poll(&mut cx) {
        std::task::Poll::Ready(value) => value,
        std::task::Poll::Pending => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Whether `bg` is a valid bind group: setting it in a pass and finishing
    /// the encoder reports no validation error.
    fn sets_cleanly(ex: &WgpuCommandExecutor, bg: &wgpu::BindGroup) -> Option<wgpu::Error> {
        let target = ex.device.create_texture(&wgpu::TextureDescriptor {
            label: None,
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
        let mut encoder = ex.device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations::default(),
                })],
                ..Default::default()
            });
            pass.set_bind_group(0, bg, &[]);
        }
        let _ = encoder.finish();
        resolved_now(scope.pop())
    }

    /// A state wgpu rejects (a block range past its buffer's end) binds
    /// defaults instead of an invalid bind group, says so once, and the
    /// replacement is what the cache hands out from then on.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_rejected_bind_group_binds_defaults_once() {
        let Some(mut ex) = super::super::tests::headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;
        ex.cmd_create_buffer(BufferId(0), 256);
        let layout = ex.group_layout(GroupLayoutKey {
            blocks: vec![BlockSlot {
                index: 0,
                size: 64,
                dynamic: false,
            }],
            textures: Vec::new(),
        });
        let mut gs = GroupState::new();
        gs.statics[0] = Some((BufferId(0), 256, 64));

        let first = ex.resolve_group(1, &gs, &layout);
        let warned = |ex: &WgpuCommandExecutor| {
            ex.warned
                .iter()
                .filter(|w| w.starts_with("phx-group1 could not be made"))
                .count()
        };
        assert_eq!(warned(&ex), 1, "{:?}", ex.warned);
        assert!(
            ex.warned
                .iter()
                .any(|w| w.contains("buffer 0 bytes 256..+64 of 256")),
            "the warning names the range: {:?}",
            ex.warned
        );
        if let Some(error) = sets_cleanly(&ex, &first.bg) {
            panic!("the defaults bound instead are invalid: {error}");
        }

        let again = ex.resolve_group(1, &gs, &layout);
        assert_eq!(again.serial, first.serial, "the replacement is cached");
        assert_eq!(warned(&ex), 1);
    }

    /// A texture wgpu rejects (wider than the device allows) is left out, said once, and a
    /// sampler bound to it gets a default texture in a valid bind group.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_rejected_texture_samples_the_default() {
        use crate::render::{TexDesc, TexFormat, TexView, ViewDim};
        let Some(mut ex) = super::super::tests::headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;
        let id = ResourceId(7);
        ex.execute(RenderCommand::CreateTexture {
            id,
            desc: Box::new(TexDesc::d2(16384, 4, TexFormat::RGBA8)),
            data: None,
        });
        assert!(
            ex.texture_and_desc(id).is_none(),
            "the rejected texture is left out"
        );
        let warned = |ex: &WgpuCommandExecutor| {
            ex.warned
                .iter()
                .filter(|w| w.starts_with("texture ResourceId(7) could not be made"))
                .count()
        };
        assert_eq!(warned(&ex), 1, "{:?}", ex.warned);

        let layout = ex.group_layout(GroupLayoutKey {
            blocks: Vec::new(),
            textures: vec![TexSlot {
                index: 0,
                dim: TexDim::D2,
                filterable: true,
            }],
        });
        let mut gs = GroupState::new();
        gs.textures[0] = Some((TexView::full(id, ViewDim::D2, [16384, 4]), SamplerId(0)));
        let bound = ex.resolve_group(1, &gs, &layout);
        assert!(
            !ex.warned
                .iter()
                .any(|w| w.contains("phx-group1 could not be made")),
            "{:?}",
            ex.warned
        );
        if let Some(error) = sets_cleanly(&ex, &bound.bg) {
            panic!("the bind group sampling the rejected texture is invalid: {error}");
        }
    }
}
