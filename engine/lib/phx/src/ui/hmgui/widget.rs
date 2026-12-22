use std::borrow::BorrowMut;
use std::num::NonZeroU32;

use glam::Vec2;

use super::{
    Alignment, FocusType, HmGui, HmGuiContainer, HmGuiImage, HmGuiShape, HmGuiText, IDENT,
    TEXT_CTX, TextData,
};
use crate::input::Input;
use crate::render::{Color, Renderer, UIFadeSide, UIRenderer};
use crate::ui::hmgui::HmGuiImageLayout;

/// Compact copyable handle indexing into `HmGui::widgets`.
/// Uses `NonZeroU32` (`index + 1`) so `Option<WidgetId>` is 4 bytes.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(super) struct WidgetId(NonZeroU32);

impl WidgetId {
    #[inline]
    pub(super) fn from_index(index: usize) -> Self {
        let raw = u32::try_from(index)
            .ok()
            .and_then(|i| i.checked_add(1))
            .and_then(NonZeroU32::new)
            .expect("HmGui widget arena capacity exceeded u32::MAX - 1");
        Self(raw)
    }

    #[inline]
    pub(super) fn index(self) -> usize {
        (self.0.get() - 1) as usize
    }
}

#[derive(Clone)]
pub(super) enum WidgetItem {
    Container(HmGuiContainer),
    Text(HmGuiText),
    Rect,
    Image(HmGuiImage),
    TextView(Option<HmGuiImage>),
    Shape(HmGuiShape),
}

impl WidgetItem {
    pub fn name(&self) -> String {
        match self {
            WidgetItem::Container(item) => format!("Container/{:?}", item.layout),
            WidgetItem::Text(text) => format!("Text/{}", text.text),
            WidgetItem::Rect => "Rect".into(),
            WidgetItem::Image(_) => "Image".into(),
            WidgetItem::TextView(_) => "TextView".into(),
            WidgetItem::Shape(_) => "Shape".into(),
        }
    }

    #[allow(dead_code)]
    pub fn is_container(&self) -> bool {
        matches!(self, Self::Container(_))
    }
}

#[derive(Default, Clone, Copy, Debug, PartialEq)]
pub enum Length {
    #[default]
    Auto,
    Fixed(f32),
    Percent(f32),
}

impl Length {
    pub fn is_auto(&self) -> bool {
        *self == Self::Auto
    }

    pub fn is_fixed(&self) -> bool {
        matches!(self, Self::Fixed(_))
    }
}

#[derive(Clone)]
pub(super) struct HmGuiWidget {
    pub(super) parent: Option<WidgetId>,
    pub(super) prev_sibling: Option<WidgetId>,
    pub(super) next_sibling: Option<WidgetId>,

    pub hash: u64,
    pub item: WidgetItem,

    /// Left/top widget position including margin and border
    pub pos: Vec2,
    /// Widget final size after layout calculating including margin and border
    pub size: Vec2,
    /// Left/top widget position excluding margin and border
    pub inner_pos: Vec2,
    /// Widget final size after layout calculating excluding margin and border
    pub inner_size: Vec2,

    // Layout
    pub default_size: [Length; 2],
    /// Min size asked for with `set_min_width/height/size`, excluding margin and
    /// border. A container or text is at least this big, and bigger if its
    /// content needs it.
    pub min_size_request: Vec2,
    /// Max size (`set_max_width/height/size`), excluding margin and border:
    /// the widget is never bigger, also when stretched; a text is cut to it.
    /// Infinite when not set.
    pub max_size: Vec2,
    /// Position relative to the parent container's top left corner inside its
    /// border (`set_position`). A positioned widget is out of its parent's
    /// layout: it doesn't move its siblings or size its parent.
    pub position: Option<Vec2>,
    pub alignment: [Alignment; 2],
    /// Right/bottom margin (the side with the larger coordinate)
    pub margin_upper: Vec2,
    /// Left/top margin (the side with the smaller coordinate)
    pub margin_lower: Vec2,
    pub border_width: f32,

    /// The scale asked for with `set_scale` (1 = none): this widget and
    /// everything in it is drawn that much bigger.
    pub own_scale: f32,
    /// The UI scale the widget is laid out with: its own times its parents'
    /// (and its layer's), from `apply_scale`. Its lengths from Lua are design
    /// pixels times this.
    pub scale: f32,

