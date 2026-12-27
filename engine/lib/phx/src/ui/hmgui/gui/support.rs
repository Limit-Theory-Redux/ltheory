//! The parts of [`HmGui`] that Lua doesn't call: construction, the clipboard,
//! the scale, the widget tree (layers, containers, the last widget), widget
//! data and the mouse-over check. The Lua API is in `gui.rs`.

use std::collections::HashMap;

use arboard::Clipboard;
use tracing::warn;

use super::*;
use crate::rf::Rf;
use crate::system::Hash;

impl HmGui {
    pub fn new(r: &mut Renderer, scale_factor: f64) -> Self {
        Self {
            renderer: UIRenderer::new(r),
            screen_size: Default::default(),
            scale_factor,
            layers: vec![],
            layer_index: UNDEFINED_LAYER_INDEX,
            data: HashMap::with_capacity(128),
            mouse_over_widget_hash: [0; 2],
            focus_pos: Vec2::ZERO,
            active_widget: None,
            looks: HmGuiLooks::new(),
            scaled_fonts: HashMap::new(),
            clipboard: Clipboard::new()
                .inspect_err(|err| warn!("Cannot create clipboard. Error: {err}"))
                .ok(),
        }
    }

    pub fn clipboard_get_text(&mut self) -> String {
        self.clipboard
            .as_mut()
            .and_then(|clipboard| clipboard.get_text().ok())
            .unwrap_or_default()
    }

    pub fn clipboard_set_text(&mut self, text: String) {
        if let Some(clipboard) = self.clipboard.as_mut() {
            if let Err(err) = clipboard.set_text(text) {
                warn!("Cannot set clipboard text. Error: {err}");
            }
        }
    }

    pub fn screen_size(&self) -> Vec2 {
        self.screen_size
    }

    pub fn scale_factor(&self) -> f64 {
        self.scale_factor
    }

    pub fn set_scale_factor(&mut self, scale_factor: f64) {
        self.scale_factor = scale_factor;
    }

    /// `font` at `scale` times its size, rounded to whole pixels per em:
    /// loaded the first time, then kept.
    pub(in crate::ui::hmgui) fn scaled_font(
        &mut self,
        r: &mut Renderer,
        font: &Font,
        scale: f32,
    ) -> Font {
        let size = (font.size() * scale).round().max(1.0) as u32;
        if size as f32 == font.size() {
            return font.clone();
        }

        self.scaled_fonts
            .entry((font.name(), size))
            .or_insert_with(|| Font::load(r, &font.name(), size))
            .clone()
    }

    /// The UI scale of a widget of the current layer: its own `set_scale`
    /// times its parents' and the layer's.
    pub(super) fn scale_of(&self, widget_rf: &Rf<HmGuiWidget>) -> f32 {
        let mut scale = self.layers[self.layer_index].scale;
        let mut next = Some(widget_rf.clone());
        while let Some(widget_rf) = next {
            let widget = widget_rf.as_ref();
            scale *= widget.own_scale;
            // The layer's tree holds every widget's parent while it is built: a parent that is
            // gone is a bug, as it is in `end_container`, not the end of the walk.
            next = widget.parent.as_ref().map(|parent| {
                parent
                    .upgrade()
                    .expect("a widget's parent outlives it while its layer is built")
            });
        }
        scale
    }

    /// The base layer's root widget. Usable both mid-construction (where it
    /// matches the current layer while no nested layer has been begun) and
    /// after `end_gui` (where `layer_index` has been reset to
    /// [`UNDEFINED_LAYER_INDEX`] but the base layer at index 0 still holds
    /// the fully laid-out tree).
    #[inline]
    pub fn root(&self) -> Rf<HmGuiWidget> {
        let index = if self.layer_index == UNDEFINED_LAYER_INDEX {
            0
        } else {
            self.layer_index
        };
        self.layers[index].root.clone()
    }

    /// The root widget of a layer (0 = the base layer), for the layout tests
    /// (`mod tests`).
    #[cfg(test)]
    pub(in crate::ui::hmgui) fn layer_root(&self, index: usize) -> Rf<HmGuiWidget> {
        self.layers[index].root.clone()
    }

    /// The hash of the current container, which the layer begun in it is numbered by.
    pub(super) fn container_hash(&self) -> u64 {
        if self.layer_index == UNDEFINED_LAYER_INDEX {
            Hash::fnv64_init()
        } else {
            self.container().as_ref().hash
        }
    }

    /// The hash of a new layer's root. A widget is known by its place in the tree, so each layer counts
    /// from a root of its own: otherwise a row of a dropdown list is the same widget as the one at its
    /// place on the page, and the mouse over the row is over both. It comes from `anchor`, the widget the
    /// layer is begun at, not from the number of layers before it: a tooltip or a list opening elsewhere
    /// keeps what the layer's widgets remember (scrolling, focus).
    pub(super) fn layer_hash(&self, anchor: u64) -> u64 {
        if self.layers.is_empty() {
            return Hash::fnv64_init();
        }
        let base = Hash::fnv64_incremental(anchor, b"layer");
        let mut nth = 0u32;
        loop {
            let hash = Hash::fnv64_incremental(base, &nth.to_le_bytes());
            if self
                .layers
                .iter()
                .all(|layer| layer.root.as_ref().hash != hash)
            {
                return hash;
            }
            nth += 1;
        }
    }

    #[inline]
    pub fn container(&self) -> Rf<HmGuiWidget> {
        self.layers[self.layer_index].container.clone()
    }

