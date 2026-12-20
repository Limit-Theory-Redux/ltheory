use swash::GlyphId;
use swash::scale::image::Content;
use swash::scale::{Render, Scaler, Source, StrikeWith};
use swash::zeno::{Format, Vector};

use crate::render::Color;

pub(super) fn render_glyph(
    buffer: &mut [Color],
    scaler: &mut Scaler,
    color: &Color,
    glyph_id: GlyphId,
    glyph_x: f32,
    glyph_y: f32,
    image_width: u32,
) {
    // Compute the fractional offset
    // You'll likely want to quantize this in a real renderer
    // TODO: swash for some reason shifts horizontal offset by 1 pixel to the left so we have to correct it here
    let offset = Vector::new(glyph_x.fract() + 1.0, glyph_y.fract());

    // Render the image
    let Some(glyph_image) = Render::new(
        // Select our source order
        &[
            Source::ColorOutline(0),
            Source::ColorBitmap(StrikeWith::BestFit),
            Source::Outline,
        ],
    )
    // Select the simple alpha (non-subpixel) format
    .format(Format::Alpha)
    // Apply the fractional offset
    .offset(offset)
    // Render the image
    .render(scaler, glyph_id) else {
        return;
    };

    let glyph_width = glyph_image.placement.width;
    let glyph_height = glyph_image.placement.height;
    let glyph_x = glyph_x.floor() as i32 + glyph_image.placement.left;
    let glyph_y = glyph_y.floor() as i32 - glyph_image.placement.top;

    match glyph_image.content {
        Content::Mask => {
            let mut i = 0;
            for pixel_y in 0..glyph_height {
                let y = glyph_y + pixel_y as i32;
                for pixel_x in 0..glyph_width {
                    let alpha_u8 = glyph_image.data[i];
                    i += 1;
                    if alpha_u8 > 0 && y >= 0 {
                        let x = glyph_x + pixel_x as i32;
                        if x >= 0 && (x as u32) < image_width {
                            let idx = (y as usize) * (image_width as usize) + (x as usize);
                            if let Some(dst) = buffer.get_mut(idx) {
                                let alpha = color_u8_to_f32(alpha_u8);
                                let color = color.with_alpha(alpha);
                                dst.paint_over(&color);
                            }
                        }
                    }
                }
            }
        }
        Content::SubpixelMask => {
            // Not supported (the glyphs are rendered as alpha masks): the
            // glyph is left out rather than panicking across the FFI boundary
            // (this was an `unimplemented!()`).
            tracing::warn!("Text rendering: subpixel mask glyphs are not supported, glyph skipped");
        }
        Content::Color => {
            let row_size = glyph_width as usize * 4;
            for (pixel_y, row) in glyph_image.data.chunks_exact(row_size).enumerate() {
                let y = glyph_y + pixel_y as i32;
                if y < 0 {
                    continue;
                }
                for (pixel_x, pixel) in row.as_chunks::<4>().0.iter().enumerate() {
                    if pixel[3] > 0 {
                        let x = glyph_x + pixel_x as i32;
                        if x >= 0 && (x as u32) < image_width {
                            let idx = (y as usize) * (image_width as usize) + (x as usize);
                            if let Some(dst) = buffer.get_mut(idx) {
                                let color = Color::new(
                                    color_u8_to_f32(pixel[0]),
                                    color_u8_to_f32(pixel[1]),
                                    color_u8_to_f32(pixel[2]),
                                    color_u8_to_f32(pixel[3]),
                                );
                                dst.paint_over(&color);
                            }
                        }
                    }
                }
            }
        }
    };
}

#[inline]
fn color_u8_to_f32(v: u8) -> f32 {
    v as f32 / 255.0
}
