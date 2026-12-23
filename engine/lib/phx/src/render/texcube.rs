use glam::{Vec3, Vec4};
use image::{DynamicImage, GenericImageView, ImageBuffer, ImageReader, Rgba};

use super::{
    CUBE_FACES, CubeFace, DataFormat, PassCmd, PipelineDesc, PixelFormat, Samplers, Tex2D,
    TexFormat, VertexLayout,
};
use crate::render::{
    LoadOp, RenderPassDesc, Renderer, ResourceHandle, ResourceId, Shader, TexDesc, TexRegion,
    TexUsages, TexView, ViewDim, convert_slice, read_layout,
};
use crate::rf::Rf;
use crate::system::Bytes;

/// Van der Corput radical inverse in base 2, mapping `i` into `[0, 1)`.
fn radical_inverse_vdc(i: u32) -> f64 {
    (i.reverse_bits() as f64) * (1.0 / (1u64 << 32) as f64)
}

/// Deterministic 2D Hammersley low-discrepancy point in `[0, 1)^2`.
fn hammersley_2d(i: u32, count: u32) -> (f64, f64) {
    let e1 = (i as f64 + 0.5) / (count as f64);
    let e2 = radical_inverse_vdc(i);
    (e1, e2)
}

/// Generates deterministic GGX lobe samples `(dir_t, dir_b, dir_n, mip_level)`
/// for roughness squared `alpha` and source cubemap face size `src_size` using
/// a 2D Hammersley sequence and filtered importance sampling.
fn ggx_sample_directions(sample_count: u32, alpha: f64, src_size: u32) -> Vec<Vec4> {
    let mut sample_buffer = Vec::with_capacity(sample_count as usize);
    let a2 = (alpha * alpha).max(1e-6);
    let src_size_f = src_size.max(1) as f64;
    let sa_texel = 4.0 * std::f64::consts::PI / (6.0 * src_size_f * src_size_f);
    let inv_samples = 1.0 / (sample_count as f64);

    for i in 0..sample_count {
        let (e1, e2) = hammersley_2d(i, sample_count);
        let pitch = f64::atan2(alpha * f64::sqrt(e1), f64::sqrt(1.0 - e1));
        let yaw = std::f64::consts::TAU * e2;
        let cos_pitch = pitch.cos();
        let sin_pitch = pitch.sin();
        let dir_t = sin_pitch * yaw.sin();
        let dir_b = sin_pitch * yaw.cos();
        let dir_n = cos_pitch;

        let denom = cos_pitch * cos_pitch * (a2 - 1.0) + 1.0;
        let pdf = (a2 * cos_pitch) / (std::f64::consts::PI * denom * denom) + 1e-6;
        let sa_sample = inv_samples / pdf;
        let mip_level = (0.5 * (sa_sample / sa_texel).log2()).max(0.0);

        sample_buffer.push(Vec4::new(
            dir_t as f32,
            dir_b as f32,
            dir_n as f32,
            mip_level as f32,
        ));
    }
    sample_buffer
}

#[derive(Clone)]
pub struct TexCube {
    shared: Rf<TexCubeShared>,
}

struct TexCubeShared {
    handle: ResourceHandle,
    desc: TexDesc,
}

#[derive(Copy, Clone)]
#[repr(C)]
pub struct Face {
    pub face: CubeFace,
    pub look: Vec3,
    pub up: Vec3,
}

pub(crate) const K_FACES: [Face; 6] = [
    Face {
        face: CubeFace::PX,
        look: Vec3::X,
        up: Vec3::Y,
    },
    Face {
        face: CubeFace::NX,
        look: Vec3::NEG_X,
        up: Vec3::Y,
    },
    Face {
        face: CubeFace::PY,
        look: Vec3::Y,
        up: Vec3::NEG_Z,
    },
    Face {
        face: CubeFace::NY,
        look: Vec3::NEG_Y,
        up: Vec3::Z,
    },
    Face {
        face: CubeFace::PZ,
        look: Vec3::Z,
        up: Vec3::Y,
    },
    Face {
        face: CubeFace::NZ,
        look: Vec3::NEG_Z,
        up: Vec3::Y,
    },
];

const K_FACE_EXT: [&str; 6] = ["px", "py", "pz", "nx", "ny", "nz"];

impl TexCube {
    pub fn resource_id(&self) -> ResourceId {
        self.shared.as_ref().handle.id()
    }

    pub fn get_data<T: Clone + Default>(
        &self,
        r: &mut Renderer,
        face: CubeFace,
        level: i32,
        tf: TexFormat,
        df: DataFormat,
    ) -> Vec<T> {
        let this = self.shared.as_ref();
        // `tf` says how many components the data has (its `TexFormat` layout).
        let pf = PixelFormat::for_components(TexFormat::components(tf));
        let region = TexRegion::face(&this.desc, face, level as u32);
        read_layout(r, this.handle.id(), region, pf, df)
    }

