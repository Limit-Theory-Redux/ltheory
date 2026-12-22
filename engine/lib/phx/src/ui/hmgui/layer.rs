use super::WidgetId;

pub const UNDEFINED_LAYER_INDEX: usize = 0xFFFFFFFF;

/// Specify how layer will be positioned on the screen.
#[derive(Clone, Copy)]
pub(super) enum HmGuiLayerLocation {
    /// New layer will occupy predefined position and size on the screen.
    Fixed,
    /// New layer position will be below this widget of an earlier layer (under
    /// its border box, margins excluded), at its left edge.
    /// Size of the layer will be up to the screen borders.
    Below(WidgetId),
}

/// Layer represents a separate hierarchy of elements with a separate layouting.
#[derive(Clone, Copy)]
pub(super) struct HmGuiLayer {
    /// Where layer positioned on a screen.
    pub location: HmGuiLayerLocation,
    // Previous layer index. [`UNDEFINED_LAYER_INDEX`] if this is the first layer.
    pub prev_index: usize,
    /// Top level container object with Stack layout. Used for recalculating sizes, layouts and drawing of the whole gui
    pub root: WidgetId,
    /// Current active container
    pub container: WidgetId,
    /// Either last created/initialized widget (container, image, text, rect) or the last widget of the ended container
    pub last: WidgetId,
    /// The UI scale the layer starts with: that of the widget it was begun in
    /// (`HmGui::set_scale`), so a dropdown list or tooltip is scaled like the
    /// widget it belongs to.
    pub scale: f32,
}

// TODO: root widget of the layer has a fixed size. Check if it would be possible to make it flexible (via alignment)
// so there is no need to add internal container to have properly sized visualization
impl HmGuiLayer {
    pub fn new_fixed(prev_index: usize, root: WidgetId, scale: f32) -> Self {
        Self {
            location: HmGuiLayerLocation::Fixed,
            prev_index,
            root,
            container: root,
            last: root,
            scale,
        }
    }

    pub fn new_below(prev_index: usize, root: WidgetId, below: WidgetId, scale: f32) -> Self {
        Self {
            location: HmGuiLayerLocation::Below(below),
            prev_index,
            root,
            container: root,
            last: root,
            scale,
        }
    }
}