    // Style
    pub border_color: Color,
    pub background_color: Color,
    pub opacity: f32,
    /// How opaque the whole widget is, its content and children included
    /// (`set_alpha`), 0..1; times its parents'.
    pub alpha: f32,
    /// The group alpha it was made in (`HmGui::set_group_alpha`), on a
    /// widget at the top of the base layer or on a layer's root; times `alpha`.
    pub group_alpha: f32,
    /// How much of the blurred scene shows through the background (frosted
    /// glass, `set_backdrop_blur`); 0 for none.
    pub frost: f32,
    /// The edge the background fades away from (`set_background_fade`), the
    /// design pixels drawn whole from it, then those it fades over.
    pub fade_side: UIFadeSide,
    pub fade_solid: f32,
    pub fade_len: f32,

    /// Widget min size after compute_size() including margin and border
    pub min_size: Vec2,
    /// Widget min size after compute_size() excluding margin and border
    pub inner_min_size: Vec2,

    pub mouse_over: [bool; FocusType::SIZE],
}

impl HmGuiWidget {
    pub(super) fn new(parent: Option<WidgetId>, item: WidgetItem) -> Self {
        Self {
            parent,
            prev_sibling: None,
            next_sibling: None,

            hash: 0,
            item,

            pos: Default::default(),
            size: Default::default(),
            inner_pos: Default::default(),
            inner_size: Default::default(),

            default_size: Default::default(),
            min_size_request: Vec2::ZERO,
            max_size: Vec2::INFINITY,
            position: None,
            alignment: Default::default(),
            margin_upper: Default::default(),
            margin_lower: Default::default(),
            border_width: Default::default(),
            own_scale: 1.0,
            scale: 1.0,

            border_color: Color::TRANSPARENT,
            background_color: Color::TRANSPARENT,
            opacity: 1.0,
            alpha: 1.0,
            group_alpha: 1.0,
            frost: 0.0,
            fade_side: UIFadeSide::None,
            fade_solid: 0.0,
            fade_len: 0.0,

            min_size: Default::default(),
            inner_min_size: Vec2::new(20.0, 20.0),

            mouse_over: Default::default(),
        }
    }

    #[allow(dead_code)]
    pub fn set_border_color(&mut self, color: &Color) {
        self.border_color = *color;
    }

    #[allow(dead_code)]
    pub fn set_background_color(&mut self, color: &Color) {
        self.background_color = *color;
    }

    #[allow(dead_code)]
    pub fn set_opacity(&mut self, opacity: f32) {
        self.opacity = opacity;
    }

    #[cfg(test)]
    pub(super) fn get_container_item(&self) -> &HmGuiContainer {
        let WidgetItem::Container(item) = &self.item else {
            panic!("Expected container but was: {}", self.item.name())
        };

        item
    }

    pub(super) fn get_container_item_mut(&mut self) -> &mut HmGuiContainer {
        match &mut self.item {
            WidgetItem::Container(item) => item,
            other => panic!("Expected container but was: {}", other.name()),
        }
    }

    pub fn contains_point(&self, point: Vec2) -> bool {
        contains_point(self.pos, self.size, point)
    }

    /// Calculate outer min size that includes margin and border.
    fn calculate_min_size_dim<const DIM: usize>(&self) -> f32 {
        let inner_min_size = if let Length::Fixed(size) = self.default_size[DIM] {
            size
        } else {
            self.inner_min_size[DIM]
        };

        inner_min_size.min(self.max_size[DIM]) + self.outer_extra_dim::<DIM>()
    }

    /// Border and margins in a dimension: what the outer size adds to the inner one.
    pub(super) fn outer_extra_dim<const DIM: usize>(&self) -> f32 {
        self.border_width * 2.0 + self.margin_upper[DIM] + self.margin_lower[DIM]
    }

    /// Keep the size the parent gave within the max size.
    fn apply_max_size(&mut self) {
        let max_x = self.max_size.x + self.outer_extra_dim::<0>();
        let max_y = self.max_size.y + self.outer_extra_dim::<1>();

        self.size.x = self.size.x.min(max_x);
        self.size.y = self.size.y.min(max_y);
    }

    /// Calculate outer min size that includes margin and border.
    fn calculate_min_size(&self) -> Vec2 {
        Vec2 {
            x: self.calculate_min_size_dim::<0>(),
            y: self.calculate_min_size_dim::<1>(),
        }
    }

