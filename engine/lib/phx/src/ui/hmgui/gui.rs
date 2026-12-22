use std::cell::RefCell;
use std::collections::HashMap;
use std::time::Instant;

use arboard::Clipboard;
use glam::*;
use tracing::warn;

use super::*;
use crate::input::*;
use crate::render::*;
use crate::system::*;

/// Number of frames an unused `HmGuiData` or `FitTextCache` entry is retained
/// before being pruned at the end of `end_gui`.
const DATA_PRUNE_GRACE_FRAMES: u64 = 2;

pub struct HmGui {
    pub(super) renderer: UIRenderer,

    screen_size: Vec2,
    scale_factor: f64,

    /// Flat capacity-retaining widget arena cleared on `begin_gui`.
    /// Wrapped in `RefCell` so `&self` FFI setters can mutate the last widget
    /// without changing `HmGui.lua`, while `&mut self` passes use zero-cost `get_mut()`.
    pub(super) widgets: RefCell<Vec<HmGuiWidget>>,

    layers: Vec<HmGuiLayer>,
    /// Current layer index in layers vector
    layer_index: usize,
    /// How opaque the panels begun now are (`set_group_alpha`)
    group_alpha: f32,

    /// Monotonic frame counter incremented in `begin_gui`.
    pub(super) frame_index: u64,
    data: HashMap<u64, HmGuiData>,
    mouse_over_widget_hash: [u64; 2],
    focus_pos: Vec2,
    pub(super) active_widget: Option<u64>,

    /// Bounded, frame-pruned cache and scratch buffers for `HmGuiText::fit`.
    pub(super) fit_text_cache: FitTextCache,

    /// Named stroke looks (`define_look`, `set_stroke_look`); they outlive
    /// frames.
    pub(super) looks: HmGuiLooks,

    /// Fonts at the sizes scaled texts are drawn at (`set_scale`), by name
    /// and pixels per em; they outlive frames.
    scaled_fonts: HashMap<String, HashMap<u32, Font>>,

    /// `None` when no clipboard backend is available, e.g. on a headless Linux CI runner
    /// without an X11/Wayland connection.
    clipboard: Option<Clipboard>,

    #[cfg(test)]
    clipboard_reads: usize,
    #[cfg(test)]
    clipboard_writes: usize,
    #[cfg(test)]
    test_clipboard: Option<String>,

    /// The text cursor's blink: the text view it is in, where it was, and
    /// when it last moved (it shows solid from then on, then blinks).
    caret: (u64, Vec2, Instant),
}

impl HmGui {
    pub fn new(r: &mut Renderer, scale_factor: f64) -> Self {
        Self {
            renderer: UIRenderer::new(r),
            screen_size: Default::default(),
            scale_factor,
            widgets: RefCell::new(Vec::with_capacity(256)),
            layers: vec![],
            layer_index: UNDEFINED_LAYER_INDEX,
            group_alpha: 1.0,
            frame_index: 0,
            data: HashMap::with_capacity(128),
            mouse_over_widget_hash: [0; 2],
            focus_pos: Vec2::ZERO,
            active_widget: None,
            fit_text_cache: FitTextCache::new(),
            looks: HmGuiLooks::new(),
            scaled_fonts: HashMap::new(),
            clipboard: Clipboard::new()
                .inspect_err(|err| warn!("Cannot create clipboard. Error: {err}"))
                .ok(),
            #[cfg(test)]
            clipboard_reads: 0,
            #[cfg(test)]
            clipboard_writes: 0,
            #[cfg(test)]
            test_clipboard: None,
            caret: (0, Vec2::ZERO, Instant::now()),
        }
    }

    /// Whether the text cursor of the text view `hash`, at `pos`, shows this
    /// frame: solid for a moment after it moves (or the view gains focus),
    /// then on and off like a word processor's.
    pub(super) fn caret_shown(&mut self, hash: u64, pos: Vec2) -> bool {
        const BLINK_MS: u128 = 530;
        let now = Instant::now();
        if self.caret.0 != hash || self.caret.1 != pos {
            self.caret = (hash, pos, now);
        }
        ((now - self.caret.2).as_millis() / BLINK_MS).is_multiple_of(2)
    }

    pub fn clipboard_get_text(&mut self) -> String {
        #[cfg(test)]
        {
            self.clipboard_reads += 1;
            if let Some(text) = &self.test_clipboard {
                return text.clone();
            }
        }

        self.clipboard
            .as_mut()
            .and_then(|clipboard| clipboard.get_text().ok())
            .unwrap_or_default()
    }

    pub fn clipboard_set_text(&mut self, text: String) {
        #[cfg(test)]
        {
            self.clipboard_writes += 1;
            if let Some(slot) = &mut self.test_clipboard {
                *slot = text;
                return;
            }
        }

        if let Some(clipboard) = self.clipboard.as_mut()
            && let Err(err) = clipboard.set_text(text)
        {
            warn!("Cannot set clipboard text. Error: {err}");
        }
    }

    #[cfg(test)]
    pub(crate) fn set_test_clipboard(&mut self, text: impl Into<String>) {
        self.test_clipboard = Some(text.into());
    }

    #[cfg(test)]
    pub(crate) fn test_clipboard(&self) -> Option<&str> {
        self.test_clipboard.as_deref()
    }

    #[cfg(test)]
    pub(crate) fn clipboard_read_count(&self) -> usize {
        self.clipboard_reads
    }

    #[cfg(test)]
    pub(crate) fn clipboard_write_count(&self) -> usize {
        self.clipboard_writes
    }

