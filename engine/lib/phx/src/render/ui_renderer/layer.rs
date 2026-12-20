use glam::Vec2;

use super::backdrop::UIRendererBackdrop;
use super::image::UIRendererImage;
use super::panel::UIRendererPanel;
use super::rect::UIRendererRect;
use super::shape::{UIRendererShape, UIShapeGeometry};
use super::text::UIRendererText;
use super::{
    UIRendererBackdropId, UIRendererImageId, UIRendererLayerId, UIRendererPanelId,
    UIRendererRectId, UIRendererShapeId, UIRendererTextId,
};
use crate::render::{ClipRect, Renderer, Samplers, Shape, Tex2D};

/// One thing a layer draws, in the order it was added: what is added later is
/// drawn over what came before (painter's order, as in the widget tree).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UIRendererItem {
    Backdrop(UIRendererBackdropId),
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
    /// The blurred scene behind the UI this frame, if there is one.
    pub backdrop: Option<&'a Tex2D>,
    pub backdrops: &'a [UIRendererBackdrop],
    pub layers: &'a [UIRendererLayer],
    pub images: &'a [UIRendererImage],
    pub panels: &'a [UIRendererPanel],
    pub rects: &'a [UIRendererRect],
    pub shapes: &'a [UIRendererShape],
    pub texts: &'a [UIRendererText],
}

/// Conservative axis-aligned bounding box for a layer's recorded content.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct LayerBounds {
    pub min: Vec2,
    pub max: Vec2,
    pub unbounded: bool,
}

impl Default for LayerBounds {
    fn default() -> Self {
        Self::EMPTY
    }
}

impl LayerBounds {
    pub const EMPTY: Self = Self {
        min: Vec2::splat(f32::INFINITY),
        max: Vec2::splat(f32::NEG_INFINITY),
        unbounded: false,
    };

    pub const UNBOUNDED: Self = Self {
        min: Vec2::splat(f32::NEG_INFINITY),
        max: Vec2::splat(f32::INFINITY),
        unbounded: true,
    };

    #[inline]
    pub fn is_empty(&self) -> bool {
        !self.unbounded && (self.min.x > self.max.x || self.min.y > self.max.y)
    }

    #[inline]
    pub fn mark_unbounded(&mut self) {
        self.unbounded = true;
    }

    #[inline]
    pub fn include_aabb(&mut self, min: Vec2, max: Vec2) {
        if self.unbounded {
            return;
        }
        if !min.is_finite() || !max.is_finite() {
            self.unbounded = true;
            return;
        }
        let lo = min.min(max);
        let hi = min.max(max);
        self.min = self.min.min(lo);
        self.max = self.max.max(hi);
    }

    #[inline]
    pub fn include_rect(&mut self, pos: Vec2, size: Vec2) {
        self.include_aabb(pos, pos + size);
    }

    #[inline]
    pub fn include_bounds(&mut self, other: LayerBounds) {
        if other.unbounded {
            self.unbounded = true;
        } else if !other.is_empty() {
            self.min = self.min.min(other.min);
            self.max = self.max.max(other.max);
        }
    }

    /// True if all recorded content lies strictly inside `[clip_min, clip_max]`.
    #[inline]
    pub fn is_strictly_inside(&self, clip_min: Vec2, clip_max: Vec2) -> bool {
        if self.unbounded {
            return false;
        }
        if self.is_empty() {
            return true;
        }
        self.min.x > clip_min.x
            && self.min.y > clip_min.y
            && self.max.x < clip_max.x
            && self.max.y < clip_max.y
    }

    /// Restrict these bounds to the clip rectangle `[clip_min, clip_max]` when
    /// propagating a clipped child layer's rendered extent to its parent.
    #[inline]
    pub fn clipped_to(&self, clip_min: Vec2, clip_max: Vec2) -> Self {
        if self.is_empty() {
            return Self::EMPTY;
        }
        if !clip_min.is_finite() || !clip_max.is_finite() {
            return Self::UNBOUNDED;
        }
        if clip_min.x >= clip_max.x || clip_min.y >= clip_max.y {
            return Self::EMPTY;
        }
        if self.unbounded {
            return Self {
                min: clip_min,
                max: clip_max,
                unbounded: false,
            };
        }
        let min = self.min.max(clip_min);
        let max = self.max.min(clip_max);
        if min.x > max.x || min.y > max.y {
            Self::EMPTY
        } else {
            Self {
                min,
                max,
                unbounded: false,
            }
        }
    }
}

/// Shadow/glow padding around a `UIRendererPanel` quad, in pixels.
pub(crate) const PANEL_PAD: f32 = 64.0;

#[derive(Default)]
pub struct UIRendererLayer {
    pub parent: Option<UIRendererLayerId>,
    /// What this layer draws, in drawing order.
    pub items: Vec<UIRendererItem>,

    pub pos: Vec2,
    pub size: Vec2,
    pub clip: bool,
    pub(crate) bounds: LayerBounds,
}

