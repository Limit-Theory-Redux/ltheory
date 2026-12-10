use glam::{Mat3, Mat4, Vec2, Vec4};

use super::image::UIRendererImage;
use super::panel::UIRendererPanel;
use super::rect::UIRendererRect;
use super::shape::{UIRendererShape, UIShapeGeometry};
use super::text::UIRendererText;
use super::{
    UIRendererImageId, UIRendererLayerId, UIRendererPanelId, UIRendererRectId, UIRendererShapeId,
    UIRendererTextId,
};
use crate::render::{ClipRect, Renderer, Samplers, Shape};
use crate::ui::hmgui::homography_mat4;

/// Pixels a smooth-edged rect's quad reaches past it (`Shape::SolidSmooth`):
/// room for its soft edge where a tilt shrinks it.
const SMOOTH_PAD: f32 = 2.0;

/// One thing a layer draws, in the order it was added: what is added later is
/// drawn over what came before (painter's order, as in the widget tree).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UIRendererItem {
    Image(UIRendererImageId),
    Panel(UIRendererPanelId),
    Rect(UIRendererRectId),
    Shape(UIRendererShapeId),
    Text(UIRendererTextId),
    /// A nested layer (a container's children), drawn at this point.
    Layer(UIRendererLayerId),
}

/// The items of all layers, which the layers refer to by id.
pub struct UIRendererItems<'a> {
    pub layers: &'a [UIRendererLayer],
    pub images: &'a [UIRendererImage],
    pub panels: &'a [UIRendererPanel],
    pub rects: &'a [UIRendererRect],
    pub shapes: &'a [UIRendererShape],
    pub texts: &'a [UIRendererText],
}

#[derive(Default)]
pub struct UIRendererLayer {
    pub parent: Option<UIRendererLayerId>,
    /// What this layer draws, in drawing order.
    pub items: Vec<UIRendererItem>,

    pub pos: Vec2,
    pub size: Vec2,
    pub clip: bool,
    /// Drawn through this homography (`begin_transform`), on top of the
    /// transforms around it.
    pub transform: Option<Mat3>,
}

/// The upright screen rect round the rect at `pos`, `size` drawn through UI
/// transform `m` (a homography, see `homography_mat4`); `None` when a corner
/// is behind the eye.
fn shown_bounds(m: Mat4, pos: Vec2, size: Vec2) -> Option<(Vec2, Vec2)> {
    let mut lo = Vec2::splat(f32::INFINITY);
    let mut hi = Vec2::splat(f32::NEG_INFINITY);
    for c in [
        pos,
        pos + Vec2::new(size.x, 0.0),
        pos + size,
        pos + Vec2::new(0.0, size.y),
    ] {
        let p = m * Vec4::new(c.x, c.y, 0.0, 1.0);
        // A NaN `w` (a broken transform) counts as behind the eye too.
        if p.w.is_nan() || p.w <= f32::EPSILON {
            return None;
        }
        let q = Vec2::new(p.x / p.w, p.y / p.w);
        lo = lo.min(q);
        hi = hi.max(q);
    }
    Some((lo, hi - lo))
}

impl UIRendererLayer {
    /// Draw the layer's items in order. `transformed`: a layer around it is
    /// drawn through a transform. A clip rect is upright on screen, so there a
    /// clipping layer clips to the upright rect round where it shows: what it
    /// holds can spill past its turned edges, but no further.
    pub fn draw(&self, r: &mut Renderer, all: &UIRendererItems<'_>, transformed: bool) {
        let outer = self.transform.map(|h| {
            let outer = r.ui_transform();
            r.set_ui_transform(outer * homography_mat4(h));
            outer
        });
        let transformed = transformed || outer.is_some();
        // extend clip area by 1 pixel to avoid border overlapping
        let (pos, size) = (self.pos - 1.0, self.size + 2.0);
        let clip = match (self.clip, transformed) {
            (false, _) => None,
            (true, false) => Some((pos, size)),
            (true, true) => shown_bounds(r.ui_transform(), pos, size),
        };

        if let Some((pos, size)) = clip {
            ClipRect::push_combined(r, pos.x, pos.y, size.x, size.y);
        }

        for item in &self.items {
            match *item {
                UIRendererItem::Image(id) => Self::draw_image(r, &all.images[*id]),
                UIRendererItem::Panel(id) => Self::draw_panel(r, &all.panels[*id]),
                UIRendererItem::Rect(id) => Self::draw_rect(r, &all.rects[*id], transformed),
                UIRendererItem::Shape(id) => Self::draw_shape(r, &all.shapes[*id]),
                UIRendererItem::Text(id) => Self::draw_text(r, &all.texts[*id]),
                UIRendererItem::Layer(id) => all.layers[*id].draw(r, all, transformed),
            }
        }

        if clip.is_some() {
            ClipRect::pop(r);
        }
        if let Some(outer) = outer {
            r.set_ui_transform(outer);
        }
    }

