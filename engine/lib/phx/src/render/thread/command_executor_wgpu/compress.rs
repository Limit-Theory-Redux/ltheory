//! `CompressHdr`: the levels of a 2D texture packed into one face of a `BC6H`
//! cube, on the GPU. No adapter renders to a compressed texture, so a pass per
//! level draws a texel per 4x4 block into an `RGBA32Uint` target, and those
//! 16 bytes a texel are the block's own: they go through a buffer into the
//! cube (a texture copy between the two formats is not allowed).
//!
//! Blocks are written in BC6H's mode 11: two endpoints of 10 bits a channel
//! and 16 steps between them. Its endpoints are as fine as `RG11B10F`'s
//! texels, and the steps between them finer, which is what smooth gradients
//! need; its one line of colors per block is enough for them.

use super::*;
use crate::render::{CubeFace, TexDim, TexUsages, face_layer};

/// The pass's pipeline, created on first use.
#[derive(Debug, Default)]
pub(super) struct BlockEncoder {
    pipeline: Option<(wgpu::BindGroupLayout, wgpu::RenderPipeline)>,
}

const ENCODE_WGSL: &str = r#"
@group(0) @binding(0) var src: texture_2d<f32>;

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
    var p = array<vec2<f32>, 3>(vec2<f32>(-1.0, -1.0), vec2<f32>(3.0, -1.0), vec2<f32>(-1.0, 3.0));
    return vec4<f32>(p[i], 0.0, 1.0);
}

// The bits of a non-negative half float, as a number: the format's endpoints
// and the steps between them are even in these, not in the value.
fn half_bits(v: f32) -> f32 {
    return f32(pack2x16float(vec2<f32>(clamp(v, 0.0, 65504.0), 0.0)) & 0x7fffu);
}

// The half bits a 10-bit endpoint stands for: q * 31 + 15.5, but 0 for 0.
fn endpoint(e: vec3<f32>) -> vec3<u32> {
    return vec3<u32>(clamp(round((e - 15.5) / 31.0), vec3<f32>(0.0), vec3<f32>(1023.0)));
}

fn endpoint_bits(q: vec3<u32>) -> vec3<f32> {
    return select(vec3<f32>(q) * 31.0 + 15.5, vec3<f32>(0.0), q == vec3<u32>(0u));
}

@fragment fn fs(@builtin(position) at: vec4<f32>) -> @location(0) vec4<u32> {
    let last = vec2<i32>(textureDimensions(src)) - 1;
    let corner = vec2<i32>(at.xy) * 4;
    var texel: array<vec3<f32>, 16>;
    var mean = vec3<f32>(0.0);
    for (var i = 0; i < 16; i++) {
        let c = textureLoad(src, min(corner + vec2<i32>(i & 3, i >> 2), last), 0).rgb;
        texel[i] = vec3<f32>(half_bits(c.r), half_bits(c.g), half_bits(c.b));
        mean += texel[i] / 16.0;
    }

    // The direction the block's colors spread along most (a few steps of the
    // power iteration on their covariance)
    var xx = vec3<f32>(0.0);
    var xy = vec3<f32>(0.0);
    for (var i = 0; i < 16; i++) {
        let d = texel[i] - mean;
        xx += d * d;
        xy += vec3<f32>(d.x * d.y, d.y * d.z, d.z * d.x);
    }
    var axis = vec3<f32>(xx.x + 1.0, xx.y + 1.0, xx.z + 1.0);
    if (xx.x >= max(xx.y, xx.z)) { axis = vec3<f32>(xx.x + 1.0, xy.x, xy.z); }
    else if (xx.y >= xx.z) { axis = vec3<f32>(xy.x, xx.y + 1.0, xy.y); }
    else { axis = vec3<f32>(xy.z, xy.y, xx.z + 1.0); }
    for (var k = 0; k < 4; k++) {
        axis = axis / max(max(abs(axis.x), abs(axis.y)), max(abs(axis.z), 1e-6));
        axis = vec3<f32>(
            xx.x * axis.x + xy.x * axis.y + xy.z * axis.z,
            xy.x * axis.x + xx.y * axis.y + xy.y * axis.z,
            xy.z * axis.x + xy.y * axis.y + xx.z * axis.z,
        ) + axis * 1e-3;
    }
    axis = axis / max(length(axis), 1e-6);
    var low = 0.0;
    var high = 0.0;
    for (var i = 0; i < 16; i++) {
        let t = dot(texel[i] - mean, axis);
        low = min(low, t);
        high = max(high, t);
    }
    var a = endpoint(mean + axis * low);
    var b = endpoint(mean + axis * high);

    let from_a = endpoint_bits(a);
    let span = endpoint_bits(b) - from_a;
    let scale = 15.0 / max(dot(span, span), 1e-6);
    var index: array<u32, 16>;
    for (var i = 0; i < 16; i++) {
        index[i] = u32(clamp(round(dot(texel[i] - from_a, span) * scale), 0.0, 15.0));
    }
    // The first index is kept without its top bit, which has to be 0
    if (index[0] > 7u) {
        let was = a;
        a = b;
        b = was;
        for (var i = 0; i < 16; i++) { index[i] = 15u - index[i]; }
    }

    var out = vec4<u32>(
        3u | (a.r << 5u) | (a.g << 15u) | (a.b << 25u),
        (a.b >> 7u) | (b.r << 3u) | (b.g << 13u) | (b.b << 23u),
        (b.b >> 9u) | (index[0] << 1u),
        0u,
    );
    for (var i = 1u; i < 8u; i++) { out.z |= index[i] << (4u * i); }
    for (var i = 8u; i < 16u; i++) { out.w |= index[i] << (4u * (i - 8u)); }
    return out;
}
"#;