    /// Calculate inner pos and size from outer ones by subtracting margins and border.
    /// Do not subtract if outer width and/or height is 0.
    fn calculate_inner_pos_size_dim<const DIM: usize>(&mut self) {
        if self.size[DIM] > 0.0 {
            self.inner_pos[DIM] = self.pos[DIM] + self.border_width + self.margin_lower[DIM];
            self.inner_size[DIM] = self.size[DIM]
                - (self.border_width * 2.0 + self.margin_upper[DIM] + self.margin_lower[DIM]);
        } else {
            self.inner_pos[DIM] = self.pos[DIM];
            self.inner_size[DIM] = 0.0;
        }
    }

    /// Calculate inner pos and size from outer ones by subtracting margins and border.
    /// Do not subtract if outer width and/or height is 0.
    fn calculate_inner_pos_size(&mut self) {
        self.calculate_inner_pos_size_dim::<0>();
        self.calculate_inner_pos_size_dim::<1>();
    }

    /// The background: a panel in the background colour behind the content,
    /// its inside as opaque as `opacity` (its shadow stays). A panel's alpha
    /// is its colour's alpha times the rest, so with a transparent colour (the
    /// default) it shows nothing and is not drawn. Drawing it anyway would
    /// cost a draw call per widget, since a panel between two shapes ends
    /// their batch, and overdraw, since a panel covers its widget grown by
    /// 64 px on every side.
    ///
    /// Frosted (`frost`) or fading (`fade_side`), it is a flat backdrop with
    /// no shadow instead: over the blurred scene, or the colour alone.
    fn draw_background(&self, renderer: &mut UIRenderer, pos: Vec2, size: Vec2) {
        if self.frost > 0.0 || self.fade_side != UIFadeSide::None {
            let mut color = self.background_color;
            color.a *= self.opacity;
            if color.a > 0.0 || self.frost > 0.0 {
                renderer.backdrop(
                    pos,
                    size,
                    color,
                    self.frost * self.opacity,
                    self.fade_side,
                    self.fade_solid * self.scale,
                    self.fade_len * self.scale,
                );
            }
        } else if self.background_color.is_opaque() {
            renderer.panel(pos, size, self.background_color, 0.0, self.opacity);
        }
    }

    // For testing.
    #[allow(dead_code)]
    #[rustfmt::skip]
    pub(crate) fn dump(&self, widgets: &[HmGuiWidget], title: &str, ident: usize) {
        let ident_str = IDENT.repeat(ident).to_string();

        println!("{ident_str}=== {title} ===");
        println!("{ident_str}{}:", self.item.name());
        println!("{ident_str}{IDENT}- pos:              {:?}", self.pos);
        println!("{ident_str}{IDENT}- size:             {:?}", self.size);
        println!("{ident_str}{IDENT}- inner_pos:        {:?}", self.inner_pos);
        println!("{ident_str}{IDENT}- inner_size:       {:?}", self.inner_size);
        println!("{ident_str}{IDENT}- default_size:     {:?}", self.default_size);
        println!("{ident_str}{IDENT}- alignment:        {:?}", self.alignment);
        println!("{ident_str}{IDENT}- margin_upper:     {:?}", self.margin_upper);
        println!("{ident_str}{IDENT}- margin_lower:     {:?}", self.margin_lower);
        println!("{ident_str}{IDENT}- border_width:     {}",   self.border_width);
        println!("{ident_str}{IDENT}- scale:            {} (own {})", self.scale, self.own_scale);
        println!("{ident_str}{IDENT}- background_color: {:?}", self.background_color);
        println!("{ident_str}{IDENT}- opacity:          {}", self.opacity);
        println!("{ident_str}{IDENT}- min_size:         {:?}", self.min_size);
        println!("{ident_str}{IDENT}- inner_min_size:   {:?}", self.inner_min_size);
        println!("{ident_str}{IDENT}- hash:             0x{:X?}", self.hash);
        println!("{ident_str}{IDENT}- mouse_over:       {:?}", self.mouse_over);
        println!("{ident_str}{IDENT}# item: {}", self.item.name());

        match &self.item {
            WidgetItem::Container(item) => item.dump(widgets, ident + 1),
            WidgetItem::Text(item) => item.dump(ident + 1),
            WidgetItem::Rect => {
                let ident_str = crate::ui::hmgui::IDENT.repeat(ident+1).to_string();

                println!("{ident_str}- rect");
            },
            WidgetItem::Image(item) => item.dump(ident + 1),
            WidgetItem::TextView(item) => match item {
                Some(item) => item.dump(ident + 1),
                None => println!("{ident_str}- image: None")
            },
            WidgetItem::Shape(item) => item.dump(ident + 1),
        }
    }
}

