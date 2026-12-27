use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};
use std::thread::JoinHandle;

use glam::IVec2;
use image::{
    DynamicImage, GenericImageView, ImageBuffer, ImageFormat, ImageReader, ImageResult, Rgba,
};
use tracing::warn;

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

/// The pictures being written by `Tex2D::save_async`.
static SAVES: Mutex<Vec<JoinHandle<()>>> = Mutex::new(Vec::new());

/// Writes RGBA8 texels as the format `path` ends with. The file has its name
/// only once it is whole.
fn write_image(width: u32, height: u32, texels: Vec<u8>, path: &Path) -> ImageResult<()> {
    let format = ImageFormat::from_path(path)?;
    let Some(picture) = ImageBuffer::<Rgba<u8>, _>::from_raw(width, height, texels) else {
        return Err(std::io::Error::other("fewer texels than the size asks for").into());
    };
    let mut part = path.as_os_str().to_owned();
    part.push(".part");
    let written = picture
        .save_with_format(&part, format)
        .and_then(|()| Ok(std::fs::rename(&part, path)?));
    if written.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    written
}

impl Tex2DShared {
    fn size(&self) -> IVec2 {
        IVec2::new(self.desc.size[0] as i32, self.desc.size[1] as i32)
    }
}

impl Tex2D {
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

    pub fn load(r: &mut Renderer, name: &str) -> Tex2D {
        let path = Resource::get_path(ResourceType::Tex2D, name);

        let reader = ImageReader::open(&path)
            .unwrap_or_else(|_| panic!("Failed to load image from '{path}', unable to open file"));
        let img = reader
            .decode()
            .unwrap_or_else(|_| panic!("Failed to load image from '{path}', decode failed"));
        let (width, height) = img.dimensions();

        // Textures are RGBA8: an RGB image gets an opaque alpha.
        let buffer = match img {
            DynamicImage::ImageRgba8(buf) => buf.into_raw(),
            DynamicImage::ImageRgb8(buf) => DynamicImage::ImageRgb8(buf).into_rgba8().into_raw(),
            _ => panic!("Failed to load image from '{path}', unsupported image format"),
        };

        Self::create(
            r,
            TexDesc::d2(width, height, TexFormat::RGBA8),
            Some(buffer),
        )
    }

    // This simply forwards calls from Lua to the Clone trait.
    #[bind(name = "Clone")]
    fn clone_impl(&self) -> Tex2D {
        self.clone()
    }

    pub fn screen_capture(r: &mut Renderer) -> Tex2D {
        // The open target's size, within the backbuffer's: in the frames
        // after the window is asked for a new size the target already has it
        // while the backbuffer is still the old size.
        let target: IVec2 = r.target_size();
        let backbuffer = r.backbuffer_size();
        let size = target.min(backbuffer).max(IVec2::ONE);
        if size != target {
            warn!(
                "screen capture: the target is {}x{} but the backbuffer is still {}x{}; capturing {}x{}",
                target.x, target.y, backbuffer.x, backbuffer.y, size.x, size.y
            );
        }

        let region = TexRegion::rect(0, 0, size.x as u32, size.y as u32);
        let raw = r.read_texture_sync(ReadSource::Backbuffer, region, TexFormat::RGBA8);
        let stride = (size.x * 4) as usize;
        if raw.len() < stride * size.y as usize {
            warn!(
                "screen capture: the readback returned {} of {} bytes; the image is left black",
                raw.len(),
                stride * size.y as usize
            );
        }

        // Flip vertically (framebuffer readback is bottom-up). Rows the read
        // did not return stay opaque black.
        let mut buf = [0u8, 0, 0, 255].repeat((size.x * size.y) as usize);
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

    pub fn save(&mut self, r: &mut Renderer, path: &str) {
        let size = self.shared.as_ref().size();
        let data: Vec<u8> = self.get_data(r, PixelFormat::RGBA, DataFormat::U8);

        if let Some(buffer) =
            ImageBuffer::<Rgba<u8>, _>::from_raw(size.x as u32, size.y as u32, data)
        {
            let _ = buffer.save(path);
        }
    }

    /// Like `save`, but only reads the texture here: a thread compresses and
    /// writes it. The file is there once `saves_running` no longer counts it,
    /// unless it could not be written.
    pub fn save_async(&mut self, r: &mut Renderer, path: &str) {
        let size = self.shared.as_ref().size();
        let texels: Vec<u8> = self.get_data(r, PixelFormat::RGBA, DataFormat::U8);
        let path = PathBuf::from(path);
        let writer = std::thread::Builder::new()
            .name("picture-writer".into())
            .spawn(move || {
                if let Err(err) = write_image(size.x as u32, size.y as u32, texels, &path) {
                    warn!("Cannot save the picture '{}': {err}", path.display());
                }
            });
        match writer {
            Ok(handle) => SAVES
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(handle),
            Err(err) => warn!("Cannot start a thread to save a picture: {err}"),
        }
    }

    /// How many pictures of `save_async` are still being written.
    pub fn saves_running() -> u32 {
        let mut saves = SAVES.lock().unwrap_or_else(PoisonError::into_inner);
        saves.retain(|save| !save.is_finished());
        saves.len() as u32
    }

    /// Waits until every picture of `save_async` is written.
    pub fn finish_saves() {
        let saves = std::mem::take(&mut *SAVES.lock().unwrap_or_else(PoisonError::into_inner));
        for save in saves {
            let _ = save.join();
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
    pub fn gen_mipmap(&mut self, r: &mut Renderer) {
        let this = self.shared.as_ref();
        r.generate_mips(this.handle.id());
    }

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

    pub fn set_data_bytes(
        &mut self,
        r: &mut Renderer,
        data: &Bytes,
        pf: PixelFormat,
        df: DataFormat,
    ) {
        self.set_data(r, data.as_slice(), pf, df);
    }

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