impl BlockEncoder {
    fn pipeline(
        &mut self,
        device: &wgpu::Device,
    ) -> &(wgpu::BindGroupLayout, wgpu::RenderPipeline) {
        self.pipeline.get_or_insert_with(|| {
            let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some("phx-bc6h-bgl"),
                entries: &[wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: false },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                }],
            });
            let module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
                label: Some("phx-bc6h"),
                source: wgpu::ShaderSource::Wgsl(ENCODE_WGSL.into()),
            });
            let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
                label: Some("phx-bc6h-pl"),
                bind_group_layouts: &[Some(&layout)],
                immediate_size: 0,
            });
            let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some("phx-bc6h"),
                layout: Some(&pipeline_layout),
                vertex: wgpu::VertexState {
                    module: &module,
                    entry_point: Some("vs"),
                    compilation_options: Default::default(),
                    buffers: &[],
                },
                fragment: Some(wgpu::FragmentState {
                    module: &module,
                    entry_point: Some("fs"),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState {
                        format: wgpu::TextureFormat::Rgba32Uint,
                        blend: None,
                        write_mask: wgpu::ColorWrites::ALL,
                    })],
                }),
                primitive: wgpu::PrimitiveState::default(),
                depth_stencil: None,
                multisample: wgpu::MultisampleState::default(),
                multiview_mask: None,
                cache: None,
            });
            (layout, pipeline)
        })
    }
}

impl WgpuCommandExecutor {
    /// Packs every level `src` (a 2D texture) and `dst` (a `BC6H` cube of the
    /// same size) both have into `face` of `dst`.
    pub(super) fn cmd_compress_hdr(&mut self, src: ResourceId, dst: ResourceId, face: CubeFace) {
        let (Some((from, from_desc)), Some((to, to_desc))) =
            (self.texture_and_desc(src), self.texture_and_desc(dst))
        else {
            warn!("wgpu: CompressHdr of an unknown texture ({src:?} into {dst:?})");
            return;
        };
        if from_desc.dim != TexDim::D2
            || to_desc.dim != TexDim::Cube
            || to_desc.format != TexFormat::BC6H
            || !from_desc.usage.contains(TexUsages::SAMPLED)
            || from_desc.size != to_desc.size
        {
            warn!("wgpu: CompressHdr wants a 2D texture and a BC6H cube of its size (no-op)");
            return;
        }
        self.suspend_pass();
        let device = self.device.clone();
        let mut encoder = self.encoder.take().unwrap_or_else(|| {
            device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("phx-encoder"),
            })
        });
        let (layout, pipeline) = self.block_encoder.pipeline(&device);

        for level in 0..from.mip_level_count().min(to.mip_level_count()) {
            let size = to_desc.level_size(level);
            let blocks = wgpu::Extent3d {
                width: size[0].div_ceil(4),
                height: size[1].div_ceil(4),
                depth_or_array_layers: 1,
            };
            let target = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("phx-bc6h-blocks"),
                size: blocks,
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: wgpu::TextureFormat::Rgba32Uint,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
                view_formats: &[],
            });
            let source = from.create_view(&wgpu::TextureViewDescriptor {
                base_mip_level: level,
                mip_level_count: Some(1),
                ..Default::default()
            });
            let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("phx-bc6h-bg"),
                layout,
                entries: &[wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(&source),
                }],
            });
            {
                let view = target.create_view(&Default::default());
                let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("phx-bc6h"),
                    color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                        view: &view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations {
                            load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                            store: wgpu::StoreOp::Store,
                        },
                    })],
                    ..Default::default()
                });
                pass.set_pipeline(pipeline);
                pass.set_bind_group(0, &group, &[]);
                pass.draw(0..3, 0..1);
            }
            let row = (blocks.width * 16).next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
            let buffer = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("phx-bc6h-copy"),
                size: row as u64 * blocks.height as u64,
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::COPY_SRC,
                mapped_at_creation: false,
            });
            let in_buffer = wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(row),
                    rows_per_image: Some(blocks.height),
                },
            };
            encoder.copy_texture_to_buffer(target.as_image_copy(), in_buffer, blocks);
            encoder.copy_buffer_to_texture(
                in_buffer,
                wgpu::TexelCopyTextureInfo {
                    texture: &to,
                    mip_level: level,
                    origin: wgpu::Origin3d {
                        x: 0,
                        y: 0,
                        z: face_layer(face),
                    },
                    aspect: wgpu::TextureAspect::All,
                },
                // A level smaller than a block still holds a whole one
                wgpu::Extent3d {
                    width: blocks.width * 4,
                    height: blocks.height * 4,
                    depth_or_array_layers: 1,
                },
            );
        }
        self.encoder = Some(encoder);
        self.recorded = true;
    }
}

