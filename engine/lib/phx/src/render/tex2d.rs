use glam::IVec2;
use image::{DynamicImage, GenericImageView, ImageBuffer, ImageReader, Rgba};

use super::{DataFormat, PixelFormat, TexFormat};
use crate::render::{
    LoadOp, ReadSource, RenderPassDesc, Renderer, ResourceHandle, ResourceId, TexDesc, TexRegion,
    TexUsages, TexView, ViewDim, convert_slice, read_layout,
};
use crate::rf::Rf;
use crate::system::{Bytes, Resource, ResourceType};

#[derive(Clone, Debug)]
pub struct Tex2D {
    shared: Rf<Tex2DShared>,
}

#[derive(Debug)]
pub struct Tex2DShared {
    handle: ResourceHandle,
    pub desc: TexDesc,
}

impl Tex2DShared {
    fn size(&self) -> IVec2 {
        IVec2::new(self.desc.size[0] as i32, self.desc.size[1] as i32)
    }
}

impl Tex2D {
    /// Whether the texture has a mip chain (`genMipmap`): the UI draws such
    /// an image smoothly filtered, and one without it pixel for pixel.
    pub(crate) fn has_mips(&self) -> bool {
        self.shared.as_ref().desc.mips > 1
    }

    pub fn resource_id(&self) -> ResourceId {
        self.shared.as_ref().handle.id()
    }

    /// A texture of `desc`, optionally with level 0 in the texture's own
    /// format (tightly packed rows).
    pub fn create(r: &mut Renderer, desc: TexDesc, bytes: Option<Vec<u8>>) -> Tex2D {
        let handle = r.create_resource();
        r.create_texture(handle.id(), &desc, bytes);

        Tex2D {
            shared: Rf::new(Tex2DShared { handle, desc }),
        }
    }

    pub fn get_data<T: Clone + Default>(
        &self,
        r: &mut Renderer,
        pf: PixelFormat,
        df: DataFormat,
    ) -> Vec<T> {
        let this = self.shared.as_ref();
        let region = TexRegion::level(&this.desc, 0);
        read_layout(r, this.handle.id(), region, pf, df)
    }

    /// A texture of `format` created with `bytes` (tightly packed rows in the
    /// texture's own format).
    pub fn new_with_bytes(
        r: &mut Renderer,
        sx: i32,
        sy: i32,
        format: TexFormat,
        bytes: Vec<u8>,
    ) -> Tex2D {
        Self::create(r, TexDesc::d2(sx as u32, sy as u32, format), Some(bytes))
    }

    /// Replace a rectangle of the texture with texels in its own format
    /// (tightly packed rows).
    pub fn update_rect_bytes(
        &self,
        r: &mut Renderer,
        x: i32,
        y: i32,
        width: i32,
        height: i32,
        bytes: Vec<u8>,
    ) {
        let this = self.shared.as_ref();
        debug_assert_eq!(
            bytes.len(),
            (width * height * TexFormat::get_size(this.desc.format)) as usize
        );
        r.update_texture(
            this.handle.id(),
            TexRegion::rect(x as u32, y as u32, width as u32, height as u32),
            bytes,
        );
    }

