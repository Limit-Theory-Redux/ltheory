use glam::Vec2;

use super::UIRendererLayerId;
use super::backdrop::{UIFadeSide, UIRendererBackdrop};
use super::image::UIRendererImage;
use super::layer::{PANEL_PAD, UIRendererItem, UIRendererItems, UIRendererLayer};
use super::panel::UIRendererPanel;
use super::rect::UIRendererRect;
use super::shape::{UIRendererShape, UIShapeGeometry};
use super::text::UIRendererText;
use crate::render::{
    Color, Font, Renderer, Shape, Tex2D, TextBounds, TextOutline, stroke_look_reach,
};

/// Collects what the UI draws in a frame and draws it in the order it was
/// added: each layer draws its items in that order, and a nested layer is
/// drawn where it began. So what comes later in the widget tree is on top.
pub struct UIRenderer {
    current_layer_id: Option<UIRendererLayerId>,

    /// The blurred scene the backdrops show (`set_backdrop`), for one frame.
    backdrop: Option<Tex2D>,

    /// How opaque what is added now is (0..1): a widget's `fade` and all its
    /// parents' multiplied. Every colour added is scaled by it.
    alpha: f32,

    layers: Vec<UIRendererLayer>,
    layer_items_pool: Vec<Vec<UIRendererItem>>,
    backdrops: Vec<UIRendererBackdrop>,
    images: Vec<UIRendererImage>,
    panels: Vec<UIRendererPanel>,
    rects: Vec<UIRendererRect>,
    shapes: Vec<UIRendererShape>,
    texts: Vec<UIRendererText>,
    text_pool: Vec<String>,
}

impl UIRenderer {
    pub fn new(_r: &mut Renderer) -> UIRenderer {
        UIRenderer {
            current_layer_id: None,
            backdrop: None,
            alpha: 1.0,
            layers: Vec::new(),
            layer_items_pool: Vec::new(),
            backdrops: Vec::new(),
            images: Vec::new(),
            panels: Vec::new(),
            rects: Vec::new(),
            shapes: Vec::new(),
            texts: Vec::new(),
            text_pool: Vec::new(),
        }
    }

    pub fn begin(&mut self, r: &Renderer) {
        self.current_layer_id = None;
        self.alpha = 1.0;

        self.layer_items_pool.reserve(self.layers.len());
        for mut layer in self.layers.drain(..).rev() {
            layer.items.clear();
            self.layer_items_pool.push(layer.items);
        }
        self.backdrops.clear();
        self.images.clear();
        self.panels.clear();
        self.rects.clear();
        self.shapes.clear();
        self.text_pool.reserve(self.texts.len());
        for mut text in self.texts.drain(..).rev() {
            text.text.clear();
            self.text_pool.push(text.text);
        }

        let vp = r.target_size();

        self.begin_layer(Vec2::ZERO, Vec2::new(vp.x as f32, vp.y as f32), true);
    }

    pub fn end(&mut self) {
        self.end_layer();
    }

    pub fn draw(&mut self, r: &mut Renderer) {
        let Some(root) = self.layers.first() else {
            unreachable!("No layers defined");
        };

        let all = UIRendererItems {
            backdrop: self.backdrop.as_ref(),
            backdrops: &self.backdrops,
            layers: &self.layers,
            images: &self.images,
            panels: &self.panels,
            rects: &self.rects,
            shapes: &self.shapes,
            texts: &self.texts,
        };

        root.draw(r, &all);

        // Good for one frame: a frame that draws no scene has none.
        self.backdrop = None;
    }

    /// How opaque what is added now is (`alpha`).
    pub fn alpha(&self) -> f32 {
        self.alpha
    }

    /// Set how opaque what is added from now on is (0..1); a widget sets
    /// its own fade times its parents' and puts the old value back after.
    pub fn set_alpha(&mut self, alpha: f32) {
        self.alpha = alpha.clamp(0.0, 1.0);
    }

    /// `color` as opaque as `alpha` lets it be.
    fn faded(&self, mut color: Color) -> Color {
        color.a *= self.alpha;
        color
    }

    /// The blurred scene behind the UI for the next `draw`.
    pub fn set_backdrop(&mut self, backdrop: Option<Tex2D>) {
        self.backdrop = backdrop;
    }

