use glam::Vec2;

use crate::render::{Color, Tex2D, UIRenderer};

#[derive(Default, Clone, Copy, PartialEq)]
pub enum HmGuiImageLayout {
    #[default]
    Fit,
    Center,
    TopLeft,
}

#[derive(Clone)]
pub struct HmGuiImage {
    pub image: Tex2D,
    pub layout: HmGuiImageLayout,
    /// Multiplies every texel (`HmGui::set_image_color`).
    pub color: Color,
    /// Sampled smoothly (`HmGui::set_image_smooth`).
    pub smooth: bool,
}

impl HmGuiImage {
    pub fn new(image: Tex2D, layout: HmGuiImageLayout) -> Self {
        Self {
            image,
            layout,
            color: Color::WHITE,
            smooth: false,
        }
    }

    /// Draw with `self.color` tinted by widget `opacity` (`Gui:setOpacity`).
    pub fn draw(&self, renderer: &mut UIRenderer, mut pos: Vec2, size: Vec2, opacity: f32) {
        let image = self.image.clone();
        let tint = Color::new(
            self.color.r,
            self.color.g,
            self.color.b,
            (self.color.a * opacity.clamp(0.0, 1.0)).clamp(0.0, 1.0),
        );

        if self.layout == HmGuiImageLayout::Fit {
            renderer.image(image, pos, size, tint, self.smooth);
        } else {
            let tex_size = image.get_size().as_vec2();

            renderer.begin_layer(pos, size, true);

            if self.layout == HmGuiImageLayout::Center {
                pos += (size - tex_size) / 2.0;
            }

            renderer.image(image, pos, tex_size, tint, self.smooth);

            renderer.end_layer();
        }
    }

    // For testing.
    #[allow(dead_code)]
    pub(crate) fn dump(&self, ident: usize) {
        let ident_str = crate::ui::hmgui::IDENT.repeat(ident).to_string();

        println!("{ident_str}- image: {:?}", self.image);
    }
}