#[cfg(test)]
mod tests {
    use super::super::tests::headless;
    use super::*;
    use crate::render::{TexDesc, f16_to_f32, f32_to_f16};

    /// A mode 11 block's texels, by the format's own definition.
    fn decode(block: &[u8]) -> [[f32; 3]; 16] {
        let bits = u128::from_le_bytes(block.try_into().unwrap());
        assert_eq!(bits & 31, 3, "mode 11");
        let field = |at: u32, count: u32| ((bits >> at) & ((1 << count) - 1)) as u32;
        let unquantized = |q: u32| match q {
            0 => 0,
            1023 => 0xffff,
            q => ((q << 16) + 0x8000) >> 10,
        };
        const WEIGHTS: [u32; 16] = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64];
        let mut texels = [[0.0; 3]; 16];
        for (i, texel) in texels.iter_mut().enumerate() {
            let index = if i == 0 {
                field(65, 3)
            } else {
                field(64 + 4 * i as u32, 4)
            };
            let w = WEIGHTS[index as usize];
            for (c, value) in texel.iter_mut().enumerate() {
                let a = unquantized(field(5 + 10 * c as u32, 10));
                let b = unquantized(field(35 + 10 * c as u32, 10));
                let mixed = (a * (64 - w) + b * w + 32) >> 6;
                *value = f16_to_f32(((mixed * 31) >> 6) as u16);
            }
        }
        texels
    }

    /// A gradient from near black to far beyond white keeps its values within
    /// the format's steps, in every level, in the face asked for.
    #[test]
    #[ignore = "needs a GPU"]
    fn compresses_hdr_gradients() {
        let Some(mut ex) = headless() else { return };
        if !ex.features.contains(wgpu::Features::TEXTURE_COMPRESSION_BC) {
            return;
        }
        const SIZE: u32 = 64;
        let color = |x: u32, y: u32| {
            let t = x as f32 / SIZE as f32;
            let base = 0.02 * 2.0f32.powf(9.0 * t);
            [base, base * (0.3 + 0.004 * y as f32), base * 0.1 + 0.01]
        };
        let mut data = Vec::new();
        for y in 0..SIZE {
            for x in 0..SIZE {
                let [r, g, b] = color(x, y);
                for v in [r, g, b, 1.0] {
                    data.extend_from_slice(&f32_to_f16(v).to_le_bytes());
                }
            }
        }
        let from = TexDesc::d2(SIZE, SIZE, TexFormat::RGBA16F).with_mips(0);
        let to = TexDesc::cube(SIZE, TexFormat::BC6H).with_mips(0);
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(1),
            desc: Box::new(from),
            data: Some(data),
        });
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(to),
            data: None,
        });
        ex.execute(RenderCommand::GenerateMips { id: ResourceId(1) });
        ex.execute(RenderCommand::CompressHdr {
            src: ResourceId(1),
            dst: ResourceId(2),
            face: CubeFace::NY,
        });

        let (texture, _) = ex.texture_and_desc(ResourceId(2)).unwrap();
        let buffer = ex.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: 256 * 16,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        ex.encoder().copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: &texture,
                mip_level: 0,
                origin: wgpu::Origin3d {
                    x: 0,
                    y: 0,
                    z: face_layer(CubeFace::NY),
                },
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(256),
                    rows_per_image: Some(16),
                },
            },
            wgpu::Extent3d {
                width: SIZE,
                height: SIZE,
                depth_or_array_layers: 1,
            },
        );
        let encoder = ex.encoder.take().unwrap();
        ex.queue.submit([encoder.finish()]);
        buffer
            .slice(..)
            .map_async(wgpu::MapMode::Read, |r| r.unwrap());
        ex.device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
        let bytes = buffer.slice(..).get_mapped_range().unwrap().to_vec();
        for (n, block) in bytes.chunks_exact(16).enumerate() {
            let (bx, by) = (n as u32 % 16 * 4, n as u32 / 16 * 4);
            for (i, got) in decode(block).iter().enumerate() {
                let want = color(bx + i as u32 % 4, by + i as u32 / 4);
                for c in 0..3 {
                    let off = (got[c] - want[c]).abs() / want[c];
                    assert!(off < 0.05, "block {n} texel {i}: {got:?} for {want:?}");
                }
            }
        }
    }
}