    /// The UI scale of the current container (1 before the first layer).
    pub(super) fn current_scale(&self) -> f32 {
        if self.layer_index == UNDEFINED_LAYER_INDEX {
            1.0
        } else {
            self.scale_of(&self.container())
        }
    }

    #[inline]
    pub fn set_container(&mut self, container: Rf<HmGuiWidget>) {
        self.layers[self.layer_index].container = container;
    }

    #[inline]
    pub fn last(&self) -> Rf<HmGuiWidget> {
        self.layers[self.layer_index].last.clone()
    }

    #[inline]
    pub fn set_last(&mut self, last: Rf<HmGuiWidget>) {
        self.layers[self.layer_index].last = last;
    }

    #[inline]
    pub fn mouse_over_widget_hash(&self) -> u64 {
        self.mouse_over_widget_hash[FocusType::Mouse as usize]
    }

    /// Add a new widget into the current container.
    pub(super) fn init_widget(&mut self, item: WidgetItem) -> Rf<HmGuiWidget> {
        let parent_rf = self.container();
        let mut parent = parent_rf.as_mut();
        let parent_hash = parent.hash;
        let parent_container = parent.get_container_item_mut();

        parent_container.children_hash = (parent_container.children_hash).wrapping_add(1);

        let mut widget = HmGuiWidget::new(Some(parent_rf.downgrade()), item);

        widget.hash = Hash::fnv64_incremental(
            parent_hash,
            parent_container.children_hash.to_le_bytes().as_slice(),
        );

        let widget_rf = Rf::new(widget);

        parent_container.children.push(widget_rf.clone());

        self.set_last(widget_rf.clone());

        widget_rf.clone()
    }

    /// Add a shape widget (`annulus`, `circle`, `line`, `point`, `ring`,
    /// `triangle`, `wedge`, and the strokes).
    pub(super) fn shape(&mut self, kind: HmGuiShapeKind, color: &Color, glow: bool) {
        let item = HmGuiShape::new(kind, *color, glow);
        let _ = self.init_widget(WidgetItem::Shape(item));
    }

    /// Change the last widget (the one just added, or the container just begun).
    pub(super) fn with_last(&self, f: impl FnOnce(&mut HmGuiWidget)) {
        f(&mut self.last().as_mut());
    }

    /// Change the current container.
    pub(super) fn with_container(&self, f: impl FnOnce(&mut HmGuiContainer)) {
        f(self.container().as_mut().get_container_item_mut());
    }

    /// Change the last widget if it is a stroke (`what` names the caller in
    /// the warning when it is not).
    pub(super) fn with_last_stroke(&self, what: &str, f: impl FnOnce(&mut HmGuiShape)) {
        let last = self.last();
        let mut widget = last.as_mut();

        match &mut widget.item {
            WidgetItem::Shape(shape) if shape.kind.is_stroke() => f(shape),
            _ => warn!("{what}: the last widget is not a stroke"),
        }
    }

    /// Change the last widget if it is an image (`what` names the caller in
    /// the warning when it is not).
    pub(super) fn with_last_image(&self, what: &str, f: impl FnOnce(&mut HmGuiImage)) {
        let last = self.last();
        let mut widget = last.as_mut();

        match &mut widget.item {
            WidgetItem::Image(image) => f(image),
            _ => warn!("{what}: the last widget is not an image"),
        }
    }

    /// Change the last widget if it is a text (`what` names the caller in the
    /// warning when it is not).
    pub(super) fn with_last_text(&self, what: &str, f: impl FnOnce(&mut HmGuiText)) {
        let last = self.last();
        let mut widget = last.as_mut();

        match &mut widget.item {
            WidgetItem::Text(text) => f(text),
            _ => warn!("{what}: the last widget is not a text"),
        }
    }

    /// Get persistent readonly data of the widget by its hash if exists.
    pub fn data(&self, widget_hash: u64) -> Option<&HmGuiData> {
        self.data.get(&widget_hash)
    }

    /// Get persistent mutable data of the widget by its hash.
    /// Add new data entry if it doesn't exist.
    pub fn data_mut(&mut self, widget_hash: u64) -> &mut HmGuiData {
        self.data.entry(widget_hash).or_default()
    }

    /// Calculate if mouse is over the widget. Recursively iterate over container widgets.
    /// Setting mouse over hash at the end of the method guarantees that the last (top most) widget will get the mouse over flag set.
    /// `mouse` is in the layout's pixels of the widget's parent: a rotated or
    /// tilted widget (and what is in it) finds it back through its transform.
    // TODO: take in account container clipping
    pub(super) fn check_mouse_over(&mut self, widget_rf: Rf<HmGuiWidget>, mouse: Vec2) {
        let widget = widget_rf.as_ref();
        let Some(mouse) = widget.untransform(mouse) else {
            return; // the mouse can't be on its plane
        };
        let is_mouse_over = widget.contains_point(mouse);

        if let WidgetItem::Container(container) = &widget.item {
            if !container.clip || is_mouse_over {
                for widget_rf in container.children.iter().rev() {
                    self.check_mouse_over(widget_rf.clone(), mouse);
                }
            }
        }

        if !is_mouse_over {
            return;
        }

        for i in 0..self.mouse_over_widget_hash.len() {
            // we need `self.mouse_over_widget_hash[i] == 0` check here to prevent parent container to overwrite
            // mouse over child situation
            if widget.mouse_over[i] && self.mouse_over_widget_hash[i] == 0 {
                self.mouse_over_widget_hash[i] = widget.hash;
            }
        }
    }

    pub fn in_focus(&self, widget: &HmGuiWidget) -> bool {
        if let Some(hash) = self.active_widget {
            widget.hash == hash
        } else {
            false
        }
    }
}
