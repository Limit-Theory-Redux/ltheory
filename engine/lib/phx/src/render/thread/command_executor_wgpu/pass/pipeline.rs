//! What a pipeline is made of, and making it. `prepare_variant` gathers it on the render thread; the
//! `VariantBuild` it gives makes the pipeline there or on a warming thread (`warm`).

use super::super::bind::resolved_now;
use super::*;

impl WgpuCommandExecutor {
    /// The fragment module of `shader` for targets of `colors`: outputs that
    /// go to a fixed-point format are clamped to 0..1 before blending, as
    /// OpenGL does (see `shader::wrap_fragment_clamp`).
    fn fragment_module(
        &mut self,
        shader_id: ResourceId,
        colors: &[Option<wgpu::TextureFormat>; MAX_COLOR_ATTACHMENTS],
    ) -> Option<wgpu::ShaderModule> {
        let mut mask = 0u32;
        for (i, format) in colors.iter().enumerate() {
            if format.is_some_and(|f| !is_float_format(f)) {
                mask |= 1 << i;
            }
        }
        let shader = match self.resources.get(&shader_id) {
            Some(WgpuResource::Shader(s)) => s,
            _ => return None,
        };
        let mask = shader
            .fs_named_outputs
            .iter()
            .fold(0, |m, o| m | (mask & (1 << o.location)));
        if mask == 0 {
            return Some(shader.fs.clone());
        }
        let key = (shader_id, self.generation_of(shader_id), mask);
        if let Some(module) = self.fs_clamped.get(&key) {
            return Some(module.clone());
        }
        // The stage was checked for read loose uniforms when it was created.
        let wrapped = shader::wrap_fragment_clamp(&shader.fs_code, &shader.fs_named_outputs, mask)
            .and_then(|code| shader::parse_stage(wgpu::naga::ShaderStage::Fragment, &code, &[]));
        let module = match wrapped {
            Ok(module) => self.shader_module("phx-fragment-clamped", module),
            Err(e) => {
                error!("wgpu: clamped fragment variant of {shader_id:?} failed: {e}");
                return None;
            }
        };
        self.fs_clamped.insert(key, module.clone());
        Some(module)
    }