    pub fn set_data<T>(
        &mut self,
        r: &mut Renderer,
        data: &[T],
        face: CubeFace,
        level: i32,
        tf: TexFormat,
        df: DataFormat,
    ) {
        let this = self.shared.as_ref();
        // `tf` says how many components the data has (its `TexFormat` layout);
        // the texture takes it in its own format.
        let pf = PixelFormat::for_components(TexFormat::components(tf));
        let bytes = convert_slice(data, pf, df, this.desc.format);
        r.update_texture(
            this.handle.id(),
            TexRegion::face(&this.desc, face, level as u32),
            bytes,
        );
    }

    fn create(r: &mut Renderer, desc: TexDesc) -> TexCube {
        if TexFormat::is_depth(desc.format) {
            panic!("Cannot create cubemap with depth format");
        }

        let handle = r.create_resource();
        r.create_texture(handle.id(), &desc, None);

        TexCube {
            shared: Rf::new(TexCubeShared { handle, desc }),
        }
    }

    fn size(&self) -> i32 {
        self.shared.as_ref().desc.size[0] as i32
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TexCube {
    #[bind(name = "Create")]
    pub fn new(r: &mut Renderer, size: i32, format: TexFormat) -> TexCube {
        Self::create(r, TexDesc::cube(size as u32, format))
    }

    /// A cube with `mips` levels (0 = the full chain) and the `TexUsage` bits
    /// in `usage` (0 = the default for the kind).
    #[bind(name = "CreateDesc")]
    pub fn new_desc(
        r: &mut Renderer,
        size: i32,
        format: TexFormat,
        mips: i32,
        usage: u32,
    ) -> TexCube {
        let mut desc = TexDesc::cube(size as u32, format).with_mips(mips.max(0) as u32);
        if usage != 0 {
            desc = desc.with_usage(TexUsages(usage));
        }
        Self::create(r, desc)
    }

    #[bind(meta = false)]
    pub fn load(r: &mut Renderer, path: &str) -> TexCube {
        let mut size = 0;
        let mut faces: Vec<Vec<u8>> = Vec::with_capacity(6);

        for i in 0..6 {
            let face_path = format!("{}{}.jpg", path, K_FACE_EXT[i as usize]);

            let reader = ImageReader::open(&face_path).unwrap_or_else(|_| {
                panic!("Failed to load cubemap face from '{face_path}', unable to open file")
            });
            let img = reader.decode().unwrap_or_else(|_| {
                panic!("Failed to load cubemap face from '{face_path}', decode failed")
            });
            let (width, height) = img.dimensions();

            // Cubes are RGBA8: an RGB face gets an opaque alpha.
            let buffer = match img {
                DynamicImage::ImageRgba8(buf) => buf.into_raw(),
                DynamicImage::ImageRgb8(buf) => {
                    DynamicImage::ImageRgb8(buf).into_rgba8().into_raw()
                }
                _ => panic!(
                    "Failed to load cubemap face from '{face_path}', unsupported image format"
                ),
            };

            if width != height {
                panic!("Loaded cubemap face is not square");
            }

            if i != 0 {
                if width != size as u32 || height != size as u32 {
                    panic!("Cubemap face {i} has a different resolution");
                }
            } else {
                size = width as i32;
            }

            faces.push(buffer);
        }

        let cube = Self::create(r, TexDesc::cube(size as u32, TexFormat::RGBA8));
        let (id, desc) = {
            let this = cube.shared.as_ref();
            (this.handle.id(), this.desc)
        };
        for (i, buffer) in faces.into_iter().enumerate() {
            r.update_texture(id, TexRegion::face(&desc, K_FACES[i].face, 0), buffer);
        }
        cube
    }

    /// View of the whole cube, for sampling.
    pub fn view(&self) -> TexView {
        let size = self.size().max(1);
        TexView::full(self.resource_id(), ViewDim::Cube, [size, size])
    }

    /// View of one face at mip level 0, usable as a render attachment.
    pub fn face_view(&self, face: CubeFace) -> TexView {
        self.face_mip_view(face, 0)
    }

    /// View of one face at the given mip level, usable as a render attachment.
    pub fn face_mip_view(&self, face: CubeFace, level: i32) -> TexView {
        let size = (self.size() >> level).max(1);
        TexView::new(
            self.resource_id(),
            ViewDim::CubeFace(face),
            level,
            [size, size],
        )
    }

    #[bind(meta = false)]
    pub fn clear(&mut self, r: &mut Renderer, red: f32, green: f32, blue: f32, alpha: f32) {
        for i in 0..6 {
            let face = K_FACES[i as usize];
            let desc = RenderPassDesc::with_color(
                "TexCube.clear",
                self.face_view(face.face),
                LoadOp::Clear,
                [red, green, blue, alpha],
            );
            r.begin_pass_intern(&desc);
            r.end_pass_intern();
        }
    }

    #[bind(meta = false)]
    pub fn save(&mut self, r: &mut Renderer, path: &str) {
        self.save_level(r, path, 0);
    }

    #[bind(meta = false)]
    pub fn save_level(&mut self, r: &mut Renderer, path: &str, level: i32) {
        let this = self.shared.as_ref();
        let size = this.desc.size[0] as i32 >> level;

        for i in 0..6 {
            let face = K_FACES[i as usize].face;
            let face_path = format!("{}{}.png", path, K_FACE_EXT[i as usize]);

            let data: Vec<u8> = self.get_data(r, face, level, TexFormat::RGBA8, DataFormat::U8);
            if let Some(image_buffer) =
                ImageBuffer::<Rgba<u8>, _>::from_raw(size as u32, size as u32, data)
                && let Err(e) = image_buffer.save(&face_path)
            {
                tracing::error!("TexCube_Save: Failed to save '{face_path}': {e}");
            }
        }
    }

    #[bind(meta = false)]
    pub fn get_data_bytes(
        &mut self,
        r: &mut Renderer,
        face: CubeFace,
        level: i32,
        tf: TexFormat,
        df: DataFormat,
    ) -> Bytes {
        Bytes::from_vec(self.get_data(r, face, level, tf, df))
    }

    pub fn get_format(&self) -> TexFormat {
        let this = self.shared.as_ref();
        this.desc.format
    }

    pub fn get_size(&self) -> i32 {
        let this = self.shared.as_ref();
        this.desc.size[0] as i32
    }

    #[bind(meta = false)]
    pub fn gen_mipmap(&mut self, r: &mut Renderer) {
        let this = self.shared.as_ref();
        r.generate_mips(this.handle.id());
    }

    #[bind(meta = false)]
    pub fn set_data_bytes(
        &mut self,
        r: &mut Renderer,
        data: &Bytes,
        face: CubeFace,
        level: i32,
        tf: TexFormat,
        df: DataFormat,
    ) {
        self.set_data(r, data.as_slice(), face, level, tf, df);
    }

    #[bind(name = "GenIRMap", meta = false)]
    pub fn gen_ir_map(&mut self, r: &mut Renderer, sample_count: i32) -> TexCube {
        const MAX_IR_MAP_SIZE: i32 = 256;

        let src_size = self.get_size().max(1);
        let mut src_mip = 0;
        let mut size = src_size;
        while size > MAX_IR_MAP_SIZE {
            size /= 2;
            src_mip += 1;
        }
        let pf = self.get_format();
        let sample_count = sample_count.max(1);

        // Ensure the source cubemap has a valid mip chain for both the level 0
        // copy and filtered importance sampling in `irmap.glsl`.
        self.gen_mipmap(r);

        // Level 0 is a straight copy of the matching mip level of this cube
        // (a blit per face); levels 1..N are convolved below.
        let result = TexCube::new_desc(r, size, pf, 0, 0);
        for face in CUBE_FACES {
            r.copy_texture(
                self.face_mip_view(face, src_mip),
                result.face_view(face),
                [size as u32, size as u32, 1],
            );
        }

        let shader =
            r.data.irmap_shader.take().unwrap_or_else(|| {
                Shader::load(r, "vertex/fullscreen_ndc", "fragment/compute/irmap")
            });
        let mut pipeline = PipelineDesc::for_shader(&shader);
        pipeline.vertex = VertexLayout::Fullscreen;
        let pipeline = r.get_pipeline(&pipeline);

        // Params { vec4 genLook; vec4 genUp; float angle; int samples; }
        let block_size = {
            let blocks = shader.blocks();
            let block = blocks
                .iter()
                .find(|b| b.name == "Params")
                .expect("irmap shader has no Params block");
            for (name, offset) in [
                ("genLook", 0),
                ("genUp", 16),
                ("angle", 32),
                ("samples", 36),
            ] {
                assert_eq!(
                    block.member(name).map(|m| m.offset),
                    Some(offset),
                    "irmap Params member {name}"
                );
            }
            block.size as usize
        };

        let look = [
            Vec3::X,
            Vec3::NEG_X,
            Vec3::Y,
            Vec3::NEG_Y,
            Vec3::Z,
            Vec3::NEG_Z,
        ];
        let up = [Vec3::Y, Vec3::Y, Vec3::NEG_Z, Vec3::Z, Vec3::Y, Vec3::Y];

        let mut levels = 0;
        let mut i = size;
        while i > 0 {
            levels += 1;
            i /= 2;
        }

        let src_size = src_size as u32;
        let mut level = 0;
        while size > 1 {
            size /= 2;
            level += 1;

            let roughness = level as f64 / (levels - 1).max(1) as f64;
            let alpha = roughness * roughness;
            let sample_buffer = ggx_sample_directions(sample_count as u32, alpha, src_size);
            let mut sample_tex = Tex2D::new(r, sample_count, 1, TexFormat::RGBA16F);
            sample_tex.set_data(r, &sample_buffer, PixelFormat::RGBA, DataFormat::Float);
            let angle = alpha as f32;

            for i in 0..CUBE_FACES.len() {
                let desc = RenderPassDesc::with_color(
                    "TexCube.genIRMap",
                    result.face_mip_view(CUBE_FACES[i], level),
                    LoadOp::DontCare,
                    [0.0; 4],
                );
                r.begin_pass_intern(&desc);
                r.pass_record("setPipeline", PassCmd::SetPipeline(pipeline));
                r.data
                    .encoder
                    .set_input(0, Some((self.view(), Samplers::LinearMipClamp.id())));
                r.data
                    .encoder
                    .set_input(1, Some((sample_tex.view(), Samplers::Point.id())));

                let mut block = vec![0u8; block_size];
                for (at, v) in [(0, look[i].extend(0.0)), (16, up[i].extend(0.0))] {
                    for (k, f) in v.to_array().iter().enumerate() {
                        block[at + k * 4..at + k * 4 + 4].copy_from_slice(&f.to_ne_bytes());
                    }
                }
                block[32..36].copy_from_slice(&angle.to_ne_bytes());
                block[36..40].copy_from_slice(&sample_count.to_ne_bytes());
                let ptr = r.pass_alloc(block_size as u32);
                #[allow(unsafe_code)]
                // SAFETY: `pass_alloc` returns `block_size` writable bytes.
                unsafe {
                    std::ptr::copy_nonoverlapping(block.as_ptr(), ptr, block_size);
                }
                r.pass_draw(PassCmd::DrawFullscreen);

                r.end_pass_intern();
            }
        }

        r.data.irmap_shader = Some(shader);

        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hammersley_is_deterministic_and_in_unit_square() {
        let count = 256;
        let a: Vec<(f64, f64)> = (0..count).map(|i| hammersley_2d(i, count)).collect();
        let b: Vec<(f64, f64)> = (0..count).map(|i| hammersley_2d(i, count)).collect();
        assert_eq!(a, b);
        for &(e1, e2) in &a {
            assert!((0.0..1.0).contains(&e1), "e1 out of range: {e1}");
            assert!((0.0..1.0).contains(&e2), "e2 out of range: {e2}");
        }
    }

    #[test]
    fn ggx_samples_are_deterministic_and_widen_with_alpha() {
        let narrow = ggx_sample_directions(256, 0.04, 2048);
        let narrow_repeat = ggx_sample_directions(256, 0.04, 2048);
        assert_eq!(narrow, narrow_repeat);

        let wide = ggx_sample_directions(256, 0.64, 2048);
        // Wider GGX lobes have smaller mean cos(pitch) = z and higher mean mip bias = w.
        let mean_cos_narrow: f32 = narrow.iter().map(|v| v.z).sum::<f32>() / narrow.len() as f32;
        let mean_cos_wide: f32 = wide.iter().map(|v| v.z).sum::<f32>() / wide.len() as f32;
        assert!(
            mean_cos_wide < mean_cos_narrow,
            "expected wider GGX lobe mean cos(pitch) ({mean_cos_wide}) < narrow ({mean_cos_narrow})"
        );
        let mean_mip_narrow: f32 = narrow.iter().map(|v| v.w).sum::<f32>() / narrow.len() as f32;
        let mean_mip_wide: f32 = wide.iter().map(|v| v.w).sum::<f32>() / wide.len() as f32;
        assert!(
            mean_mip_wide > mean_mip_narrow,
            "expected wider GGX lobe mean mip bias ({mean_mip_wide}) > narrow ({mean_mip_narrow})"
        );
        for v in wide.iter().chain(narrow.iter()) {
            let len = (v.x * v.x + v.y * v.y + v.z * v.z).sqrt();
            assert!((len - 1.0).abs() < 1e-5, "sample direction not unit: {len}");
            assert!(
                v.z > 0.0 && v.z <= 1.0,
                "cos(pitch) out of upper hemisphere: {}",
                v.z
            );
            assert!(v.w >= 0.0 && v.w.is_finite(), "invalid mip level: {}", v.w);
        }
    }
}