impl HmGui {
    /// Turn the lengths this widget and its children got from Lua (design
    /// pixels) into screen pixels: times the widget's scale, its own
    /// (`set_scale`) times `parent_scale`. Fixed, min and max sizes, position,
    /// margins, border, padding, spacing and fonts are scaled here, shapes when
    /// they are drawn; percentages need nothing. A border stays at least a
    /// pixel wide and lands on whole pixels, and a text gets its font at the
    /// scaled size (whole pixels per em). Called once per frame, top-down,
    /// before `compute_size`.
    pub(super) fn apply_scale(&mut self, id: WidgetId, r: &mut Renderer, parent_scale: f32) {
        let (scale, first_child, font_to_scale) = {
            let widget = &mut self.widgets.get_mut()[id.index()];
            let scale = parent_scale * widget.own_scale;
            widget.scale = scale;

            let mut font_to_scale = None;
            if scale != 1.0 {
                for length in &mut widget.default_size {
                    if let Length::Fixed(size) = length {
                        *size *= scale;
                    }
                }
                widget.min_size_request *= scale;
                widget.inner_min_size *= scale;
                widget.max_size *= scale;
                if let Some(position) = &mut widget.position {
                    *position *= scale;
                }
                widget.margin_upper *= scale;
                widget.margin_lower *= scale;
                if widget.border_width > 0.0 {
                    widget.border_width = (widget.border_width * scale).round().max(1.0);
                }

                match &mut widget.item {
                    WidgetItem::Container(container) => {
                        container.padding_lower *= scale;
                        container.padding_upper *= scale;
                        container.spacing *= scale;
                    }
                    WidgetItem::Text(text) => {
                        font_to_scale = Some(text.font.clone());
                    }
                    WidgetItem::Shape(shape) => {
                        shape.scale = scale;
                    }
                    _ => {}
                }
            }

            let first_child = match &widget.item {
                WidgetItem::Container(container) => container.first_child,
                _ => None,
            };

            (scale, first_child, font_to_scale)
        };

        if let Some(font) = font_to_scale {
            let scaled = self.scaled_font(r, &font, scale);
            if let WidgetItem::Text(text) = &mut self.widgets.get_mut()[id.index()].item {
                text.font = scaled;
            }
        }

        let mut cur = first_child;
        while let Some(child_id) = cur {
            let next = self.widgets.get_mut()[child_id.index()].next_sibling;
            self.apply_scale(child_id, r, scale);
            cur = next;
        }
    }

    pub(super) fn compute_size(&mut self, id: WidgetId, r: &mut Renderer) {
        enum Action {
            Container(HmGuiContainer, Vec2, u64),
            TextView {
                hash: u64,
                scale: f32,
                min_size_request: Vec2,
            },
            Done,
        }

        let action = {
            let widget = &mut self.widgets.get_mut()[id.index()];
            let min_size_request = widget.min_size_request;
            let default_width = widget.default_size[0];
            let max_width = widget.max_size.x;
            let hash = widget.hash;
            let scale = widget.scale;

            match &mut widget.item {
                WidgetItem::Container(container) => {
                    Action::Container(*container, min_size_request, hash)
                }
                WidgetItem::Text(text_item) => {
                    // a wrapped text breaks at its max or fixed width
                    let width = match default_width {
                        Length::Fixed(width) => width.min(max_width),
                        _ => max_width,
                    };
                    let wrap_width = width.is_finite().then_some(width);

                    widget.inner_min_size = text_item.measure(r, wrap_width).max(min_size_request);
                    widget.min_size = widget.calculate_min_size();
                    Action::Done
                }
                WidgetItem::TextView(image) => {
                    if let Some(img) = image.as_ref() {
                        widget.inner_min_size = img.image.get_size().as_vec2();
                        widget.min_size = widget.calculate_min_size();
                        Action::Done
                    } else {
                        Action::TextView {
                            hash,
                            scale,
                            min_size_request,
                        }
                    }
                }
                _ => {
                    widget.min_size = widget.calculate_min_size();
                    Action::Done
                }
            }
        };

        match action {
            Action::Container(container, min_size_request, hash) => {
                let inner_min_size = container.compute_size(self, r).max(min_size_request);
                let min_size = {
                    let widget = &mut self.widgets.get_mut()[id.index()];
                    widget.inner_min_size = inner_min_size;
                    widget.min_size = widget.calculate_min_size();
                    widget.min_size
                };
                let data = self.data_mut(hash);
                data.min_size = min_size;
            }
            Action::TextView {
                hash,
                scale,
                min_size_request,
            } => {
                let scale_factor = self.scale_factor() as f32 * scale;
                let data = self.data_mut(hash);
                let text_view = data.text_view.as_mut().expect("Cannot get a text view");

                let mut text_ctx = TEXT_CTX.lock().expect("Cannot use text context");
                let size = text_view
                    .data_mut()
                    .calculate_rect(text_ctx.borrow_mut(), scale_factor);

                let widget = &mut self.widgets.get_mut()[id.index()];
                if let Some(size) = size {
                    widget.inner_min_size = size.max(min_size_request);
                }
                widget.min_size = widget.calculate_min_size();
            }
            Action::Done => {}
        }
    }