impl UIRendererLayer {
    /// The expanded clip rectangle `[pos.x - 1, pos.y - 1]..[pos.x + size.x + 1, pos.y + size.y + 1]`
    /// pushed by `draw` (extended by 1 px on each side to avoid border clipping).
    #[inline]
    pub(crate) fn expanded_clip_rect(&self) -> (Vec2, Vec2) {
        let min = Vec2::new(self.pos.x - 1.0, self.pos.y - 1.0);
        let max = Vec2::new(
            self.pos.x + self.size.x + 1.0,
            self.pos.y + self.size.y + 1.0,
        );
        (min, max)
    }

    pub fn draw(&self, r: &mut Renderer, all: &UIRendererItems<'_>) {
        self.draw_with_clip(r, all, None);
    }

    fn draw_with_clip(
        &self,
        r: &mut Renderer,
        all: &UIRendererItems<'_>,
        active_clip: Option<(Vec2, Vec2)>,
    ) {
        let (pushed, child_clip) = if self.clip {
            let (clip_min, clip_max) = self.expanded_clip_rect();
            let clip_finite = clip_min.is_finite() && clip_max.is_finite();
            let encloses_parent = clip_finite
                && clip_min.x <= clip_max.x
                && clip_min.y <= clip_max.y
                && active_clip.is_some_and(|(pmin, pmax)| {
                    clip_min.x <= pmin.x
                        && clip_min.y <= pmin.y
                        && clip_max.x >= pmax.x
                        && clip_max.y >= pmax.y
                });
            let skip_clip = self.bounds.is_empty()
                || (clip_finite && self.bounds.is_strictly_inside(clip_min, clip_max))
                || encloses_parent;

            if skip_clip {
                (false, active_clip)
            } else {
                // extend clip area by 1 pixel to avoid border overlapping
                ClipRect::push_combined(
                    r,
                    self.pos.x - 1.0,
                    self.pos.y - 1.0,
                    self.size.x + 2.0,
                    self.size.y + 2.0,
                );
                let combined = match active_clip {
                    Some((pmin, pmax)) => (clip_min.max(pmin), clip_max.min(pmax)),
                    None => (clip_min, clip_max),
                };
                (true, Some(combined))
            }
        } else {
            (false, active_clip)
        };

        for item in &self.items {
            match *item {
                UIRendererItem::Backdrop(id) => {
                    Self::draw_backdrop(r, &all.backdrops[*id], all.backdrop)
                }
                UIRendererItem::Image(id) => Self::draw_image(r, &all.images[*id]),
                UIRendererItem::Panel(id) => Self::draw_panel(r, &all.panels[*id]),
                UIRendererItem::Rect(id) => Self::draw_rect(r, &all.rects[*id]),
                UIRendererItem::Shape(id) => Self::draw_shape(r, &all.shapes[*id]),
                UIRendererItem::Text(id) => Self::draw_text(r, &all.texts[*id]),
                UIRendererItem::Layer(id) => all.layers[*id].draw_with_clip(r, all, child_clip),
            }
        }

        if pushed {
            ClipRect::pop(r);
        }
    }

    fn draw_panel(r: &mut Renderer, panel: &UIRendererPanel) {
        let pad: f32 = PANEL_PAD;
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

    fn draw_backdrop(r: &mut Renderer, item: &UIRendererBackdrop, backdrop: Option<&Tex2D>) {
        let vp = r.target_size();
        // No blurred scene (no scene drawn this frame): the flat colour.
        let backdrop = backdrop
            .filter(|_| item.frost > 0.0)
            .map(|tex| (tex.view(), Samplers::LinearClamp.id()));
        r.imm_backdrop(
            backdrop,
            [item.pos.x, item.pos.y, item.size.x, item.size.y],
            [vp.x as f32, vp.y as f32],
            &item.color,
            item.frost,
            [item.fade_side.code(), item.fade_solid, item.fade_len],
        );
    }

    fn draw_image(r: &mut Renderer, image: &UIRendererImage) {
        // Sample smoothly when explicitly requested (`Gui:setImageSmooth(true)`)
        // or when the texture carries a mip chain (e.g. logos loaded via
        // `Cache.Texture(name, true)`). Otherwise keep pixel-exact point sampling.
        let sampler = if image.smooth || image.image.has_mips() {
            Samplers::LinearMipClamp
        } else {
            Samplers::Point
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

    fn draw_rect(r: &mut Renderer, rect: &UIRendererRect) {
        if let Some(s) = rect.outline {
            let (x, y, w, h) = (rect.pos.x, rect.pos.y, rect.size.x, rect.size.y);
            r.imm_rect(x, y, w, s, &rect.color);
            r.imm_rect(x, y + h - s, w, s, &rect.color);
            r.imm_rect(x, y + s, s, h - 2.0 * s, &rect.color);
            r.imm_rect(x + w - s, y + s, s, h - 2.0 * s, &rect.color);
        } else {
            r.imm_rect(
                rect.pos.x,
                rect.pos.y,
                rect.size.x,
                rect.size.y,
                &rect.color,
            );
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
        let font = &text.font;
        let (x, y) = (text.pos.x, text.pos.y);
        match &text.outline {
            Some(o) => font.draw_with_outline(r, &text.text, x, y, &text.color, o),
            None => font.draw(r, &text.text, x, y, &text.color),
        }
    }
}