    fn draw_panel(r: &mut Renderer, panel: &UIRendererPanel) {
        let pad: f32 = 64.0;
        let x = panel.pos.x - pad;
        let y = panel.pos.y - pad;
        let sx = panel.size.x + 2.0 * pad;
        let sy = panel.size.y + 2.0 * pad;

        r.imm_shape(
            Shape::Panel,
            x,
            y,
            sx,
            sy,
            &panel.color,
            [panel.inner_alpha, panel.bevel, 0.0, 0.0],
        );
    }

    fn draw_image(r: &mut Renderer, image: &UIRendererImage) {
        // Images keep the nearest texel by default (pixel-exact at their own
        // size, like `Tex2D::load`'s textures always were); smooth ones are
        // drawn at other sizes, where nearest texels shimmer and alias.
        let sampler = if image.smooth {
            Samplers::LinearMipClamp
        } else {
            r.ui_sampler(Samplers::Point)
        };
        r.imm_textured(
            Shape::Image,
            image.image.view(),
            sampler.id(),
            [image.pos.x, image.pos.y, image.size.x, image.size.y],
            [0.0, 0.0, 1.0, 1.0],
            &image.color,
        );
    }

    fn draw_rect(r: &mut Renderer, rect: &UIRendererRect, transformed: bool) {
        let (x, y, w, h) = (rect.pos.x, rect.pos.y, rect.size.x, rect.size.y);
        let mut fill = |x: f32, y: f32, w: f32, h: f32| {
            if transformed {
                // Smooth edges: filled by whole pixels, a slanted thin rect breaks up
                let (p, color) = (SMOOTH_PAD, &rect.color);
                let (qw, qh) = (w + 2.0 * p, h + 2.0 * p);
                r.imm_shape(
                    Shape::SolidSmooth,
                    x - p,
                    y - p,
                    qw,
                    qh,
                    color,
                    [x, y, w, h],
                );
            } else {
                r.imm_rect(x, y, w, h, &rect.color);
            }
        };
        if let Some(s) = rect.outline {
            fill(x, y, w, s);
            fill(x, y + h - s, w, s);
            let side = (h - 2.0 * s).max(0.0);
            fill(x, y + s, s, side);
            fill(x + w - s, y + s, s, side);
        } else {
            fill(x, y, w, h);
        }
    }

    fn draw_shape(r: &mut Renderer, shape: &UIRendererShape) {
        match shape.geometry {
            UIShapeGeometry::Quad {
                pos,
                size,
                params,
                fade,
            } => r.imm_shape_faded(
                shape.shape,
                pos.x,
                pos.y,
                size.x,
                size.y,
                &shape.color,
                params,
                fade,
            ),
            UIShapeGeometry::Triangle { points, pad } => {
                r.imm_tri_shape(shape.shape, points.map(|p| p.to_array()), &shape.color, pad)
            }
            UIShapeGeometry::Stroke { stroke, look } => r.imm_stroke(&stroke, &shape.color, &look),
        }
    }

    fn draw_text(r: &mut Renderer, text: &UIRendererText) {
        #[allow(unsafe_code)] // TODO: remove
        let font = unsafe { &*text.font };
        let (x, y) = (text.pos.x, text.pos.y);
        match &text.outline {
            Some(o) => font.draw_with_outline(r, &text.text, x, y, &text.color, o),
            None => font.draw(r, &text.text, x, y, &text.color),
        }
    }
}

#[cfg(test)]
mod tests {
    use glam::{Mat4, Vec2};

    use super::shown_bounds;
    use crate::ui::hmgui::{HmGuiTransform, homography_mat4};

    #[test]
    fn shown_bounds_hold_a_turned_rect() {
        let (pos, size) = (Vec2::new(10.0, 20.0), Vec2::new(40.0, 20.0));
        assert_eq!(shown_bounds(Mat4::IDENTITY, pos, size), Some((pos, size)));

        let turn = HmGuiTransform {
            rotation: 90.0,
            ..Default::default()
        };
        let m = homography_mat4(turn.matrix(pos + size / 2.0));
        let (p, s) = shown_bounds(m, pos, size).expect("in front of the eye");
        assert!((p - Vec2::new(20.0, 10.0)).length() < 1e-3, "{p}");
        assert!((s - Vec2::new(20.0, 40.0)).length() < 1e-3, "{s}");
    }
}