    pub(super) fn layout(&mut self, id: WidgetId, r: &mut Renderer, input: &Input) {
        enum Action {
            Container {
                container: HmGuiContainer,
                constrained_x: bool,
                constrained_y: bool,
                inner_pos: Vec2,
                inner_size: Vec2,
                hash: u64,
            },
            TextView {
                hash: u64,
                scale: f32,
                inner_pos: Vec2,
                inner_size: Vec2,
            },
            Done,
        }

        let action = {
            let frame_index = self.frame_index;
            let fit_cache = &mut self.fit_text_cache;
            let widget = &mut self.widgets.get_mut()[id.index()];
            widget.apply_max_size();
            widget.calculate_inner_pos_size();

            let is_root = widget.parent.is_none();
            let alignment = widget.alignment;
            let default_size = widget.default_size;
            let max_size = widget.max_size;
            let inner_pos = widget.inner_pos;
            let inner_size = widget.inner_size;
            let hash = widget.hash;
            let scale = widget.scale;

            // TODO: do not process widgets with min size, margin and border all 0
            match &mut widget.item {
                WidgetItem::Container(container) => {
                    // A stretched, fixed, percent or capped (max) size is decided
                    // outside the container: it doesn't grow around bigger children
                    // (they overflow).
                    let constrained = |dim: usize| {
                        !is_root
                            && (alignment[dim] == Alignment::Stretch
                                || !default_size[dim].is_auto()
                                || max_size[dim].is_finite())
                    };
                    Action::Container {
                        container: *container,
                        constrained_x: constrained(0),
                        constrained_y: constrained(1),
                        inner_pos,
                        inner_size,
                        hash,
                    }
                }
                WidgetItem::TextView(_) => Action::TextView {
                    hash,
                    scale,
                    inner_pos,
                    inner_size,
                },
                WidgetItem::Text(text) => {
                    // narrower than its text: cut it and end it with an ellipsis
                    text.fit(r, inner_size.x, fit_cache, frame_index);
                    Action::Done
                }
                _ => Action::Done,
            }
        };

        match action {
            Action::Container {
                container,
                constrained_x,
                constrained_y,
                inner_pos,
                inner_size,
                hash,
            } => {
                let new_inner_size = container.layout(
                    self,
                    r,
                    input,
                    constrained_x,
                    constrained_y,
                    inner_pos,
                    inner_size,
                );

                let (size, pos) = {
                    let widget = &mut self.widgets.get_mut()[id.index()];
                    widget.inner_size = new_inner_size;
                    widget.size = widget.inner_size
                        + widget.border_width * 2.0
                        + widget.margin_upper
                        + widget.margin_lower;
                    (widget.size, widget.pos)
                };

                let data = self.data_mut(hash);
                data.size = size;
                data.pos = pos;
            }
            Action::TextView {
                hash,
                scale,
                inner_pos,
                inner_size,
            } => {
                let focused = self.active_widget == Some(hash);
                let scale_factor = self.scale_factor() as f32 * scale;
                let is_editable = self
                    .data_mut(hash)
                    .text_view
                    .as_ref()
                    .expect("Text view data was not set")
                    .is_editable();
                let paste_text = (focused && is_editable && TextData::is_paste_shortcut(input))
                    .then(|| self.clipboard_get_text());

                let (new_image, copied_text) = {
                    let data = self.data_mut(hash);
                    let text_view = data.text_view.as_mut().expect("Text view data was not set");

                    // TODO: TextContext could be part of HmGui without Lazy<Mutex<>> wrapper
                    // but here it would conflict with mutable borrow of hmgui.get_data() above.
                    // Check if this can be solved.
                    let mut text_ctx = TEXT_CTX.lock().expect("Cannot use text context");

                    let (tex_ref, copied_text) = text_view.update(
                        r,
                        text_ctx.borrow_mut(),
                        inner_size.x,
                        scale_factor,
                        inner_pos,
                        input,
                        focused,
                        paste_text.as_deref(),
                    );
                    let new_image = tex_ref
                        .map(|tex_ref| HmGuiImage::new(tex_ref.clone(), HmGuiImageLayout::TopLeft));
                    (new_image, copied_text)
                };

                if let WidgetItem::TextView(image) = &mut self.widgets.get_mut()[id.index()].item {
                    *image = new_image;
                }

                if let Some(text) = copied_text {
                    self.clipboard_set_text(text);
                }
            }
            Action::Done => {}
        }
    }