    /// A background over the blurred scene (`frost` of it, 0..1), fading out
    /// from `fade_side` after `fade_solid` pixels over `fade_len` pixels.
    #[allow(clippy::too_many_arguments)]
    pub fn backdrop(
        &mut self,
        pos: Vec2,
        size: Vec2,
        color: Color,
        frost: f32,
        fade_side: UIFadeSide,
        fade_solid: f32,
        fade_len: f32,
    ) {
        let id = self.backdrops.len().into();
        let color = self.faded(color);
        let frost = frost * self.alpha;
        self.backdrops.push(UIRendererBackdrop {
            pos,
            size,
            color,
            frost,
            fade_side,
            fade_solid,
            fade_len,
        });
        if !pos.is_finite() || !size.is_finite() {
            self.current_layer_bounds_mut().mark_unbounded();
        } else if size.x > 0.0 && size.y > 0.0 {
            self.current_layer_bounds_mut().include_rect(pos, size);
        }
        self.push(UIRendererItem::Backdrop(id));
    }

    /// Begin a nested layer (clipped to `pos`, `size` if `clip`). It is drawn
    /// at this point of its parent layer, over what the parent drew before.
    pub fn begin_layer(&mut self, pos: Vec2, size: Vec2, clip: bool) {
        let layer_id: UIRendererLayerId = self.layers.len().into();
        let items = self.layer_items_pool.pop().unwrap_or_default();

        self.layers.push(UIRendererLayer {
            parent: self.current_layer_id,
            items,
            pos,
            size,
            clip,
            ..Default::default()
        });

        if let Some(parent_id) = self.current_layer_id {
            self.layers[*parent_id]
                .items
                .push(UIRendererItem::Layer(layer_id));
        }

        self.current_layer_id = Some(layer_id);
    }

    pub fn end_layer(&mut self) {
        let Some(current_layer_id) = self.current_layer_id else {
            unreachable!();
        };

        let (parent_id, propagated) = {
            let layer = &self.layers[*current_layer_id];
            let propagated = if layer.clip {
                let (clip_min, clip_max) = layer.expanded_clip_rect();
                layer.bounds.clipped_to(clip_min, clip_max)
            } else {
                layer.bounds
            };
            (layer.parent, propagated)
        };

        if let Some(parent_id) = parent_id {
            self.layers[*parent_id].bounds.include_bounds(propagated);
        }

        self.current_layer_id = parent_id;
    }

    #[inline]
    fn current_layer_bounds_mut(&mut self) -> &mut super::layer::LayerBounds {
        let Some(current_layer_id) = self.current_layer_id else {
            unreachable!();
        };

        &mut self.layers[*current_layer_id].bounds
    }

    /// Add an item to the current layer.
    fn push(&mut self, item: UIRendererItem) {
        let Some(current_layer_id) = self.current_layer_id else {
            unreachable!();
        };

        self.layers[*current_layer_id].items.push(item);
    }

    /// An image, its texels multiplied by `color`; `smooth` samples it
    /// bilinearly between mip levels instead of taking the nearest texel.
    pub fn image(&mut self, image: Tex2D, pos: Vec2, size: Vec2, color: Color, smooth: bool) {
        let id = self.images.len().into();
        let color = self.faded(color);
        self.images.push(UIRendererImage {
            pos,
            size,
            image,
            color,
            smooth,
        });
        self.current_layer_bounds_mut().include_rect(pos, size);
        self.push(UIRendererItem::Image(id));
    }

    pub fn panel(&mut self, pos: Vec2, size: Vec2, color: Color, bevel: f32, inner_alpha: f32) {
        let id = self.panels.len().into();
        let color = self.faded(color);
        self.panels.push(UIRendererPanel {
            pos,
            size,
            color,
            bevel,
            inner_alpha,
        });
        let pad = Vec2::splat(PANEL_PAD);
        self.current_layer_bounds_mut()
            .include_aabb(pos - pad, pos + size + pad);
        self.push(UIRendererItem::Panel(id));
    }