    pub fn set_data<T>(&mut self, r: &mut Renderer, data: &[T], pf: PixelFormat, df: DataFormat) {
        let this = self.shared.as_ref();
        let bytes = convert_slice(data, pf, df, this.desc.format);
        r.update_texture(this.handle.id(), TexRegion::level(&this.desc, 0), bytes);
    }
    fn load_with_srgb(r: &mut Renderer, name: &str, srgb: bool) -> Tex2D {
        let path = Resource::get_path(ResourceType::Tex2D, name);

        let reader = ImageReader::open(&path)
            .unwrap_or_else(|_| panic!("Failed to load image from '{path}', unable to open file"));
        let img = reader
            .decode()
            .unwrap_or_else(|_| panic!("Failed to load image from '{path}', decode failed"));
        let (width, height) = img.dimensions();

        let color_format = if srgb {
            TexFormat::RGBA8Srgb
        } else {
            TexFormat::RGBA8
        };

        // Single-channel grayscale images upload as R8 (1 byte/texel) on the
        // linear path; RGB images get an opaque alpha channel.
        let (format, buffer) = match img {
            DynamicImage::ImageLuma8(buf) if !srgb => (TexFormat::R8, buf.into_raw()),
            DynamicImage::ImageLuma8(buf) => (
                color_format,
                DynamicImage::ImageLuma8(buf).into_rgba8().into_raw(),
            ),
            DynamicImage::ImageRgba8(buf) => (color_format, buf.into_raw()),
            DynamicImage::ImageRgb8(buf) => (
                color_format,
                DynamicImage::ImageRgb8(buf).into_rgba8().into_raw(),
            ),
            _ => panic!("Failed to load image from '{path}', unsupported image format"),
        };

        Self::create(r, TexDesc::d2(width, height, format), Some(buffer))
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Tex2D {
    #[bind(name = "Create")]
    pub fn new(r: &mut Renderer, sx: i32, sy: i32, format: TexFormat) -> Tex2D {
        Self::create(r, TexDesc::d2(sx as u32, sy as u32, format), None)
    }

    /// A texture with `mips` levels (0 = the full chain) and the `TexUsage`
    /// bits in `usage` (0 = the default for the kind).
    #[bind(name = "CreateDesc")]
    pub fn new_desc(
        r: &mut Renderer,
        sx: i32,
        sy: i32,
        format: TexFormat,
        mips: i32,
        usage: u32,
    ) -> Tex2D {
        let mut desc = TexDesc::d2(sx as u32, sy as u32, format).with_mips(mips.max(0) as u32);
        if usage != 0 {
            desc = desc.with_usage(TexUsages(usage));
        }
        Self::create(r, desc, None)
    }

    #[bind(meta = false)]
    pub fn load(r: &mut Renderer, name: &str) -> Tex2D {
        Self::load_with_srgb(r, name, false)
    }

    #[bind(meta = false)]
    pub fn load_srgb(r: &mut Renderer, name: &str) -> Tex2D {
        Self::load_with_srgb(r, name, true)
    }

    // This simply forwards calls from Lua to the Clone trait.
    #[bind(name = "Clone")]
    fn clone_impl(&self) -> Tex2D {
        self.clone()
    }

    #[bind(meta = false)]
    pub fn screen_capture(r: &mut Renderer) -> Tex2D {
        let target = r.target_size();
        let backbuffer = r.backbuffer_size();
        let size = target.min(backbuffer).max(IVec2::ONE);

        let region = TexRegion::rect(0, 0, size.x as u32, size.y as u32);
        let raw = r.read_texture_sync(ReadSource::Backbuffer, region, TexFormat::RGBA8);

        // Flip vertically (framebuffer readback is bottom-up). Pre-fill with
        // opaque black so a short or empty readback (headless, resize race)
        // still produces a valid RGBA8 buffer of `size`.
        let stride = (size.x * 4) as usize;
        let mut buf = vec![0u8; stride * size.y as usize];
        for px in buf.as_chunks_mut::<4>().0 {
            px[3] = 255;
        }
        for y in 0..size.y as usize {
            if let (Some(src), Some(dst_y)) = (
                raw.get(y * stride..(y + 1) * stride),
                (size.y as usize).checked_sub(1 + y),
            ) {
                buf[dst_y * stride..(dst_y + 1) * stride].copy_from_slice(src);
            }
        }

        Self::create(
            r,
            TexDesc::d2(size.x as u32, size.y as u32, TexFormat::RGBA8),
            Some(buf),
        )
    }

    #[bind(meta = false)]
    pub fn save(&mut self, r: &mut Renderer, path: &str) {
        let size = self.shared.as_ref().size();
        let data: Vec<u8> = self.get_data(r, PixelFormat::RGBA, DataFormat::U8);

        if let Some(buffer) =
            ImageBuffer::<Rgba<u8>, _>::from_raw(size.x as u32, size.y as u32, data)
            && let Err(e) = buffer.save(path)
        {
            tracing::error!("Tex2D_Save: Failed to save '{path}': {e}");
        }
    }

    /// View of the whole texture: mip level 0 as a render attachment, every
    /// level when sampled (`TexView:mips` narrows it).
    pub fn view(&self) -> TexView {
        let size = self.get_size_level(0);
        TexView::full(self.resource_id(), ViewDim::D2, [size.x, size.y])
    }

    /// View of one mip level, usable as a render attachment.
    pub fn mip_view(&self, level: i32) -> TexView {
        let size = self.get_size_level(level);
        TexView::new(self.resource_id(), ViewDim::D2, level, [size.x, size.y])
    }

    #[bind(meta = false)]
    pub fn clear(&mut self, r: &mut Renderer, red: f32, green: f32, blue: f32, alpha: f32) {
        let desc = RenderPassDesc::with_color(
            "Tex2D.clear",
            self.view(),
            LoadOp::Clear,
            [red, green, blue, alpha],
        );
        r.begin_pass_intern(&desc);
        r.end_pass_intern();
    }

    /// A new texture with the same description and contents (every mip
    /// level), copied on the GPU.
    #[bind(meta = false)]
    pub fn deep_clone(&mut self, r: &mut Renderer) -> Tex2D {
        let desc = self.shared.as_ref().desc;
        let result = Self::create(r, desc, None);
        for level in 0..desc.mips as i32 {
            let size = self.get_size_level(level);
            r.copy_texture(
                self.mip_view(level),
                result.mip_view(level),
                [size.x as u32, size.y as u32, 1],
            );
        }
        result
    }

    /// Fill the mip levels below 0 from level 0.
    #[bind(meta = false)]
    pub fn gen_mipmap(&mut self, r: &mut Renderer) {
        let mut this = self.shared.as_mut();
        let max_dim = this.desc.size[0].max(this.desc.size[1]).max(1);
        this.desc.mips = max_dim.ilog2() + 1;
        r.generate_mips(this.handle.id());
    }

    #[bind(meta = false)]
    pub fn get_data_bytes(&self, r: &mut Renderer, pf: PixelFormat, df: DataFormat) -> Bytes {
        Bytes::from_vec(self.get_data(r, pf, df))
    }

    pub fn get_format(&self) -> TexFormat {
        let this = self.shared.as_ref();
        this.desc.format
    }

    pub fn get_size(&self) -> IVec2 {
        let this = self.shared.as_ref();
        this.size()
    }

    /// Size of mip `level`: each side halves per level and stops at 1.
    pub fn get_size_level(&self, level: i32) -> IVec2 {
        let [x, y, _] = self
            .shared
            .as_ref()
            .desc
            .level_size(level.clamp(0, 31) as u32);
        IVec2::new(x as i32, y as i32)
    }

    #[bind(meta = false)]
    pub fn set_data_bytes(
        &mut self,
        r: &mut Renderer,
        data: &Bytes,
        pf: PixelFormat,
        df: DataFormat,
    ) {
        self.set_data(r, data.as_slice(), pf, df);
    }

    #[bind(meta = false)]
    pub fn set_texel(
        &mut self,
        r: &mut Renderer,
        x: i32,
        y: i32,
        red: f32,
        green: f32,
        blue: f32,
        alpha: f32,
    ) {
        let this = self.shared.as_ref();
        r.set_texel_2d_by_resource(this.handle.id(), x, y, [red, green, blue, alpha]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn load_decodes_grayscale_as_r8_and_load_srgb_uses_rgba8_srgb() {
        let mut r = Renderer::without_gpu();

        let dir = std::env::temp_dir().join(format!("phx_tex2d_load_test_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();

        let gray_path = dir.join("gray.png");
        let gray_img = image::GrayImage::from_raw(2, 2, vec![10, 20, 30, 40]).unwrap();
        gray_img.save(&gray_path).unwrap();

        let rgb_path = dir.join("rgb.png");
        let rgb_img =
            image::RgbImage::from_raw(2, 2, vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]).unwrap();
        rgb_img.save(&rgb_path).unwrap();

        let gray_tex = Tex2D::load(&mut r, gray_path.to_str().unwrap());
        assert_eq!(gray_tex.get_format(), TexFormat::R8);
        assert_eq!(gray_tex.get_size(), IVec2::new(2, 2));

        let rgb_linear = Tex2D::load(&mut r, rgb_path.to_str().unwrap());
        assert_eq!(rgb_linear.get_format(), TexFormat::RGBA8);
        assert_eq!(rgb_linear.get_size(), IVec2::new(2, 2));

        let rgb_srgb = Tex2D::load_srgb(&mut r, rgb_path.to_str().unwrap());
        assert_eq!(rgb_srgb.get_format(), TexFormat::RGBA8Srgb);
        assert_eq!(rgb_srgb.get_size(), IVec2::new(2, 2));

        let gray_srgb = Tex2D::load_srgb(&mut r, gray_path.to_str().unwrap());
        assert_eq!(gray_srgb.get_format(), TexFormat::RGBA8Srgb);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