    pub(super) fn draw_widget(&mut self, id: WidgetId) {
        let (size, alpha) = {
            let widget = &self.widgets.get_mut()[id.index()];
            (widget.inner_size, widget.alpha * widget.group_alpha)
        };

        if size.x > 0.0 && size.y > 0.0 && alpha > 0.0 {
            let parent_alpha = self.renderer.alpha();
            if alpha < 1.0 {
                self.renderer.set_alpha(parent_alpha * alpha);
            }
            self.draw_widget_content(id, size);
            self.renderer.set_alpha(parent_alpha);
        }
    }

    /// Background, border, then content, at `inner_pos`.
    fn draw_widget_content(&mut self, id: WidgetId, size: Vec2) {
        enum PostDraw {
            Container(HmGuiContainer, Vec2),
            TextViewCaret { hash: u64, inner_pos: Vec2 },
            None,
        }

        let post_draw = {
            let widget = &self.widgets.get_mut()[id.index()];
            let pos = widget.inner_pos;

            // background, border, then content: in that order on screen
            widget.draw_background(&mut self.renderer, pos, size);

            if widget.border_width > 0.0 && widget.border_color.a > 0.0 {
                self.renderer.rect(
                    pos - widget.border_width,
                    size + widget.border_width * 2.0,
                    widget.border_color,
                    Some(widget.border_width),
                );
            }

            match &widget.item {
                WidgetItem::Container(container) => PostDraw::Container(*container, pos),
                WidgetItem::Text(text) => {
                    let bottom = pos.y + widget.min_size.y
                        - (widget.border_width * 2.0
                            + widget.margin_upper.y
                            + widget.margin_lower.y);

                    text.draw(&mut self.renderer, pos.x, size.x, bottom);
                    PostDraw::None
                }
                WidgetItem::Rect => PostDraw::None,
                WidgetItem::Shape(shape) => {
                    shape.draw(&self.looks, &mut self.renderer, pos, size);
                    PostDraw::None
                }
                WidgetItem::Image(image) => {
                    image.draw(&mut self.renderer, pos, size, widget.opacity);
                    PostDraw::None
                }
                WidgetItem::TextView(image) => {
                    let image = image
                        .as_ref()
                        .expect("Expected TextView to have a valid image.");

                    image.draw(&mut self.renderer, pos, size, widget.opacity);

                    if self.active_widget == Some(widget.hash) {
                        PostDraw::TextViewCaret {
                            hash: widget.hash,
                            inner_pos: widget.inner_pos,
                        }
                    } else {
                        PostDraw::None
                    }
                }
            }
        };

        match post_draw {
            PostDraw::Container(container, pos) => {
                container.draw(self, pos, size);
            }
            PostDraw::TextViewCaret { hash, inner_pos } => {
                // draw cursor (only where the player can type)
                let data = self.data_mut(hash);
                let text_view = data.text_view.as_mut().expect("Text view data was not set");
                let editable = text_view.is_editable();
                let cursor_rect = text_view.data().cursor_rect();
                let cursor_size = cursor_rect.size();
                let cursor_pos = inner_pos + cursor_rect.pos();
                let color = cursor_rect.color();

                // It blinks, and shows solid again whenever it moves
                if editable
                    && cursor_size.x > 0.0
                    && cursor_size.y > 0.0
                    && self.caret_shown(hash, cursor_pos)
                {
                    self.renderer.rect(cursor_pos, cursor_size, color, None);
                }
            }
            PostDraw::None => {}
        }
    }
}