    /// What it takes to make the pipeline for `key`, gathered on this thread (the fragment module for
    /// its targets, the vertex buffers, the targets, the depth): `VariantBuild::create` makes it,
    /// here or on another thread.
    pub(super) fn prepare_variant(
        &mut self,
        key: &VariantKey,
        desc: &PipelineDesc,
    ) -> Option<VariantBuild> {
        let fs_module = self.fragment_module(desc.shader, &key.colors)?;
        let shader = match self.resources.get(&desc.shader) {
            Some(WgpuResource::Shader(s)) => s,
            _ => {
                warn!(
                    "wgpu: pipeline {:?}: shader {:?} not found",
                    key.pipeline, desc.shader
                );
                return None;
            }
        };

        // Vertex buffers of the flavor, then the defaults for every input
        // nothing supplies.
        let mesh_attrs = |stride: u32, flags: u8| {
            let format = VertexFormat {
                has_position: flags & 1 != 0,
                has_normal: flags & 2 != 0,
                has_uv: flags & 4 != 0,
                has_color: flags & 8 != 0,
                stride,
            };
            Vb {
                stride: stride as u64,
                step: wgpu::VertexStepMode::Vertex,
                attrs: mesh_attributes(&format),
            }
        };
        let mut buffers: Vec<Vb> = match key.flavor {
            Flavor::Mesh(stride, flags) => vec![mesh_attrs(stride, flags)],
            Flavor::MeshInstanced(stride, flags) => vec![
                mesh_attrs(stride, flags),
                Vb {
                    stride: std::mem::size_of::<InstanceData>() as u64,
                    step: wgpu::VertexStepMode::Instance,
                    attrs: INSTANCE_ATTRIBUTES.to_vec(),
                },
            ],
            Flavor::MeshIndices(stride, flags) => vec![
                mesh_attrs(stride, flags),
                Vb {
                    stride: INSTANCE_INDEX_SIZE,
                    step: wgpu::VertexStepMode::Instance,
                    attrs: INSTANCE_INDEX_ATTRIBUTES.to_vec(),
                },
            ],
            Flavor::Fullscreen => vec![Vb {
                stride: std::mem::size_of::<crate::render::ImmVertex>() as u64,
                step: wgpu::VertexStepMode::Vertex,
                attrs: QUAD_ATTRIBUTES.to_vec(),
            }],
            Flavor::Imm2D => vec![Vb {
                stride: ImmLayout::D2.stride() as u64,
                step: wgpu::VertexStepMode::Vertex,
                attrs: IMM2D_ATTRIBUTES.to_vec(),
            }],
            Flavor::Imm3D => vec![Vb {
                stride: ImmLayout::D3.stride() as u64,
                step: wgpu::VertexStepMode::Vertex,
                attrs: IMM3D_ATTRIBUTES.to_vec(),
            }],
        };
        let mut defaults = Vec::new();
        for input in &shader.vs_inputs {
            let supplied = buffers
                .iter()
                .any(|b| b.attrs.iter().any(|a| a.shader_location == input.location));
            if !supplied {
                let integer = matches!(
                    input.default,
                    wgpu::VertexFormat::Uint32
                        | wgpu::VertexFormat::Uint32x2
                        | wgpu::VertexFormat::Uint32x3
                        | wgpu::VertexFormat::Uint32x4
                        | wgpu::VertexFormat::Sint32
                        | wgpu::VertexFormat::Sint32x2
                        | wgpu::VertexFormat::Sint32x3
                        | wgpu::VertexFormat::Sint32x4
                );
                // The shared 32-byte zero buffer: `(0, 0, 0, 0)` (OpenGL's
                // default attribute is `(0, 0, 0, 1)`; nothing reads the w of one).
                defaults.push(wgpu::VertexAttribute {
                    format: input.default,
                    offset: if integer { 16 } else { 0 },
                    shader_location: input.location,
                });
            }
        }
        buffers.push(Vb {
            stride: 0,
            step: wgpu::VertexStepMode::Vertex,
            attrs: defaults,
        });

        // Color targets: one per attachment of the pass. A target the shader
        // does not write masks every channel (OpenGL leaves it undefined).
        let can_blend_f32 = self.features.contains(wgpu::Features::FLOAT32_BLENDABLE);
        let blend = blend_state(desc.blend);
        let targets: Vec<Option<wgpu::ColorTargetState>> = key
            .colors
            .iter()
            .enumerate()
            .filter_map(|(i, format)| format.map(|f| (i, f)))
            .map(|(i, format)| {
                Some(wgpu::ColorTargetState {
                    format,
                    blend: if is_float32(format) && !can_blend_f32 {
                        None
                    } else {
                        blend
                    },
                    write_mask: if shader.fs_outputs.contains(&(i as u32)) {
                        wgpu::ColorWrites::ALL
                    } else {
                        wgpu::ColorWrites::empty()
                    },
                })
            })
            .collect();

        // As in OpenGL, nothing is written with the depth test off.
        let depth_stencil = key.depth.map(|format| wgpu::DepthStencilState {
            format,
            depth_write_enabled: Some(desc.depth.test && desc.depth.write),
            depth_compare: Some(if desc.depth.test {
                compare_function(desc.depth.compare)
            } else {
                wgpu::CompareFunction::Always
            }),
            stencil: wgpu::StencilState::default(),
            bias: wgpu::DepthBiasState::default(),
        });

        let strip = matches!(desc.topology, Topology::LineStrip | Topology::TriangleStrip);
        let polygon_mode = if desc.polygon == crate::render::PolygonMode::Line
            && self.features.contains(wgpu::Features::POLYGON_MODE_LINE)
        {
            wgpu::PolygonMode::Line
        } else {
            wgpu::PolygonMode::Fill
        };
        Some(VariantBuild {
            label: format!("phx-pipeline: {}", shader.name),
            fatal_errors: self.fatal_errors,
            cache: self.pipeline_cache.clone(),
            layout: shader.pipeline_layout.clone(),
            vs: shader.vs.clone(),
            fs: fs_module,
            buffers,
            targets,
            depth_stencil,
            primitive: wgpu::PrimitiveState {
                topology: topology(desc.topology),
                strip_index_format: strip.then_some(wgpu::IndexFormat::Uint32),
                // The vertex stage mirrors y (see the module docs), which
                // swaps the winding.
                front_face: wgpu::FrontFace::Cw,
                cull_mode: cull_mode(desc.cull),
                polygon_mode,
                ..Default::default()
            },
        })
    }
}

/// A vertex buffer of a pipeline: its stride, step and attributes.
struct Vb {
    stride: u64,
    step: wgpu::VertexStepMode,
    attrs: Vec<wgpu::VertexAttribute>,
}