    pub fn rect(&mut self, pos: Vec2, size: Vec2, color: Color, outline: Option<f32>) {
        let id = self.rects.len().into();
        let color = self.faded(color);
        self.rects.push(UIRendererRect {
            pos,
            size,
            color,
            outline,
        });
        let bounds = self.current_layer_bounds_mut();
        if let Some(s) = outline {
            let (x, y, w, h) = (pos.x, pos.y, size.x, size.y);
            bounds.include_rect(Vec2::new(x, y), Vec2::new(w, s));
            bounds.include_rect(Vec2::new(x, y + h - s), Vec2::new(w, s));
            bounds.include_rect(Vec2::new(x, y + s), Vec2::new(s, h - 2.0 * s));
            bounds.include_rect(Vec2::new(x + w - s, y + s), Vec2::new(s, h - 2.0 * s));
        } else {
            bounds.include_rect(pos, size);
        }
        self.push(UIRendererItem::Rect(id));
    }

    /// One of the engine's `ui/*` shapes.
    pub fn shape(&mut self, shape: Shape, geometry: UIShapeGeometry, color: Color) {
        let id = self.shapes.len().into();
        let color = self.faded(color);
        self.shapes.push(UIRendererShape {
            shape,
            geometry,
            color,
        });
        let bounds = self.current_layer_bounds_mut();
        match geometry {
            UIShapeGeometry::Quad { pos, size, .. } => {
                bounds.include_rect(pos, size);
            }
            UIShapeGeometry::Triangle { points, pad } => {
                if points.iter().all(|p| p.is_finite()) && pad.is_finite() {
                    let min = points[0].min(points[1]).min(points[2]) - Vec2::splat(pad);
                    let max = points[0].max(points[1]).max(points[2]) + Vec2::splat(pad);
                    bounds.include_aabb(min, max);
                } else {
                    bounds.mark_unbounded();
                }
            }
            UIShapeGeometry::Stroke { stroke, look } => {
                if !stroke.is_empty() {
                    let reach = stroke_look_reach(&look);
                    let corners = stroke.quad(reach);
                    if corners.iter().all(|(p, _)| p.is_finite()) {
                        let mut min = Vec2::splat(f32::INFINITY);
                        let mut max = Vec2::splat(f32::NEG_INFINITY);
                        for (p, _) in corners {
                            min = min.min(p);
                            max = max.max(p);
                        }
                        bounds.include_aabb(min, max);
                    } else {
                        bounds.mark_unbounded();
                    }
                }
            }
        }
        self.push(UIRendererItem::Shape(id));
    }

    pub fn text(
        &mut self,
        font: &Font,
        text: &str,
        pos: Vec2,
        color: Color,
        outline: Option<TextOutline>,
    ) {
        let id = self.texts.len().into();
        let color = self.faded(color);
        let text_bounds = font.text_bounds(text, pos, outline.is_some());
        let mut text_buf = self.text_pool.pop().unwrap_or_default();
        text_buf.push_str(text);
        self.texts.push(UIRendererText {
            pos,
            font: font.clone(),
            text: text_buf,
            color,
            outline,
        });
        match text_bounds {
            TextBounds::Empty => {}
            TextBounds::Rect(min, max) => self.current_layer_bounds_mut().include_aabb(min, max),
            TextBounds::Unknown => self.current_layer_bounds_mut().mark_unbounded(),
        }
        self.push(UIRendererItem::Text(id));
    }

    /// A renderer with nothing in it, not even its root layer.
    #[cfg(test)]
    pub(crate) fn empty() -> UIRenderer {
        UIRenderer {
            current_layer_id: None,
            backdrop: None,
            alpha: 1.0,
            layers: Vec::new(),
            layer_items_pool: Vec::new(),
            backdrops: Vec::new(),
            images: Vec::new(),
            panels: Vec::new(),
            rects: Vec::new(),
            shapes: Vec::new(),
            texts: Vec::new(),
            text_pool: Vec::new(),
        }
    }

    /// How many panels (widget backgrounds) the current layer has.
    #[cfg(test)]
    pub(crate) fn current_layer_panels(&self) -> usize {
        self.current_layer_items()
            .iter()
            .filter(|item| matches!(item, UIRendererItem::Panel(_)))
            .count()
    }

    /// Number of layers recorded in the current frame.
    #[cfg(test)]
    pub(crate) fn layer_count(&self) -> usize {
        self.layers.len()
    }