#[inline]
fn contains_point(pos: Vec2, size: Vec2, point: Vec2) -> bool {
    pos.x <= point.x && pos.y <= point.y && point.x <= pos.x + size.x && point.y <= pos.y + size.y
}

#[cfg(test)]
mod tests {
    use glam::Vec2;

    use super::*;
    use crate::input::KeyboardButton;
    use crate::ui::hmgui::{TextAlignment, TextData, TextStyle};

    /// How many background panels `widget` draws.
    fn backgrounds(widget: &HmGuiWidget) -> usize {
        let mut ui = UIRenderer::empty();
        ui.begin_layer(Vec2::ZERO, Vec2::splat(100.0), false);
        widget.draw_background(&mut ui, Vec2::ZERO, Vec2::splat(10.0));
        ui.current_layer_panels()
    }

    #[test]
    fn only_a_visible_background_colour_draws_a_panel() {
        let mut widget = HmGuiWidget::new(None, WidgetItem::Rect);
        // Transparent by default, at full opacity: nothing to see
        assert_eq!(backgrounds(&widget), 0);
        widget.set_opacity(0.5);
        assert_eq!(backgrounds(&widget), 0);

        widget.set_background_color(&Color::new(0.1, 0.2, 0.3, 0.8));
        assert_eq!(backgrounds(&widget), 1);
        // A clear inside still has its shadow
        widget.set_opacity(0.0);
        assert_eq!(backgrounds(&widget), 1);
    }

    fn make_text_data(text: &str) -> TextData {
        TextData::new(
            text,
            &TextStyle::default(),
            &Color::WHITE,
            &Color::WHITE,
            TextAlignment::Start,
            false,
        )
    }

    fn key_chord(modifier: KeyboardButton, key: KeyboardButton) -> Input {
        let mut input = Input::default();
        input.keyboard_state_mut().update(modifier, true);
        input.keyboard_state_mut().update(key, true);
        input
    }

    fn layout_single_text_view(
        gui: &mut HmGui,
        r: &mut Renderer,
        td: &mut TextData,
        editable: bool,
        focused: bool,
        input: &Input,
    ) {
        gui.begin_gui(400.0, 200.0);
        gui.text_view(td, editable);
        gui.set_focus(focused);
        gui.end_gui(r, input);
        if editable {
            let root = gui.root();
            let first_child = gui
                .widget(root)
                .get_container_item()
                .first_child
                .expect("Root should have text_view child");
            let hash = gui.widget(first_child).hash;
            let text_view = gui
                .data_mut(hash)
                .text_view
                .as_mut()
                .expect("Text view data was not set");
            text_view.update_source(td);
        }
    }