    #[cfg(test)]
    pub(crate) fn reset_clipboard_counts(&mut self) {
        self.clipboard_reads = 0;
        self.clipboard_writes = 0;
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
    pub(super) fn scaled_font(&mut self, r: &mut Renderer, font: &Font, scale: f32) -> Font {
        let size = (font.size() * scale).round().max(1.0) as u32;
        if size as f32 == font.size() {
            return font.clone();
        }

        let name_owned = {
            let name = font.name_ref();
            if let Some(scaled) = self
                .scaled_fonts
                .get(&*name)
                .and_then(|by_size| by_size.get(&size))
            {
                return scaled.clone();
            }
            name.to_owned()
        };

        let scaled = Font::load(r, &name_owned, size);
        self.scaled_fonts
            .entry(name_owned)
            .or_default()
            .insert(size, scaled.clone());
        scaled
    }

    /// The UI scale of a widget of the current layer: its own `set_scale`
    /// times its parents' and the layer's.
    fn scale_of(&self, widget_id: WidgetId) -> f32 {
        let widgets = self.widgets.borrow();
        let mut scale = self.layers[self.layer_index].scale;
        let mut next = Some(widget_id);
        while let Some(id) = next {
            let widget = &widgets[id.index()];
            scale *= widget.own_scale;
            next = widget.parent;
        }
        scale
    }

    /// The base layer's root widget. Usable both mid-construction (where it
    /// matches the current layer while no nested layer has been begun) and
    /// after `end_gui` (where `layer_index` has been reset to
    /// [`UNDEFINED_LAYER_INDEX`] but the base layer at index 0 still holds
    /// the fully laid-out tree).
    #[inline]
    pub(super) fn root(&self) -> WidgetId {
        let index = if self.layer_index == UNDEFINED_LAYER_INDEX {
            0
        } else {
            self.layer_index
        };
        self.layers[index].root
    }

    /// The root widget of a layer (0 = the base layer), for the layout tests.
    #[cfg(test)]
    pub(super) fn layer_root(&self, index: usize) -> WidgetId {
        self.layers[index].root
    }

    #[inline]
    pub(super) fn container(&self) -> WidgetId {
        self.layers[self.layer_index].container
    }

    /// The UI scale of the current container (1 before the first layer).
    /// How opaque a new layer begun now is: the widgets it is begun in,
    /// their alphas multiplied, or the group alpha at the top of the base
    /// layer.
    fn current_alpha(&self) -> f32 {
        if self.layer_index == UNDEFINED_LAYER_INDEX {
            return 1.0;
        }
        let container = self.container();
        if self.layer_index == 0 && container == self.layers[0].root {
            return self.group_alpha;
        }
        let widgets = self.widgets.borrow();
        let mut alpha = 1.0;
        let mut next = Some(container);
        while let Some(id) = next {
            let widget = &widgets[id.index()];
            alpha *= widget.alpha * widget.group_alpha;
            next = widget.parent;
        }
        alpha
    }

    /// The current layer's root widget.
    #[cfg(test)]
    pub(super) fn root_of_current_layer(&self) -> WidgetId {
        self.layers[self.layer_index].root
    }

    #[cfg(test)]
    pub(super) fn widget(&self, id: WidgetId) -> std::cell::Ref<'_, HmGuiWidget> {
        std::cell::Ref::map(self.widgets.borrow(), |widgets| &widgets[id.index()])
    }

    #[cfg(test)]
    pub(super) fn children_of(&self, id: WidgetId) -> Vec<WidgetId> {
        let widgets = self.widgets.borrow();
        let container = widgets[id.index()].get_container_item();
        let mut out = Vec::with_capacity(container.child_count as usize);
        let mut cur = container.first_child;
        while let Some(child_id) = cur {
            out.push(child_id);
            cur = widgets[child_id.index()].next_sibling;
        }
        out
    }

    #[cfg(test)]
    pub(super) fn widget_arena_len_and_capacity(&self) -> (usize, usize) {
        let widgets = self.widgets.borrow();
        (widgets.len(), widgets.capacity())
    }

    #[cfg(test)]
    pub(super) fn data_len(&self) -> usize {
        self.data.len()
    }

    #[cfg(test)]
    pub(super) fn active_widget_hash(&self) -> Option<u64> {
        self.active_widget
    }

    fn current_scale(&self) -> f32 {
        if self.layer_index == UNDEFINED_LAYER_INDEX {
            1.0
        } else {
            self.scale_of(self.container())
        }
    }

    #[inline]
    pub(super) fn set_container(&mut self, container: WidgetId) {
        self.layers[self.layer_index].container = container;
    }

    #[inline]
    pub(super) fn last(&self) -> WidgetId {
        self.layers[self.layer_index].last
    }

    #[inline]
    pub(super) fn set_last(&mut self, last: WidgetId) {
        self.layers[self.layer_index].last = last;
    }

    #[inline]
    pub fn mouse_over_widget_hash(&self) -> u64 {
        self.mouse_over_widget_hash[FocusType::Mouse as usize]
    }

    /// Allocate a root widget for a new layer in the flat arena.
    fn alloc_layer_root(&mut self, pos: Vec2, size: Vec2, group_alpha: f32) -> WidgetId {
        let mut widget = HmGuiWidget::new(None, WidgetItem::Container(Default::default()));
        widget.hash = Hash::fnv64_init();
        widget.pos = pos;
        widget.size = size;
        widget.inner_pos = pos;
        widget.inner_size = size;
        widget.group_alpha = group_alpha;

        let widgets = self.widgets.get_mut();
        let id = WidgetId::from_index(widgets.len());
        widgets.push(widget);
        id
    }

    /// Add a new widget into the current container.
    fn init_widget(&mut self, item: WidgetItem) -> WidgetId {
        let parent_id = self.container();
        let is_base_top = self.layer_index == 0 && parent_id == self.layers[0].root;
        let group_alpha = self.group_alpha;

        let widgets = self.widgets.get_mut();
        let (parent_hash, child_seq, prev_last) = {
            let parent = &mut widgets[parent_id.index()];
            let parent_hash = parent.hash;
            let parent_container = parent.get_container_item_mut();
            parent_container.children_hash = parent_container.children_hash.wrapping_add(1);
            (
                parent_hash,
                parent_container.children_hash,
                parent_container.last_child,
            )
        };

        let mut widget = HmGuiWidget::new(Some(parent_id), item);
        widget.prev_sibling = prev_last;
        widget.hash = Hash::fnv64_incremental(parent_hash, child_seq.to_le_bytes().as_slice());

        // At the top of the base layer: in the group alpha (a nested
        // layer's root carries it for what is in that layer)
        if is_base_top {
            widget.group_alpha = group_alpha;
        }

        let widget_id = WidgetId::from_index(widgets.len());
        widgets.push(widget);

        if let Some(prev_id) = prev_last {
            widgets[prev_id.index()].next_sibling = Some(widget_id);
        }

        let parent_container = widgets[parent_id.index()].get_container_item_mut();
        if parent_container.first_child.is_none() {
            parent_container.first_child = Some(widget_id);
        }
        parent_container.last_child = Some(widget_id);
        parent_container.child_count += 1;

        self.set_last(widget_id);

        widget_id
    }

    /// Add a shape widget (`annulus`, `circle`, `line`, `point`, `ring`,
    /// `triangle`, `wedge`, and the strokes).
    fn shape(&mut self, kind: HmGuiShapeKind, color: &Color, glow: bool) {
        let item = HmGuiShape::new(kind, *color, glow);
        let _ = self.init_widget(WidgetItem::Shape(item));
    }