/// Everything a pipeline is made of, owned (`prepare_variant`): it can be made on any thread.
pub(in super::super) struct VariantBuild {
    /// Names the shader, for the log.
    label: String,
    /// `LTHEORY_WGPU_FATAL`: a pipeline that cannot be made panics.
    fatal_errors: bool,
    /// The driver's cache of compiled pipelines, when it keeps one (`SetPipelineCacheDir`).
    cache: Option<wgpu::PipelineCache>,
    layout: wgpu::PipelineLayout,
    vs: wgpu::ShaderModule,
    fs: wgpu::ShaderModule,
    buffers: Vec<Vb>,
    targets: Vec<Option<wgpu::ColorTargetState>>,
    depth_stencil: Option<wgpu::DepthStencilState>,
    primitive: wgpu::PrimitiveState,
}

impl VariantBuild {
    /// Makes the pipeline: compiles its shaders for the device (on Metal and DX12, the slow part).
    /// `None` if that fails, which is logged. A frame must not draw with a pipeline that failed: wgpu
    /// then rejects everything the frame submits with it.
    pub(in super::super) fn create(&self, device: &wgpu::Device) -> Option<wgpu::RenderPipeline> {
        let layouts: Vec<Option<wgpu::VertexBufferLayout>> = self
            .buffers
            .iter()
            .map(|b| {
                Some(wgpu::VertexBufferLayout {
                    array_stride: b.stride,
                    step_mode: b.step,
                    attributes: &b.attrs,
                })
            })
            .collect();
        // A shader the device's compiler rejects is an internal error to wgpu, not a validation error.
        let internal = device.push_error_scope(wgpu::ErrorFilter::Internal);
        let validation = device.push_error_scope(wgpu::ErrorFilter::Validation);
        let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some(&self.label),
            layout: Some(&self.layout),
            vertex: wgpu::VertexState {
                module: &self.vs,
                entry_point: Some("main"),
                compilation_options: Default::default(),
                buffers: &layouts,
            },
            fragment: Some(wgpu::FragmentState {
                module: &self.fs,
                entry_point: Some("main"),
                compilation_options: Default::default(),
                targets: &self.targets,
            }),
            primitive: self.primitive,
            depth_stencil: self.depth_stencil.clone(),
            multisample: wgpu::MultisampleState::default(),
            multiview_mask: None,
            cache: self.cache.as_ref(),
        });
        let error = resolved_now(validation.pop());
        let error = error.or(resolved_now(internal.pop()));
        let Some(error) = error else {
            return Some(pipeline);
        };
        if self.fatal_errors {
            panic!("wgpu error (LTHEORY_WGPU_FATAL): {}: {error}", self.label);
        }
        error!(
            "wgpu: {} could not be made, its draws are skipped: {error}",
            self.label
        );
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A pipeline wgpu rejects (a color format for its depth) is `None`, made in the frame or warmed,
    /// and is not tried again.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_rejected_pipeline_is_left_out_and_tried_once() {
        let Some(mut ex) = super::super::super::tests::headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;
        let (shader, pipeline) = (ResourceId(1), PipelineId(1));
        let vs = "#version 330\nvoid main() { gl_Position = vec4(0.0); }";
        let fs = "#version 330\nout vec4 color;\nvoid main() { color = vec4(1.0); }";
        super::super::super::tests::create_shader(&mut ex, shader.0, vs, fs);
        let mut desc = PipelineDesc::new(shader);
        desc.vertex = VertexLayout::Fullscreen;
        ex.execute(RenderCommand::CreatePipeline {
            id: pipeline,
            desc: Box::new(desc.clone()),
        });
        let mut colors = [None; MAX_COLOR_ATTACHMENTS];
        colors[0] = Some(wgpu::TextureFormat::Rgba8Unorm);
        let mut key = VariantKey {
            pipeline,
            shader_generation: ex.generation_of(shader),
            colors,
            depth: None,
            flavor: Flavor::Fullscreen,
        };
        assert!(ex.variant(&key).is_some(), "without a depth it is made");

        key.depth = Some(wgpu::TextureFormat::Rgba8Unorm);
        let made = ex.frame_counters.pipelines_made;
        assert!(ex.variant(&key).is_none());
        assert!(ex.variant(&key).is_none());
        assert_eq!(ex.frame_counters.pipelines_made, made + 1, "tried once");

        ex.variants.clear();
        let build = ex.prepare_variant(&key, &desc).expect("prepared");
        let slot = warm::WarmPool::new(&ex.device).queue(build);
        assert!(slot.take(&ex.device).is_none(), "warmed");
    }
}