    #[test]
    fn unfocused_read_only_and_idle_focused_textviews_skip_clipboard_ipc() {
        let mut r = Renderer::without_gpu();
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("preserved-clipboard");

        let paste = key_chord(KeyboardButton::ControlLeft, KeyboardButton::V);
        let copy = key_chord(KeyboardButton::ControlLeft, KeyboardButton::C);
        let cut = key_chord(KeyboardButton::ControlLeft, KeyboardButton::X);

        // Unfocused editable widget: no reads or writes even on edit shortcuts
        let mut td = make_text_data("hello");
        td.set_selection(0, 5);
        for input in [&Input::default(), &paste, &copy, &cut] {
            layout_single_text_view(&mut gui, &mut r, &mut td, true, false, input);
        }
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(gui.test_clipboard(), Some("preserved-clipboard"));
        assert_eq!(td.text(), "hello");

        // Focused read-only widget: no reads or writes even on edit shortcuts
        let mut ro_td = make_text_data("readonly");
        ro_td.set_selection(0, 8);
        for input in [&Input::default(), &paste, &copy, &cut] {
            layout_single_text_view(&mut gui, &mut r, &mut ro_td, false, true, input);
        }
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(gui.test_clipboard(), Some("preserved-clipboard"));

        // Idle focused editable widget: no reads or writes
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &Input::default());
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 0);
    }

    #[test]
    fn focused_editable_textview_pastes_on_ctrl_v_and_shift_insert() {
        let mut r = Renderer::without_gpu();
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("World");

        let mut td = make_text_data("Hello ");
        td.set_cursor_pos(6);
        let ctrl_v = key_chord(KeyboardButton::ControlLeft, KeyboardButton::V);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &ctrl_v);

        assert_eq!(gui.clipboard_read_count(), 1);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(td.text(), "Hello World");

        gui.reset_clipboard_counts();
        gui.set_test_clipboard("!");
        let shift_ins = key_chord(KeyboardButton::ShiftLeft, KeyboardButton::Insert);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &shift_ins);

        assert_eq!(gui.clipboard_read_count(), 1);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(td.text(), "Hello World!");
    }

    #[test]
    fn focused_editable_textview_copies_and_cuts_only_with_selection() {
        let mut r = Renderer::without_gpu();
        let copy = key_chord(KeyboardButton::ControlLeft, KeyboardButton::C);
        let cut = key_chord(KeyboardButton::ControlLeft, KeyboardButton::X);

        // Cursor without selection: no clipboard reads or writes
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("initial");
        let mut td = make_text_data("abcdef");
        td.set_cursor_pos(3);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &copy);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &cut);
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(gui.test_clipboard(), Some("initial"));

        // Ctrl+C with selection: 0 reads, 1 write, text unchanged
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("initial");
        let mut td = make_text_data("abcdef");
        td.set_selection(1, 4);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &copy);
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 1);
        assert_eq!(gui.test_clipboard(), Some("bcd"));
        assert_eq!(td.text(), "abcdef");

        // Ctrl+X with selection: 0 reads, 1 write, selection removed
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("initial");
        let mut td = make_text_data("abcdef");
        td.set_selection(2, 5);
        layout_single_text_view(&mut gui, &mut r, &mut td, true, true, &cut);
        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 1);
        assert_eq!(gui.test_clipboard(), Some("cde"));
        assert_eq!(td.text(), "abf");
    }

    #[test]
    fn multiple_visible_unfocused_textviews_perform_zero_clipboard_ipc() {
        let mut r = Renderer::without_gpu();
        let mut gui = HmGui::new(&mut r, 1.0);
        gui.set_test_clipboard("existing-os-clipboard");

        let input = Input::default();
        let mut td1 = make_text_data("Iron Ore");
        let mut td2 = make_text_data("100");
        let mut td3 = make_text_data("2500");

        for _ in 0..10 {
            gui.begin_gui(800.0, 600.0);
            gui.begin_vertical_container();
            gui.text_view(&mut td1, true);
            gui.text_view(&mut td2, true);
            gui.text_view(&mut td3, true);
            gui.end_container();
            gui.end_gui(&mut r, &input);
        }

        assert_eq!(gui.clipboard_read_count(), 0);
        assert_eq!(gui.clipboard_write_count(), 0);
        assert_eq!(gui.test_clipboard(), Some("existing-os-clipboard"));
    }

    #[test]
    fn get_container_item_mut_returns_mutable_container() {
        let mut widget = HmGuiWidget::new(None, WidgetItem::Container(HmGuiContainer::default()));
        {
            let container = widget.get_container_item_mut();
            container.spacing = 12.5;
            container.clip = false;
        }
        let container = widget.get_container_item();
        assert_eq!(container.spacing, 12.5);
        assert!(!container.clip);
    }

    #[test]
    #[should_panic(expected = "Expected container but was: Rect")]
    fn get_container_item_mut_panics_for_non_container() {
        let mut widget = HmGuiWidget::new(None, WidgetItem::Rect);
        let _ = widget.get_container_item_mut();
    }

    #[test]
    #[ignore]
    fn bench_three_visible_textviews_1000_frames() {
        let mut r = Renderer::without_gpu();
        let mut gui = HmGui::new(&mut r, 1.0);
        // Seed OS clipboard if available so unfocused write-back is exercised on real X11
        gui.clipboard_set_text("existing-os-clipboard".into());
        gui.reset_clipboard_counts();

        let input = Input::default();
        let mut td1 = make_text_data("Iron Ore");
        let mut td2 = make_text_data("100");
        let mut td3 = make_text_data("2500");

        let start = std::time::Instant::now();
        for _ in 0..1000 {
            gui.begin_gui(800.0, 600.0);
            gui.begin_vertical_container();
            gui.text_view(&mut td1, true);
            gui.text_view(&mut td2, true);
            gui.text_view(&mut td3, true);
            gui.end_container();
            gui.end_gui(&mut r, &input);
        }
        let elapsed = start.elapsed();

        println!(
            "BENCHMARK: frames=1000 textviews=3 reads={} writes={} elapsed_ms={:.3}",
            gui.clipboard_read_count(),
            gui.clipboard_write_count(),
            elapsed.as_secs_f64() * 1000.0,
        );
    }
}