    /// The items of the current layer, in drawing order.
    #[cfg(test)]
    pub(crate) fn current_layer_items(&self) -> &[UIRendererItem] {
        let Some(current_layer_id) = self.current_layer_id else {
            unreachable!();
        };

        &self.layers[*current_layer_id].items
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn items_keep_their_order_and_nested_layers_their_place() {
        let mut ui = UIRenderer::empty();
        ui.begin_layer(Vec2::ZERO, Vec2::new(100.0, 100.0), true);

        // a container's background, then its children's layer, then a later sibling
        ui.panel(Vec2::ZERO, Vec2::splat(10.0), Color::WHITE, 0.0, 1.0);
        ui.begin_layer(Vec2::ZERO, Vec2::splat(10.0), true);
        ui.rect(Vec2::ZERO, Vec2::splat(5.0), Color::WHITE, None);
        ui.end_layer();
        ui.rect(Vec2::ZERO, Vec2::splat(10.0), Color::WHITE, Some(1.0));
        ui.panel(Vec2::ZERO, Vec2::splat(10.0), Color::WHITE, 0.0, 1.0);

        assert_eq!(
            ui.current_layer_items(),
            &[
                UIRendererItem::Panel(0.into()),
                UIRendererItem::Layer(1.into()),
                UIRendererItem::Rect(1.into()),
                UIRendererItem::Panel(1.into()),
            ]
        );
        assert_eq!(ui.layers[1].items, vec![UIRendererItem::Rect(0.into())]);
        assert_eq!(ui.layers[1].parent, Some(0.into()));

        ui.end_layer();
        assert_eq!(ui.current_layer_id, None);
    }

    #[test]
    fn alpha_fades_what_is_added_after_it() {
        let mut ui = UIRenderer::empty();
        ui.begin_layer(Vec2::ZERO, Vec2::splat(10.0), true);

        ui.set_alpha(0.5);
        ui.rect(Vec2::ZERO, Vec2::splat(5.0), Color::WHITE, None);
        ui.set_alpha(1.0);
        ui.rect(Vec2::ZERO, Vec2::splat(5.0), Color::WHITE, None);

        assert_eq!(ui.rects[0].color.a, 0.5);
        assert_eq!(ui.rects[1].color.a, 1.0);
    }

    fn init_repo_cwd() {
        static INIT: std::sync::Once = std::sync::Once::new();
        INIT.call_once(|| {
            let path = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../");
            std::env::set_current_dir(&path).expect("set cwd to repo root");
        });
    }

    fn load_test_font(name: &str, size: u32) -> Font {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../res/font")
            .join(format!("{name}.ttf"));
        Font::from_file(name, &path, size)
    }

    /// Build a 20-row, 10-container-per-row table fixture matching Market.lua:386-438.
    fn record_market_table(ui: &mut UIRenderer, r: &Renderer, font: &Font, rows: usize) {
        let row_h = 40.0;
        let table_w = 900.0;
        let table_h = rows as f32 * row_h + 20.0;
        let table_pos = Vec2::new(20.0, 20.0);

        ui.begin(r);
        // Table list container (clipped)
        ui.begin_layer(table_pos, Vec2::new(table_w, table_h), true);

        let col_x = [360.0, 460.0, 560.0, 660.0, 760.0];
        let col_w = 96.0;
        let ascent = font.ascent() as f32;

        for row in 0..rows {
            let ry = table_pos.y + row as f32 * row_h;
            // 1. Row container
            ui.begin_layer(Vec2::new(table_pos.x, ry), Vec2::new(table_w, row_h), true);
            // Row subtle highlight rect
            ui.rect(
                Vec2::new(table_pos.x + 2.0, ry + 1.0),
                Vec2::new(table_w - 4.0, row_h - 2.0),
                Color::new(0.1, 0.12, 0.16, 0.4),
                None,
            );

            // 2. itemTwoLine outer container
            ui.begin_layer(
                Vec2::new(table_pos.x + 8.0, ry + 2.0),
                Vec2::new(340.0, 36.0),
                true,
            );
            // 3. itemTwoLine title container
            ui.begin_layer(
                Vec2::new(table_pos.x + 8.0, ry + 2.0),
                Vec2::new(340.0, 18.0),
                true,
            );
            ui.text(
                font,
                "Titanium Alloy",
                Vec2::new(table_pos.x + 10.0, ry + 3.0 + ascent),
                Color::WHITE,
                None,
            );
            ui.end_layer();
            // 4. itemTwoLine subtitle container
            ui.begin_layer(
                Vec2::new(table_pos.x + 8.0, ry + 20.0),
                Vec2::new(340.0, 18.0),
                true,
            );
            ui.text(
                font,
                "Refined Metals",
                Vec2::new(table_pos.x + 10.0, ry + 21.0 + ascent),
                Color::new(0.6, 0.6, 0.6, 1.0),
                None,
            );
            ui.end_layer();
            ui.end_layer();

            // 5..9. Five column cell containers
            let cells = ["T2", "1,420", "1,380", "240", "12 t"];
            for (ci, label) in cells.iter().enumerate() {
                let cx = table_pos.x + col_x[ci];
                ui.begin_layer(Vec2::new(cx, ry + 4.0), Vec2::new(col_w, 32.0), true);
                ui.text(
                    font,
                    label,
                    Vec2::new(cx + 8.0, ry + 10.0 + ascent),
                    Color::WHITE,
                    None,
                );
                ui.end_layer();
            }

            // 10. Hairline rule container at bottom of row
            ui.begin_layer(
                Vec2::new(table_pos.x, ry + row_h - 1.0),
                Vec2::new(table_w, 1.0),
                true,
            );
            ui.rect(
                Vec2::new(table_pos.x, ry + row_h - 1.0),
                Vec2::new(table_w, 1.0),
                Color::new(0.2, 0.25, 0.3, 0.8),
                None,
            );
            ui.end_layer();

            ui.end_layer(); // row
        }

        ui.end_layer(); // table list
        ui.end();
    }

    fn draw_and_collect_scissors(
        r: &mut Renderer,
        ui: &mut UIRenderer,
        w: i32,
        h: i32,
        record: impl FnOnce(&mut UIRenderer, &Renderer),
    ) -> (Vec<Option<[i32; 4]>>, usize, usize) {
        use crate::render::{LoadOp, RenderPassDesc};

        r.data.encoder.reset_test_counters();
        let mut desc = RenderPassDesc::new("ui-test");
        desc.backbuffer(w, h, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);
        let mut pass = r.begin_pass_intern(&desc);
        record(ui, r);
        ui.draw(r);
        r.imm_flush();
        let scissors = r.data.encoder.recorded_scissors.clone();
        let total_scissors = r.data.encoder.total_set_scissor;
        let total_draws = r.data.encoder.total_draw_imm;
        pass.finish(r);
        (scissors, total_scissors, total_draws)
    }

    #[test]
    fn nested_clipped_layers_fitting_inside_bounds_emit_no_extra_scissors() {
        use crate::render::{STROKE_LOOK, Stroke};

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let mut ui = UIRenderer::new(&mut r);

        let (scissors, total_scissors, _) =
            draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
                ui.begin(r);
                // Nested clipped containers whose items fit strictly inside [pos - 1, pos + size + 1]
                ui.begin_layer(Vec2::new(10.0, 10.0), Vec2::new(400.0, 300.0), true);
                ui.rect(
                    Vec2::new(10.0, 10.0),
                    Vec2::new(400.0, 300.0),
                    Color::WHITE,
                    Some(1.0),
                );

                ui.begin_layer(Vec2::new(20.0, 20.0), Vec2::new(120.0, 80.0), true);
                ui.rect(
                    Vec2::new(20.0, 20.0),
                    Vec2::new(120.0, 80.0),
                    Color::WHITE,
                    None,
                );
                ui.backdrop(
                    Vec2::new(25.0, 25.0),
                    Vec2::new(100.0, 60.0),
                    Color::WHITE,
                    0.0,
                    UIFadeSide::None,
                    0.0,
                    0.0,
                );
                ui.end_layer();

                ui.begin_layer(Vec2::new(160.0, 20.0), Vec2::new(200.0, 200.0), true);
                // Panel with 64px shadow pad still fits inside 200x200 when inset by 70px
                ui.panel(
                    Vec2::new(230.0, 90.0),
                    Vec2::new(40.0, 40.0),
                    Color::WHITE,
                    0.0,
                    1.0,
                );
                // Triangle + pad strictly inside
                ui.shape(
                    Shape::Triangle,
                    UIShapeGeometry::Triangle {
                        points: [
                            Vec2::new(180.0, 40.0),
                            Vec2::new(200.0, 40.0),
                            Vec2::new(190.0, 60.0),
                        ],
                        pad: 4.0,
                    },
                    Color::WHITE,
                );
                // Stroke strictly inside
                let stroke =
                    Stroke::between(Vec2::new(180.0, 180.0), Vec2::new(260.0, 180.0), 0.0, 2.0);
                ui.shape(
                    Shape::Stroke,
                    UIShapeGeometry::Stroke {
                        stroke,
                        look: STROKE_LOOK.defaults(),
                    },
                    Color::WHITE,
                );
                ui.end_layer();

                ui.end_layer();
                ui.end();
            });
        assert_eq!(
            scissors,
            vec![None],
            "all nested clipped layers fit inside their bounds, so no ClipRect scissor should be pushed"
        );
        assert_eq!(total_scissors, 1);
    }

    #[test]
    fn overflowing_items_push_and_pop_combined_scissor() {
        use crate::render::{STROKE_LOOK, Stroke};

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let mut ui = UIRenderer::new(&mut r);

        // 1. Overflowing rect
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(50.0, 50.0), Vec2::new(100.0, 40.0), true);
            ui.rect(
                Vec2::new(40.0, 50.0),
                Vec2::new(120.0, 40.0),
                Color::WHITE,
                None,
            );
            ui.end_layer();
            // Sibling after pop should return to unclipped (None)
            ui.rect(
                Vec2::new(200.0, 50.0),
                Vec2::new(20.0, 20.0),
                Color::WHITE,
                None,
            );
            ui.end();
        });
        // Expanded clip: x=49, y=49, w=102, h=42 -> GL y = 480 - (49 + 42) = 389
        assert_eq!(scissors, vec![Some([49, 389, 102, 42]), None]);

        // 2. Panel overflows due to its 64px shadow pad even when panel rect equals layer rect
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(100.0, 100.0), Vec2::new(80.0, 50.0), true);
            ui.panel(
                Vec2::new(100.0, 100.0),
                Vec2::new(80.0, 50.0),
                Color::WHITE,
                0.0,
                1.0,
            );
            ui.end_layer();
            ui.end();
        });
        // Expanded clip: x=99, y=99, w=82, h=52 -> GL y = 480 - (99 + 52) = 329
        assert_eq!(scissors, vec![Some([99, 329, 82, 52])]);

        // 3. Triangle with pad overflowing clip rect
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(100.0, 100.0), Vec2::new(40.0, 40.0), true);
            ui.shape(
                Shape::Triangle,
                UIShapeGeometry::Triangle {
                    points: [
                        Vec2::new(102.0, 102.0),
                        Vec2::new(138.0, 102.0),
                        Vec2::new(120.0, 138.0),
                    ],
                    pad: 8.0,
                },
                Color::WHITE,
            );
            ui.end_layer();
            ui.end();
        });
        assert_eq!(scissors, vec![Some([99, 339, 42, 42])]);

        // 4. Stroke extending outside clip rect
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(100.0, 100.0), Vec2::new(40.0, 40.0), true);
            let stroke =
                Stroke::between(Vec2::new(100.0, 120.0), Vec2::new(180.0, 120.0), 0.0, 2.0);
            ui.shape(
                Shape::Stroke,
                UIShapeGeometry::Stroke {
                    stroke,
                    look: STROKE_LOOK.defaults(),
                },
                Color::WHITE,
            );
            ui.end_layer();
            ui.end();
        });
        assert_eq!(scissors, vec![Some([99, 339, 42, 42])]);
    }

    #[test]
    fn text_bounds_elide_when_fitting_and_clip_when_overflowing_or_unmeasured() {
        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let font = load_test_font("Exo2", 14);
        let mut ui = UIRenderer::new(&mut r);
        let ascent = font.ascent() as f32;

        // Cold font atlas: text bounds are unknown -> conservatively pushes scissor
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(20.0, 20.0), Vec2::new(200.0, 40.0), true);
            ui.text(
                &font,
                "Hello",
                Vec2::new(30.0, 25.0 + ascent),
                Color::WHITE,
                None,
            );
            ui.end_layer();
            ui.end();
        });
        assert_eq!(scissors, vec![Some([19, 419, 202, 42])]);

        // Warmed font atlas: same fitting text now elides scissor completely
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(20.0, 20.0), Vec2::new(200.0, 40.0), true);
            ui.text(
                &font,
                "Hello",
                Vec2::new(30.0, 25.0 + ascent),
                Color::WHITE,
                None,
            );
            ui.end_layer();
            ui.end();
        });
        assert_eq!(scissors, vec![None]);

        // Warmed font atlas: overflowing text in a narrow box still pushes scissor
        let (scissors, _, _) = draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
            ui.begin(r);
            ui.begin_layer(Vec2::new(20.0, 20.0), Vec2::new(12.0, 40.0), true);
            ui.text(
                &font,
                "Hello",
                Vec2::new(20.0, 25.0 + ascent),
                Color::WHITE,
                None,
            );
            ui.end_layer();
            ui.end();
        });
        assert_eq!(scissors, vec![Some([19, 419, 14, 42])]);
    }

    #[test]
    fn layer_enclosing_active_parent_clip_skips_redundant_push() {
        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let mut ui = UIRenderer::new(&mut r);

        let (scissors, total_scissors, total_draws) =
            draw_and_collect_scissors(&mut r, &mut ui, 640, 480, |ui, r| {
                ui.begin(r);
                // Parent clip [50..150, 50..150] (expanded [49..151, 49..151]) overflows -> pushes scissor
                ui.begin_layer(Vec2::new(50.0, 50.0), Vec2::new(100.0, 100.0), true);
                ui.rect(
                    Vec2::new(40.0, 60.0),
                    Vec2::new(120.0, 20.0),
                    Color::WHITE,
                    None,
                );
                // Child clip [20..220, 20..220] completely encloses parent clip [49..151, 49..151]
                // Even though child's own rect overflows child's clip, pushing child's clip would be a no-op
                ui.begin_layer(Vec2::new(20.0, 20.0), Vec2::new(200.0, 200.0), true);
                ui.rect(
                    Vec2::new(0.0, 80.0),
                    Vec2::new(300.0, 20.0),
                    Color::WHITE,
                    None,
                );
                ui.end_layer();
                ui.end_layer();
                ui.end();
            });
        // Both rects share the single parent scissor and merge into 1 DrawImm batch!
        assert_eq!(scissors, vec![Some([49, 329, 102, 102])]);
        assert_eq!(total_scissors, 1);
        assert_eq!(total_draws, 1);
    }

    #[test]
    fn market_table_grid_scissor_changes_stay_constant() {
        use crate::render::{LoadOp, RenderPassDesc};

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let font = load_test_font("Exo2", 12);
        let mut ui = UIRenderer::new(&mut r);

        let mut desc = RenderPassDesc::new("ui");
        desc.backbuffer(1280, 960, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);

        // Warm up font glyph atlas and shaders
        {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }

        // Measure 5-row table vs 20-row table (10 nested clipped containers per row)
        r.data.encoder.reset_test_counters();
        {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 5);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }
        let scissors_5 = r.data.encoder.total_set_scissor;
        let draws_5 = r.data.encoder.total_draw_imm;

        r.data.encoder.reset_test_counters();
        {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }
        let scissors_20 = r.data.encoder.total_set_scissor;
        let draws_20 = r.data.encoder.total_draw_imm;

        assert_eq!(
            scissors_5, 1,
            "5-row table should emit only 1 constant SetScissor"
        );
        assert_eq!(
            scissors_20, 1,
            "20-row table should emit only 1 constant SetScissor instead of scaling with rows * cols"
        );
        // Each row has 7 text cells in separate clipped containers; they must merge into 1 text DrawImm per row
        assert_eq!(draws_5, 5 * 2 + 1);
        assert_eq!(draws_20, 20 * 2 + 1);
    }

    #[test]
    fn bench_market_table_fixture() {
        use crate::render::{LoadOp, RenderPassDesc};

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let font = load_test_font("Exo2", 12);
        let mut ui = UIRenderer::new(&mut r);

        // Warm up shaders and font glyph atlas on frame 0
        let mut desc = RenderPassDesc::new("ui");
        desc.backbuffer(1280, 960, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);
        {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }

        // Measure 1 frame counts
        r.data.encoder.reset_test_counters();
        {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }
        let set_scissor_count = r.data.encoder.total_set_scissor;
        let imm_flush_count = r.data.encoder.total_draw_imm;

        // Measure CPU time of UIRenderer::draw over 200 iterations
        let iters = 200;
        let mut total_draw_ns: u128 = 0;
        for _ in 0..iters {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            let t0 = std::time::Instant::now();
            ui.draw(&mut r);
            total_draw_ns += t0.elapsed().as_nanos();
            pass.finish(&mut r);
        }
        let avg_draw_us = (total_draw_ns as f64) / (iters as f64 * 1000.0);
        eprintln!(
            "[MARKET_TABLE_BENCH] rows=20 containers_per_row=10 SetScissor={set_scissor_count} imm_flush(DrawImm)={imm_flush_count} avg_draw_us={avg_draw_us:.2}"
        );
    }

    #[test]
    fn steady_state_market_table_submission_makes_zero_allocations() {
        use crate::render::{LoadOp, RenderPassDesc};
        use crate::test_alloc::count_allocs;

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let font = load_test_font("Exo2", 12);
        let mut ui = UIRenderer::new(&mut r);

        let mut desc = RenderPassDesc::new("ui");
        desc.backbuffer(1280, 960, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);

        // Warm up buffers, pools, shaders, and font shaping/glyph caches across 2 frames:
        // frame 0 populates layers/texts, frame 1's begin() populates layer_items_pool/text_pool.
        for _ in 0..2 {
            let mut pass = r.begin_pass_intern(&desc);
            record_market_table(&mut ui, &r, &font, 20);
            ui.draw(&mut r);
            pass.finish(&mut r);
        }

        // Measure 100 repeated frames of UIRenderer submission (begin + begin_layer + rect + text + end_layer + end)
        let frames = 100;
        let mut completed = 0usize;
        let mut total_allocs = 0usize;
        let mut total_ns = 0u128;
        {
            let mut pass = r.begin_pass_intern(&desc);
            while completed < frames {
                let gen_before = crate::ui::hmgui::font_generation();
                let t0 = std::time::Instant::now();
                let (_, allocs) = count_allocs(|| {
                    record_market_table(&mut ui, &r, &font, 20);
                });
                let elapsed = t0.elapsed().as_nanos();
                if crate::ui::hmgui::font_generation() != gen_before {
                    // A concurrent font-registration test invalidated the shaping cache; re-warm.
                    record_market_table(&mut ui, &r, &font, 20);
                    continue;
                }
                total_ns += elapsed;
                total_allocs += allocs;
                completed += 1;
            }
            pass.finish(&mut r);
        }

        let avg_us = (total_ns as f64) / (frames as f64 * 1000.0);
        let allocs_per_frame = total_allocs as f64 / frames as f64;
        eprintln!(
            "[MARKET_TABLE_SUBMIT_BENCH] frames={frames} total_allocs={total_allocs} allocs_per_frame={allocs_per_frame:.2} avg_submit_us={avg_us:.2}"
        );

        assert_eq!(
            total_allocs, 0,
            "steady-state UIRenderer submission should perform 0 heap allocations after warmup"
        );
    }

    #[test]
    fn begin_drops_font_handles_when_recycling_text_buffers() {
        use crate::render::{LoadOp, RenderPassDesc};

        init_repo_cwd();
        let mut r = Renderer::without_gpu();
        let font = load_test_font("Exo2", 12);
        let mut ui = UIRenderer::new(&mut r);

        let mut desc = RenderPassDesc::new("ui");
        desc.backbuffer(640, 480, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);
        let mut pass = r.begin_pass_intern(&desc);

        assert_eq!(font.ref_count(), 1);
        ui.begin(&r);
        ui.text(&font, "Alpha", Vec2::new(10.0, 20.0), Color::WHITE, None);
        ui.text(&font, "Beta", Vec2::new(10.0, 40.0), Color::WHITE, None);
        ui.end();
        assert_eq!(font.ref_count(), 3);

        // Next frame's begin() must drain texts, drop Font handles, and pool the String buffers.
        ui.begin(&r);
        assert_eq!(
            font.ref_count(),
            1,
            "UIRenderer::begin must drop all Font handles from the previous frame"
        );
        assert_eq!(ui.text_pool.len(), 2);
        assert!(ui.text_pool.iter().all(String::is_empty));
        ui.end();

        pass.finish(&mut r);
    }
}