    /// Change the last widget if it is a stroke (`what` names the caller in
    /// the warning when it is not).
    fn with_last_stroke(&self, what: &str, f: impl FnOnce(&mut HmGuiShape)) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        match &mut widget.item {
            WidgetItem::Shape(shape) if shape.kind.is_stroke() => f(shape),
            _ => warn!("{what}: the last widget is not a stroke"),
        }
    }

    /// Change the last widget if it is an image (`what` names the caller in
    /// the warning when it is not).
    fn with_last_image(&self, what: &str, f: impl FnOnce(&mut HmGuiImage)) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        match &mut widget.item {
            WidgetItem::Image(image) => f(image),
            _ => warn!("{what}: the last widget is not an image"),
        }
    }

    /// Change the last widget if it is a text (`what` names the caller in
    /// the warning when it is not).
    fn with_last_text(&self, what: &str, f: impl FnOnce(&mut HmGuiText)) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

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
    /// Add new data entry if it doesn't exist, stamping `last_used_frame`.
    pub fn data_mut(&mut self, widget_hash: u64) -> &mut HmGuiData {
        let entry = self.data.entry(widget_hash).or_default();
        entry.last_used_frame = self.frame_index;
        entry
    }

    /// Prune persistent state entries and `fit_text` cache entries that have not
    /// been used within [`DATA_PRUNE_GRACE_FRAMES`]. Clears `active_widget` if
    /// its hash is pruned.
    fn prune_stale_state(&mut self) {
        let frame_index = self.frame_index;
        let active = &mut self.active_widget;
        self.data.retain(|&hash, entry| {
            let keep = frame_index.saturating_sub(entry.last_used_frame) <= DATA_PRUNE_GRACE_FRAMES;
            if !keep && *active == Some(hash) {
                *active = None;
            }
            keep
        });
        self.fit_text_cache
            .prune(frame_index, DATA_PRUNE_GRACE_FRAMES);
    }

    /// Calculate if mouse is over the widget. Recursively iterate over container widgets.
    /// Setting mouse over hash at the end of the method guarantees that the last (top most) widget will get the mouse over flag set.
    // TODO: take in account container clipping
    fn check_mouse_over(&mut self, widget_id: WidgetId) {
        let (is_mouse_over, last_child, mouse_over, hash) = {
            let widget = &self.widgets.get_mut()[widget_id.index()];
            let is_mouse_over = widget.contains_point(self.focus_pos);
            let last_child = match &widget.item {
                WidgetItem::Container(container) if !container.clip || is_mouse_over => {
                    container.last_child
                }
                _ => None,
            };
            (is_mouse_over, last_child, widget.mouse_over, widget.hash)
        };

        let mut cur = last_child;
        while let Some(child_id) = cur {
            let prev = self.widgets.get_mut()[child_id.index()].prev_sibling;
            self.check_mouse_over(child_id);
            cur = prev;
        }

        if !is_mouse_over {
            return;
        }

        for (slot, &flag) in self
            .mouse_over_widget_hash
            .iter_mut()
            .zip(mouse_over.iter())
        {
            // we need `*slot == 0` check here to prevent parent container to overwrite
            // mouse over child situation
            if flag && *slot == 0 {
                *slot = hash;
            }
        }
    }

    #[allow(dead_code)]
    pub(super) fn in_focus(&self, widget: &HmGuiWidget) -> bool {
        if let Some(hash) = self.active_widget {
            widget.hash == hash
        } else {
            false
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl HmGui {
    /// Begin GUI declaration. Region is limited by [0, 0] - [sx, sy] rectangle.
    pub fn begin_gui(&mut self, sx: f32, sy: f32) {
        // Clear arena and layers while retaining backing Vec capacity across frames.
        self.widgets.get_mut().clear();
        self.layers.clear();
        self.frame_index = self.frame_index.wrapping_add(1);
        self.screen_size = Vec2::new(sx, sy);
        self.group_alpha = 1.0;

        self.begin_layer();
    }

    /// Finish GUI declaration, calculate hierarchy widgets sizes and layout.
    // TODO: do not calculate layout for the widgets that go out of the screen. If possible.
    #[bind(meta = false)]
    pub fn end_gui(&mut self, r: &mut Renderer, input: &Input) {
        Profiler::begin("HmGui_End");

        self.end_layer();
        assert_eq!(
            self.layer_index, UNDEFINED_LAYER_INDEX,
            "At least one beginLayer scope was not closed"
        );

        for i in 0..self.layers.len() {
            let layer = self.layers[i];

            if let HmGuiLayerLocation::Below(widget_id) = layer.location {
                // The widget is on an earlier layer, so it's laid out already (this
                // frame). The layer starts under its border box: margins don't count.
                let widgets = self.widgets.get_mut();
                let (box_pos, box_size) = {
                    let widget = &widgets[widget_id.index()];
                    (
                        widget.pos + widget.margin_lower,
                        widget.size - widget.margin_lower - widget.margin_upper,
                    )
                };

                let root = &mut widgets[layer.root.index()];
                root.pos = Vec2::new(box_pos.x, box_pos.y + box_size.y);
                root.inner_pos = root.pos;
                root.size = self.screen_size - root.pos; // rest of the screen
                root.inner_size = root.size;
            }

            self.apply_scale(layer.root, r, layer.scale);
            self.compute_size(layer.root, r);
            self.layout(layer.root, r, input);
        }

        self.focus_pos = input.mouse().position();
        self.mouse_over_widget_hash.fill(0);

        for i in (0..self.layers.len()).rev() {
            let root = self.layers[i].root;
            self.check_mouse_over(root);
        }

        self.prune_stale_state();

        Profiler::end();
    }

    /// Pass information about widgets to the renderer and draw them.
    // TODO: optimize - do not pass to the renderer widgets that are outside of the rendering region
    #[bind(meta = false)]
    pub fn draw(&mut self, r: &mut Renderer) {
        Profiler::begin("HmGui_Draw");

        self.renderer.begin(r);

        // In order: a later layer (a dropdown list, a tooltip) is drawn over the
        // earlier ones, as the mouse finds it first (`end_gui`).
        for i in 0..self.layers.len() {
            let root = self.layers[i].root;
            self.draw_widget(root);
        }

        self.renderer.end();

        self.renderer.draw(r);

        Profiler::end();
    }

    /// The blurred scene behind the UI, for the frosted backgrounds of the
    /// next `draw` (`set_backdrop_blur`): set each frame a scene is drawn,
    /// as it is forgotten after drawing. `image` is the scene's size or a
    /// fraction of it (it is stretched over the screen).
    pub fn set_backdrop(&mut self, image: &Tex2D) {
        self.renderer.set_backdrop(Some(image.clone()));
    }

    /// Begin a whole screen new layer on top of the current one.
    /// Position of the layer (top/left corner) will be [0, 0] and size will be a size of the screen set in [`HmGui::begin_gui`].
    /// All new elements will be added to this new layer.
    /// Each layer has its own separate layout system.
    pub fn begin_layer(&mut self) {
        let layer_index = self.layers.len();
        let scale = self.current_scale();
        let alpha = self.current_alpha();
        let root = self.alloc_layer_root(Vec2::ZERO, self.screen_size, alpha);
        let layer = HmGuiLayer::new_fixed(self.layer_index, root, scale);

        self.layers.push(layer);
        self.layer_index = layer_index;
    }

    /// Begin a new layer on top of the current one at specified position.
    /// The size of new layer will bw up to the screen borders.
    /// All new elements will be added to this new layer.
    /// Each layer has its own separate layout system.
    pub fn begin_layer_at_pos(&mut self, pos: Vec2) {
        let layer_index = self.layers.len();
        // TODO: process situation when position is outside of the screen.
        let scale = self.current_scale();
        let alpha = self.current_alpha();
        let root = self.alloc_layer_root(pos, self.screen_size - pos, alpha);
        let layer = HmGuiLayer::new_fixed(self.layer_index, root, scale);

        self.layers.push(layer);
        self.layer_index = layer_index;
    }

    /// Begin a new layer below the latest element of the current layer.
    /// Position and size of the new layer will be calculated after layouting of the previous layer.
    /// All new elements will be added to this new layer.
    /// Each layer has its own separate layout system.
    pub fn begin_layer_below(&mut self) {
        let widget = self.last();

        let layer_index = self.layers.len();
        let scale = self.scale_of(widget);
        let alpha = self.current_alpha();
        let root = self.alloc_layer_root(Vec2::ZERO, Vec2::ZERO, alpha);
        let layer = HmGuiLayer::new_below(self.layer_index, root, widget, scale);

        self.layers.push(layer);
        self.layer_index = layer_index;
    }

    /// Close current layer and return to the previous one.
    pub fn end_layer(&mut self) {
        assert_ne!(
            self.layer_index, UNDEFINED_LAYER_INDEX,
            "Unmatched endLayer scope"
        );

        self.layer_index = self.layers[self.layer_index].prev_index;
    }

    /// Start a new container with a specified layout.
    fn begin_container(&mut self, layout: LayoutType) {
        let container = HmGuiContainer {
            layout,
            ..Default::default()
        };

        let widget_id = self.init_widget(WidgetItem::Container(container));

        self.set_container(widget_id);
    }

    /// Starts stack container.
    /// Equivalent to: Gui:beginContainer(GuiLayoutType.Stack)
    pub fn begin_stack_container(&mut self) {
        self.begin_container(LayoutType::Stack);
    }

    /// Starts horizontal container.
    /// Equivalent to: Gui:beginContainer(GuiLayoutType.Horizontal)
    pub fn begin_horizontal_container(&mut self) {
        self.begin_container(LayoutType::Horizontal);
    }

    /// Starts vertical container.
    /// Equivalent to: Gui:beginContainer(GuiLayoutType.Vertical)
    pub fn begin_vertical_container(&mut self) {
        self.begin_container(LayoutType::Vertical);
    }

    /// Closes container started with one of `Gui:beginContainer()` calls.
    pub fn end_container(&mut self) {
        let current = self.container();
        self.set_last(current);

        // We always have a parent since we don't call end_container for root
        let Some(parent) = self.widgets.get_mut()[current.index()].parent else {
            unreachable!()
        };

        self.set_container(parent);
    }

    /// Update current container offset.
    /// Return offset value.
    pub fn update_container_offset(&mut self, offset: Vec2) -> Vec2 {
        let widget_id = self.container();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let clamped_offset = {
            let data = self.data_mut(hash);
            data.offset = data.offset.clamp(Vec2::ZERO, offset);
            data.offset
        };

        let container = self.widgets.get_mut()[widget_id.index()].get_container_item_mut();
        container.offset = -clamped_offset;

        clamped_offset
    }

    /// Return last element size calculated in the previous frame.
    pub fn element_size(&mut self) -> Vec2 {
        let widget_id = self.last();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let data = self.data_mut(hash);

        data.size
    }

    /// Return current container element size calculated in the previous frame.
    pub fn container_size(&mut self) -> Vec2 {
        let widget_id = self.container();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let data = self.data_mut(hash);

        data.size
    }

    /// Return current container element size calculated in the previous frame.
    pub fn container_min_size(&mut self) -> Vec2 {
        let widget_id = self.container();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let data = self.data_mut(hash);

        data.min_size
    }

    /// Return current container position (top-left) calculated in the previous frame.
    pub fn container_pos(&mut self) -> Vec2 {
        let widget_id = self.container();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let data = self.data_mut(hash);

        data.pos
    }

    /// The UI scale of the current container (`set_scale`: its own times the
    /// scales of the containers around it), screen pixels per design pixel.
    /// Known while the GUI is built, unlike the sizes above. Divide what HmGui
    /// reports in screen pixels (`container_size`, `element_size`, the mouse)
    /// by it to size a widget inside the container from it.
    pub fn container_scale(&self) -> f32 {
        self.current_scale()
    }

    /// Update current element minimum size.
    pub fn update_element_offset(&mut self, offset: Vec2) {
        let widget_id = self.last();
        let hash = self.widgets.get_mut()[widget_id.index()].hash;
        let data = self.data_mut(hash);

        data.offset -= offset;
    }

    /// Add an image, stretched to fill the widget.
    pub fn image(&mut self, image: &mut Tex2D) {
        let image_item = HmGuiImage::new(image.clone(), HmGuiImageLayout::Fit);

        let _ = self.init_widget(WidgetItem::Image(image_item));
    }

    /// Multiply the last image's texels by `color`: a white image takes the
    /// colour as its own, and the colour's alpha fades it. White (the
    /// default) draws the image as it is.
    pub fn set_image_color(&self, color: &Color) {
        self.with_last_image("setImageColor", |image| image.color = *color);
    }

    /// Sample the last image bilinearly between mip levels instead of
    /// taking the nearest texel, for an image drawn smaller or larger than
    /// its texture (an icon). Smaller only looks smooth when the texture
    /// has mip levels (`Tex2D:genMipmap` on a texture created with them).
    pub fn set_image_smooth(&self, smooth: bool) {
        self.with_last_image("setImageSmooth", |image| image.smooth = smooth);
    }

    pub fn rect(&mut self) {
        let _ = self.init_widget(WidgetItem::Rect);
    }

    /// Add a ring band (annulus), centred in the widget: its outer diameter
    /// is the widget's smaller side and it is `thickness` pixels wide,
    /// inwards. Nothing is drawn at thickness 0.
    ///
    /// Shapes draw over rects and under texts. `glow` draws additive
    /// (brightens only, with a soft halo) instead of alpha blended; any glow
    /// reaches past the widget's edge.
    pub fn annulus(&mut self, color: &Color, thickness: f32, glow: bool) {
        self.shape(HmGuiShapeKind::Annulus { thickness }, color, glow);
    }

    /// Add a filled circle with a soft edge, centred in the widget, as wide
    /// as the widget's smaller side. `glow`: see `annulus`.
    pub fn circle(&mut self, color: &Color, glow: bool) {
        self.shape(HmGuiShapeKind::Circle, color, glow);
    }

    /// Add a point of light: a small bright core in the widget's centre
    /// whose soft glow fills the widget. `glow`: see `annulus`.
    pub fn point(&mut self, color: &Color, glow: bool) {
        self.shape(HmGuiShapeKind::Point, color, glow);
    }

    /// Add a thin circle line, centred in the widget, as wide as the
    /// widget's smaller side. `glow`: see `annulus`.
    pub fn ring(&mut self, color: &Color, glow: bool) {
        self.shape(HmGuiShapeKind::Ring, color, glow);
    }

    /// Add a piece of a ring band (wedge), centred in the widget: its outer
    /// diameter is the widget's smaller side, it is `thickness` pixels deep,
    /// inwards, and it runs from `start` to `start + sweep` degrees, where 0
    /// is up and angles grow clockwise (like CSS `conic-gradient`). Nothing
    /// is drawn at thickness or sweep 0. `glow`: see `annulus`.
    ///
    /// Wedges of one widget size stacked in one container share a centre,
    /// so each piece of an arc can be its own widget.
    pub fn wedge(&mut self, color: &Color, thickness: f32, start: f32, sweep: f32, glow: bool) {
        self.shape(
            HmGuiShapeKind::Wedge {
                thickness,
                start,
                sweep,
            },
            color,
            glow,
        );
    }

    /// Add a filled triangle with soft edges. Its corners are fractions of
    /// the widget: (0, 0) is the top left, (1, 1) the bottom right (like CSS
    /// `clip-path: polygon()`). A point at the left middle:
    /// `triangle(c, 1, 0, 0, 0.5, 1, 1, false)`. `glow`: see `annulus`.
    #[allow(clippy::too_many_arguments)]
    pub fn triangle(
        &mut self,
        color: &Color,
        x1: f32,
        y1: f32,
        x2: f32,
        y2: f32,
        x3: f32,
        y3: f32,
        glow: bool,
    ) {
        let points = [Vec2::new(x1, y1), Vec2::new(x2, y2), Vec2::new(x3, y3)];
        self.shape(HmGuiShapeKind::Triangle { points }, color, glow);
    }

    /// Add a thin line from (`x1`, `y1`) to (`x2`, `y2`), fractions of the
    /// widget as in `triangle`. Across the middle: `line(c, 0, 0.5, 1, 0.5,
    /// false)`. `glow`: see `annulus`.
    pub fn line(&mut self, color: &Color, x1: f32, y1: f32, x2: f32, y2: f32, glow: bool) {
        let (from, to) = (Vec2::new(x1, y1), Vec2::new(x2, y2));
        self.shape(HmGuiShapeKind::Line { from, to }, color, glow);
    }

    /// Fade the last shape (annulus, circle, point, ring or wedge) by
    /// direction: fully drawn within `visible` degrees of `centre`, gone
    /// beyond `gone` degrees, smooth in between (0 = up, clockwise, measured
    /// from the shape's centre). Shapes that share a centre and a fade fade
    /// as one, like the pieces of a curved tape.
    pub fn set_shape_fade(&self, centre: f32, visible: f32, gone: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        match &mut widget.item {
            WidgetItem::Shape(shape) if shape.kind.is_round() => {
                shape.fade = Some(HmGuiShapeFade {
                    centre,
                    visible,
                    gone,
                });
            }
            _ => warn!("setShapeFade: the last widget is not a round shape"),
        }
    }

    /// Add a bendable stroke from (`x1`, `y1`) to (`x2`, `y2`), fractions of
    /// the widget as in `triangle`, bent `bend` degrees on the way (positive
    /// curves clockwise; below a full turn, since at 360 degrees the ends
    /// meet and the circle's size is unknown), `thickness` pixels wide.
    /// A bend of 0 is a straight line.
    ///
    /// Strokes draw with the plain `stroke` look (a line in its colour)
    /// until `setStrokeLook` names another; `setStrokeDash`,
    /// `setStrokeRoundCaps` and `setStrokeFade` change the last one. Like
    /// the other shapes they draw over rects and under texts, and glow
    /// reaches past the widget's edge.
    #[allow(clippy::too_many_arguments)]
    pub fn stroke_between(
        &mut self,
        color: &Color,
        x1: f32,
        y1: f32,
        x2: f32,
        y2: f32,
        bend: f32,
        thickness: f32,
    ) {
        let form = HmGuiStrokeForm::Between {
            from: Vec2::new(x1, y1),
            to: Vec2::new(x2, y2),
            bend,
            thickness,
        };
        self.shape(HmGuiShapeKind::Stroke(form), color, false);
    }

    /// Add a bendable stroke that starts at (`x`, `y`), a fraction of the
    /// widget, leaves in `direction` degrees (0 = up, clockwise) and is
    /// `length` pixels long, turning `bend` degrees in all (positive =
    /// clockwise): bending curls it up with its length kept, and 360 closes
    /// it into a circle. `thickness` and the rest: see `strokeBetween`.
    #[allow(clippy::too_many_arguments)]
    pub fn stroke_bent(
        &mut self,
        color: &Color,
        x: f32,
        y: f32,
        direction: f32,
        length: f32,
        bend: f32,
        thickness: f32,
    ) {
        let form = HmGuiStrokeForm::Bent {
            start: Vec2::new(x, y),
            direction,
            length,
            bend,
            thickness,
        };
        self.shape(HmGuiShapeKind::Stroke(form), color, false);
    }

    /// Add a stroke around the widget's centre, its middle line on the circle
    /// as wide as the widget's smaller side, from `start` to `start + sweep`
    /// degrees (0 = up, clockwise; negative sweeps go counter-clockwise; 360
    /// is a full circle), `thickness` pixels wide. Arcs of one widget size
    /// stacked in one container share their middle line whatever their
    /// thickness. It is a round shape, so `setShapeFade` works on it too.
    /// The rest: see `strokeBetween`.
    pub fn arc(&mut self, color: &Color, thickness: f32, start: f32, sweep: f32) {
        let form = HmGuiStrokeForm::Arc {
            start,
            sweep,
            thickness,
        };
        self.shape(HmGuiShapeKind::Stroke(form), color, false);
    }

    /// Dash the last stroke (or annulus, ring, wedge, line): `dash` pixels
    /// drawn, then `gap` pixels left out, the pattern shifted back by `phase`
    /// pixels (like SVG's `stroke-dashoffset`; animate it to make the dashes
    /// run). Lengths are along the stroke's middle; round caps add half the
    /// thickness to both ends of each dash, so `dash` 0 with round caps
    /// makes dots. A `gap` of 0 is solid again.
    pub fn set_stroke_dash(&self, dash: f32, gap: f32, phase: f32) {
        self.with_last_stroke("setStrokeDash", |shape| {
            shape.stroke.dash = StrokeDash::new(dash, gap, phase);
        });
    }

    /// Round ends (half circles, also on every dash) on the last stroke
    /// instead of flat ones. Lines have round ends to begin with.
    pub fn set_stroke_round_caps(&self, round: bool) {
        self.with_last_stroke("setStrokeRoundCaps", |shape| {
            shape.stroke.round_caps = Some(round);
        });
    }

    /// Round the corners of the last stroke's flat ends (and of its dashes)
    /// by `radius` pixels, at most half its thickness. Wedges have 2 to
    /// begin with; 0 makes them sharp.
    pub fn set_stroke_corner_radius(&self, radius: f32) {
        self.with_last_stroke("setStrokeCornerRadius", |shape| {
            shape.stroke.corner = Some(radius.max(0.0));
        });
    }

    /// Fade the last stroke along its length: fully drawn within `visible`
    /// pixels of the point `centre` pixels from its start, gone beyond
    /// `gone`, smooth in between. Replaces a `setShapeFade` window.
    pub fn set_stroke_fade(&self, centre: f32, visible: f32, gone: f32) {
        self.with_last_stroke("setStrokeFade", |shape| {
            shape.stroke.fade = Some(StrokeFade::along(centre, visible, gone));
        });
    }

    /// Draw the last stroke with the look called `look` (see `defineLook`).
    /// A name not defined yet gets the default values until it is.
    pub fn set_stroke_look(&mut self, look: &str) {
        let (id, created) = self.looks.get_or_insert(look);
        if created {
            warn!("setStrokeLook: look '{look}' is not defined yet; it draws as a plain stroke");
        }
        self.with_last_stroke("setStrokeLook", |shape| shape.stroke.look = Some(id));
    }

    /// Set one look value for the last stroke only, on top of its look (for
    /// example a glow that pulses on one element). `param` is one of `core`,
    /// `coreWidth`, `glow`, `glowWidth`, `boost`, `shade`, `halo`, `haloWidth`
    /// (see `defineLook`).
    pub fn set_stroke_look_param(&self, param: &str, value: f32) {
        match look_param_slot(param) {
            Ok(slot) => self.with_last_stroke("setStrokeLookParam", |shape| {
                shape.stroke.overrides[slot] = Some(value);
            }),
            Err(e) => warn!("setStrokeLookParam: {e}"),
        }
    }

    /// (Re)define the look called `look` with the default values: set what
    /// differs with `setLookParam` (`UICore.Look.define` does both). Looks
    /// outlive frames, so define them once; every stroke that uses one
    /// follows when it changes. The built-in looks `annulus`, `ring`,
    /// `wedge`, `line` and their `*Glow` twins are what those calls draw
    /// with, and redefining one restyles them all.
    ///
    /// The values (defaults in brackets): `core` [1] and `coreWidth` [0.5]:
    /// strength of the solid core and how soft its edge is, in pixels;
    /// `glow` [0] and `glowWidth` [4]: strength and reach of the glow around
    /// it; `boost` [1]: multiplies the colour of the light; `shade` [1]: how
    /// much it covers what is behind it, 0 = only adds light (neon), 1 =
    /// normal alpha; `halo` [0] and `haloWidth` [8]: a dark halo darkening
    /// what is behind out to that many pixels, 1 = black.
    pub fn define_look(&mut self, look: &str) {
        let _ = self.looks.define(look);
    }

    /// Set one value of the look called `look` (created with the default
    /// values if new). The values: see `defineLook`.
    pub fn set_look_param(&mut self, look: &str, param: &str, value: f32) {
        if let Err(e) = self.looks.set_param(look, param, value) {
            warn!("setLookParam: {e}");
        }
    }

    /// Add a line of text. A text widget narrower than its text (a fixed or
    /// stretched width, or a parent that is too small) shows as much of the
    /// text as fits, ended with "…".
    pub fn text(&mut self, text: &str, font: &Font, color: &Color) {
        let item = HmGuiText::new(text, font, color);
        let _ = self.init_widget(WidgetItem::Text(item));
    }

    /// Add a text element like `text`, with a 1 px `outline` and a 3 px
    /// `halo` around the glyphs so it stays readable on any background (see
    /// `Font::draw_outlined`). An alpha of 0 leaves a part out: a transparent
    /// outline gives the halo alone. Takes the same room as `text`: outline
    /// and halo spill past the widget, so a clipping container cuts them off
    /// at its edge.
    pub fn text_outlined(
        &mut self,
        text: &str,
        font: &Font,
        color: &Color,
        outline: &Color,
        halo: &Color,
    ) {
        let mut item = HmGuiText::new(text, font, color);
        item.outline = Some(TextOutline {
            outline: *outline,
            halo: *halo,
            ..TextOutline::NONE
        });
        let _ = self.init_widget(WidgetItem::Text(item));
    }

    /// Break the last text into lines where it is wider than its max width
    /// (`set_max_width`) or fixed width, between words, instead of cutting it
    /// with "…" (like CSS `white-space: normal`). A line break ("\n") in a
    /// text always starts a new line, wrapped or not. A percentage or
    /// stretched width doesn't wrap it: give it a max width.
    pub fn set_text_wrap(&self, wrap: bool) {
        self.with_last_text("setTextWrap", |text| text.wrap = wrap);
    }

    /// Where the lines of the last text sit in its widget: `Left`, `Right`, or
    /// centred (the default, as a single line is centred when its widget is
    /// wider than it), like CSS `text-align`.
    pub fn set_text_align(&self, align: AlignHorizontal) {
        self.with_last_text("setTextAlign", |text| text.align = align.into());
    }

    /// Give the last text a soft glow in `color` round its glyphs, reaching
    /// about 8 px. It lies under the text's halo (see `textOutlined`), so it
    /// shows past the halo's dark rim and the text stays readable. Alpha 1
    /// is full strength, 0 none. Like the halo it spills past the widget.
    pub fn set_text_glow(&self, color: &Color) {
        self.with_last_text("setTextGlow", |text| {
            text.outline.get_or_insert(TextOutline::NONE).glow = *color;
        });
    }

    /// Add multiline styled text element.
    pub fn text_view(&mut self, text_data: &mut TextData, editable: bool) {
        let widget_id = self.init_widget(WidgetItem::TextView(None));
        let hash = self.widgets.get_mut()[widget_id.index()].hash;

        let data = self.data_mut(hash);

        // changes from Lua (or new text data) since the last frame
        let changed = text_data.take_needs_sync();

        if let Some(text_view) = &mut data.text_view {
            text_view.set_editable(editable);

            // a read-only view always shows the Lua data; an editable one takes
            // it when Lua changed it (what the player types goes the other way,
            // `get_text_view_changes`)
            if changed || !editable {
                text_view.set_data(text_data);
            }
        } else {
            data.text_view = Some(TextView::new(text_data, editable));
        }
    }

    /// Apply changes to the text data if any and return if text was changed.
    pub fn get_text_view_changes(&mut self, text_data: &mut TextData) -> bool {
        let last = self.last();
        let hash = self.widgets.get_mut()[last.index()].hash;
        let data = self.data_mut(hash);
        let text_view = data
            .text_view
            .as_mut()
            .expect("Widget doesn't have a text view");

        text_view.is_editable() && text_view.update_source(text_data)
    }

    /// Makes current widget `focusable` and returns true if mouse is over it.
    /// Returns true if mouse is over the widget (was calculated in the previous frame).
    pub fn is_mouse_over(&self, ty: FocusType) -> bool {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        // Will be used in the check_mouse_over to set `mouse over` hash for current widget for the next frame.
        widget.mouse_over[ty as usize] = true;

        self.mouse_over_widget_hash[ty as usize] == widget.hash
    }

    /// Returns true if the mouse is over any widget that asked
    /// `is_mouse_over(ty)` (as of the last `end_gui`): something under the
    /// mouse reacts to it.
    pub fn is_mouse_over_any(&self, ty: FocusType) -> bool {
        self.mouse_over_widget_hash[ty as usize] != 0
    }

    /// Sets or removes current widget focus.
    /// To be used in combination with some input check, i.e. mouse left click inside or outside the widget.
    pub fn set_focus(&mut self, focused: bool) {
        let last = self.last();
        let widget_hash = self.widgets.get_mut()[last.index()].hash;

        if focused {
            self.active_widget = Some(widget_hash);
        } else if let Some(hash) = self.active_widget
            && widget_hash == hash
        {
            self.active_widget = None;
        }
    }

    /// Returns true if current widget is in focus.
    pub fn has_focus(&self) -> bool {
        if let Some(hash) = self.active_widget {
            let last = self.last();
            let widgets = self.widgets.borrow();

            widgets[last.index()].hash == hash
        } else {
            false
        }
    }

    /// Returns true if there is an editable text view in focus.
    pub fn has_active_input(&self) -> bool {
        if let Some(hash) = self.active_widget
            && let Some(data) = self.data(hash)
            && let Some(text_view) = &data.text_view
        {
            return text_view.is_editable();
        }

        false
    }

    /// The widget is at least this wide (excluding margin and border); a
    /// container or text is wider when its content needs it.
    pub fn set_min_width(&self, width: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.inner_min_size.x = width;
        widget.min_size_request.x = width;
    }

    /// The widget is at least this high (excluding margin and border); a
    /// container or text is higher when its content needs it.
    pub fn set_min_height(&self, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.inner_min_size.y = height;
        widget.min_size_request.y = height;
    }

    /// The widget is at least this big (excluding margin and border); a
    /// container or text is bigger when its content needs it.
    pub fn set_min_size(&self, width: f32, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.inner_min_size = Vec2::new(width, height);
        widget.min_size_request = Vec2::new(width, height);
    }

    /// The widget is at most this wide (excluding margin and border), also when
    /// stretched or given a fixed size; a text that is wider is cut and ends
    /// with "…" (like CSS `max-width` with `text-overflow: ellipsis`).
    pub fn set_max_width(&self, width: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.max_size.x = width;
    }

    /// The widget is at most this high (excluding margin and border), also when
    /// stretched or given a fixed size.
    pub fn set_max_height(&self, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.max_size.y = height;
    }

    /// The widget is at most this big (excluding margin and border); see
    /// `set_max_width`.
    pub fn set_max_size(&self, width: f32, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.max_size = Vec2::new(width, height);
    }

    /// Scale the widget and everything in it, on top of the scale of the
    /// containers around it (like CSS `zoom`): every size, position, margin,
    /// padding, spacing, border width, font size and shape length set from Lua
    /// for it and inside it is in design pixels, `scale` screen pixels each.
    /// Percentages need no scaling, and what HmGui reports back
    /// (`container_pos`, `container_size`, `element_size`) and the mouse stay
    /// in screen pixels. Layers begun inside it (dropdown lists, tooltips)
    /// take its scale, so set it right after beginning the container, before
    /// its children. A UI built for 1080p, scaled by the window height / 1080,
    /// looks the same at every resolution.
    pub fn set_scale(&self, scale: f32) {
        if !(scale > 0.0 && scale.is_finite()) {
            warn!("setScale: the scale must be a positive number, not {scale}");
            return;
        }

        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.own_scale = scale;
    }

    /// Place the widget at (x, y) relative to its parent container's top left
    /// corner inside the border (the parent's padding doesn't apply; its scroll
    /// offset does). The widget leaves its parent's layout, like CSS
    /// `position: absolute`: it doesn't move its siblings or make its parent
    /// bigger, and its alignment is not used. Its size is its fixed, percent or
    /// min size; its margins still apply.
    pub fn set_position(&self, x: f32, y: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.position = Some(Vec2::new(x, y));
    }

    pub fn set_fixed_width(&self, width: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[0] = Length::Fixed(width);
    }

    pub fn set_fixed_height(&self, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[1] = Length::Fixed(height);
    }

    pub fn set_fixed_size(&self, width: f32, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[0] = Length::Fixed(width);
        widget.default_size[1] = Length::Fixed(height);
    }

    pub fn set_percent_width(&self, width: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[0] = Length::Percent(width);
    }

    pub fn set_percent_height(&self, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[1] = Length::Percent(height);
    }

    pub fn set_percent_size(&self, width: f32, height: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.default_size[0] = Length::Percent(width);
        widget.default_size[1] = Length::Percent(height);
    }

    pub fn set_margin(&self, px: f32, py: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_lower = Vec2::new(px, py);
        widget.margin_upper = Vec2::new(px, py);
    }

    pub fn set_margin_ex(&self, left: f32, top: f32, right: f32, bottom: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_lower = Vec2::new(left, top);
        widget.margin_upper = Vec2::new(right, bottom);
    }

    pub fn set_margin_left(&self, margin: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_lower.x = margin;
    }

    pub fn set_margin_top(&self, margin: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_lower.y = margin;
    }

    pub fn set_margin_right(&self, margin: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_upper.x = margin;
    }

    pub fn set_margin_bottom(&self, margin: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.margin_upper.y = margin;
    }

    pub fn set_border_width(&self, width: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.border_width = width;
    }

    pub fn set_alignment(&self, h: AlignHorizontal, v: AlignVertical) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.alignment = [h.into(), v.into()];
    }

    pub fn set_horizontal_alignment(&self, align: AlignHorizontal) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.alignment[0] = align.into();
    }

    pub fn set_vertical_alignment(&self, align: AlignVertical) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.alignment[1] = align.into();
    }

    pub fn set_border_color(&self, color: &Color) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.border_color = *color;
    }

    /// Set the last widget's background colour: a panel in that colour is
    /// drawn behind its content. Fully transparent, the default, draws none.
    pub fn set_background_color(&self, color: &Color) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.background_color = *color;
    }

    /// Set how opaque the inside of the last widget's background is, 0 to 1
    /// (default 1); the background's shadow stays. Without a background
    /// colour there is nothing to draw either way.
    pub fn set_opacity(&self, opacity: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.opacity = opacity;
    }

    /// Set how opaque the whole last widget is, 0 to 1 (default 1): its
    /// background, border, content and children, all of them. Nested, the
    /// alphas multiply. For fading a panel in or out.
    pub fn set_alpha(&self, alpha: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.alpha = alpha.clamp(0.0, 1.0);
    }

    /// Set how opaque what is begun from now on at the top of the screen is,
    /// 0 to 1, until set again (1 at the start of each frame): a set of
    /// panels, the layers they begin included, dimmed together.
    pub fn set_group_alpha(&mut self, alpha: f32) {
        self.group_alpha = alpha.clamp(0.0, 1.0);
    }

    /// Put the blurred scene behind the last widget's background (frosted
    /// glass): `frost` of it (0..1; 0, the default, none). The background
    /// colour then tints the blur as much as its alpha. Where no scene is
    /// drawn behind the UI (`set_backdrop` not called this frame) the
    /// background is its plain colour. A frosted background has no shadow.
    pub fn set_backdrop_blur(&self, frost: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.frost = frost.clamp(0.0, 1.0);
    }

    /// Fade the last widget's background out from one edge, `side` "left",
    /// "right", "top" or "bottom" ("none" to stop): whole for `solid` design
    /// pixels from that edge, then fading smoothly to nothing over `fade`
    /// more. A fading background has no shadow.
    pub fn set_background_fade(&self, side: &str, solid: f32, fade: f32) {
        let last = self.last();
        let mut widgets = self.widgets.borrow_mut();
        let widget = &mut widgets[last.index()];

        widget.fade_side = match side {
            "left" => UIFadeSide::Left,
            "right" => UIFadeSide::Right,
            "top" => UIFadeSide::Top,
            "bottom" => UIFadeSide::Bottom,
            "none" => UIFadeSide::None,
            _ => {
                warn!("setBackgroundFade: no side '{side}' (left, right, top, bottom or none)");
                UIFadeSide::None
            }
        };
        widget.fade_solid = solid.max(0.0);
        widget.fade_len = fade.max(0.0);
    }

    // Container --------------------------------------------------------------

    pub fn set_clipping(&self, clip: bool) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.clip = clip;
    }

    pub fn set_padding(&self, px: f32, py: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_lower = Vec2::new(px, py);
        container.padding_upper = Vec2::new(px, py);
    }

    pub fn set_padding_ex(&self, left: f32, top: f32, right: f32, bottom: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_lower = Vec2::new(left, top);
        container.padding_upper = Vec2::new(right, bottom);
    }

    pub fn set_padding_left(&self, padding: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_lower.x = padding;
    }

    pub fn set_padding_top(&self, padding: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_lower.y = padding;
    }

    pub fn set_padding_right(&self, padding: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_upper.x = padding;
    }

    pub fn set_padding_bottom(&self, padding: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.padding_upper.y = padding;
    }

    pub fn set_spacing(&self, spacing: f32) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.spacing = spacing;
    }

    pub fn set_children_alignment(&self, h: AlignHorizontal, v: AlignVertical) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.children_alignment = [h.into(), v.into()];
    }

    pub fn set_children_horizontal_alignment(&self, align: AlignHorizontal) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.children_alignment[0] = align.into();
    }

    pub fn set_children_vertical_alignment(&self, align: AlignVertical) {
        let container_id = self.container();
        let mut widgets = self.widgets.borrow_mut();
        let container = widgets[container_id.index()].get_container_item_mut();

        container.children_alignment[1] = align.into();
    }

    /// Prints widgets hierarchy to the console. For testing.
    pub fn dump_widgets(&self) {
        let root = self.root();
        let widgets = self.widgets.borrow();

        widgets[root.index()].dump(&widgets, "GUI widgets", 1);
    }
}
