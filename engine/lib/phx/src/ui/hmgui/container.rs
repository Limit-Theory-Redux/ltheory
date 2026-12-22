use glam::Vec2;

use super::*;
use crate::input::Input;
use crate::render::Renderer;

/// Container element layout type.
#[luajit_ffi_gen::luajit_ffi(name = "GuiLayoutType")]
#[derive(Debug, Copy, Clone, Default, PartialEq)]
pub enum LayoutType {
    #[default]
    Stack,
    Horizontal,
    Vertical,
}

impl LayoutType {
    pub fn is_horizontal(&self) -> bool {
        *self == Self::Horizontal
    }

    pub fn is_vertical(&self) -> bool {
        *self == Self::Vertical
    }
}

#[derive(Clone, Copy)]
pub(super) struct HmGuiContainer {
    pub(super) first_child: Option<WidgetId>,
    pub(super) last_child: Option<WidgetId>,
    pub(super) child_count: u32,

    // Layout
    pub layout: LayoutType,
    pub children_alignment: [Alignment; 2],
    pub padding_lower: Vec2,
    pub padding_upper: Vec2,
    pub spacing: f32,

    pub clip: bool,
    pub children_hash: u32,
    pub offset: Vec2, // TODO: move to widget?
}

impl Default for HmGuiContainer {
    fn default() -> Self {
        Self {
            first_child: None,
            last_child: None,
            child_count: 0,
            layout: Default::default(),
            children_alignment: Default::default(),
            padding_lower: Default::default(),
            padding_upper: Default::default(),
            spacing: Default::default(),
            clip: true,
            children_hash: Default::default(),
            offset: Default::default(),
        }
    }
}

impl HmGuiContainer {
    /// Compute min size of the container widget.
    ///
    /// Go from the bottom to the top of widget's hierarchy tree to calculate widget min sizes.
    pub(super) fn compute_size(&self, hmgui: &mut HmGui, r: &mut Renderer) -> Vec2 {
        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let next = hmgui.widgets.get_mut()[child_id.index()].next_sibling;
            hmgui.compute_size(child_id, r);
            cur = next;
        }

        let widgets = hmgui.widgets.get_mut();

        // Positioned children (`set_position`) are out of the layout: they don't
        // make the container bigger.
        let min_size = match self.layout {
            LayoutType::Stack => Vec2::new(
                self.min_size_across::<0>(widgets),
                self.min_size_across::<1>(widgets),
            ),
            LayoutType::Horizontal => Vec2::new(
                self.min_size_along::<0>(widgets),
                self.min_size_across::<1>(widgets),
            ),
            LayoutType::Vertical => Vec2::new(
                self.min_size_across::<0>(widgets),
                self.min_size_along::<1>(widgets),
            ),
        };

        min_size + self.padding_lower + self.padding_upper
    }

    /// Min size along the layout direction: the children one after another with
    /// the spacing between them, and enough for every percent-sized child's
    /// content to fit at its percentage.
    fn min_size_along<const DIM: usize>(&self, widgets: &[HmGuiWidget]) -> f32 {
        let mut size = 0.0;
        let mut needed: f32 = 0.0;
        let mut has_child = false;

        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let widget = &widgets[child_id.index()];
            cur = widget.next_sibling;

            if widget.position.is_some() {
                continue;
            }
            if has_child {
                size += self.spacing;
            }
            has_child = true;
            size += widget.min_size[DIM];

            if let Some(fraction) = self.percent_fraction::<DIM>(widget, true) {
                needed = needed.max(Self::size_for_percent_child::<DIM>(widget, fraction));
            }
        }

        size.max(needed)
    }

    /// Min size across the layout direction (in both directions in a stack): the
    /// biggest child, and enough for every percent-sized child's content to fit
    /// at its percentage.
    fn min_size_across<const DIM: usize>(&self, widgets: &[HmGuiWidget]) -> f32 {
        let mut size: f32 = 0.0;

        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let widget = &widgets[child_id.index()];
            cur = widget.next_sibling;

            if widget.position.is_some() {
                continue;
            }
            size = size.max(widget.min_size[DIM]);

            if let Some(fraction) = self.percent_fraction::<DIM>(widget, false) {
                size = size.max(Self::size_for_percent_child::<DIM>(widget, fraction));
            }
        }

        size
    }

    /// The fraction of this container a child takes in a dimension, if its
    /// percent size is used there. The child's own stretch/expand alignment wins
    /// over a percentage; across the layout direction (and in a stack) so does a
    /// stretch it takes from the children alignment (as in `calculate_layout`).
    fn percent_fraction<const DIM: usize>(&self, widget: &HmGuiWidget, along: bool) -> Option<f32> {
        let Length::Percent(percent) = widget.default_size[DIM] else {
            return None;
        };

        if widget.alignment[DIM].is_extend() {
            return None;
        }

        if !along && widget.alignment[DIM].is_default() && self.children_alignment[DIM].is_stretch()
        {
            return None;
        }

        Some(percent / 100.0)
    }

    /// How big this container has to be for a percent-sized child's content to
    /// fit at its percentage: a content-sized container makes room for it, like
    /// a CSS grid sizing its `fr` tracks to their content. Rects, images and
    /// shapes have no content of their own, so only their min size request,
    /// border and margins count (a 1 % fill bar doesn't make its parent a
    /// hundred times its default size).
    fn size_for_percent_child<const DIM: usize>(widget: &HmGuiWidget, fraction: f32) -> f32 {
        if fraction <= 0.0 {
            return 0.0;
        }

        let content = match &widget.item {
            WidgetItem::Rect | WidgetItem::Image(_) | WidgetItem::Shape(_) => {
                widget.min_size_request[DIM] + widget.outer_extra_dim::<DIM>()
            }
            _ => widget.min_size[DIM],
        };

        content / fraction
    }

    /// Go from the top to the bottom of the widgets hierarchy tree to calculate their pos and size.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn layout(
        &self,
        hmgui: &mut HmGui,
        r: &mut Renderer,
        input: &Input,
        widget_hstretch: bool,
        widget_vstretch: bool,
        pos: Vec2,
        size: Vec2,
    ) -> Vec2 {
        // positioned children are placed from the top left inside the border
        let positioned_origin = pos + self.offset;
        let positioned_area = size;

        let mut pos = pos + self.padding_lower + self.offset;
        let size = size - self.padding_lower - self.padding_upper;

        // 1. Resolve the children's percentage sizes against this container's
        //    inner size (its content box: the containing block, as in CSS)
        if size.x > 0.0 || size.y > 0.0 {
            let widgets = hmgui.widgets.get_mut();
            let mut cur = self.first_child;
            while let Some(child_id) = cur {
                let widget = &mut widgets[child_id.index()];
                cur = widget.next_sibling;

                if widget.position.is_some() {
                    // a percentage of the area it's placed in; takes no space
                    Self::widget_percent_size::<0>(widget, positioned_area.x);
                    Self::widget_percent_size::<1>(widget, positioned_area.y);
                } else {
                    Self::widget_percent_size::<0>(widget, size.x);
                    Self::widget_percent_size::<1>(widget, size.y);
                }
            }
        }

        // 2. Share the space the children leave along the layout direction
        let extra_per_child = {
            let widgets = hmgui.widgets.get_mut();
            if self.layout.is_horizontal() {
                let extra = size.x - self.children_size_along::<0>(widgets);
                self.children_extra_size::<0>(widgets, &mut pos.x, extra)
            } else if self.layout.is_vertical() {
                let extra = size.y - self.children_size_along::<1>(widgets);
                self.children_extra_size::<1>(widgets, &mut pos.y, extra)
            } else {
                0.0
            }
        };

        // 3. Recalculate widgets position and size
        let children_size = if widget_hstretch {
            if widget_vstretch {
                self.calculate_children_layout::<true, true>(
                    hmgui,
                    r,
                    input,
                    pos,
                    size,
                    extra_per_child,
                )
            } else {
                self.calculate_children_layout::<true, false>(
                    hmgui,
                    r,
                    input,
                    pos,
                    size,
                    extra_per_child,
                )
            }
        } else if widget_vstretch {
            self.calculate_children_layout::<false, true>(
                hmgui,
                r,
                input,
                pos,
                size,
                extra_per_child,
            )
        } else {
            self.calculate_children_layout::<false, false>(
                hmgui,
                r,
                input,
                pos,
                size,
                extra_per_child,
            )
        };

        self.layout_positioned_children(hmgui, r, input, positioned_origin);

        children_size + self.padding_lower + self.padding_upper
    }

    /// Place the positioned children (`set_position`) at their positions, at
    /// their min (fixed, percent) size.
    fn layout_positioned_children(
        &self,
        hmgui: &mut HmGui,
        r: &mut Renderer,
        input: &Input,
        origin: Vec2,
    ) {
        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let (next, positioned) = {
                let widget = &mut hmgui.widgets.get_mut()[child_id.index()];
                let next = widget.next_sibling;
                if let Some(position) = widget.position {
                    widget.pos = origin + position;
                    widget.size = widget.min_size;
                    (next, true)
                } else {
                    (next, false)
                }
            };
            if positioned {
                hmgui.layout(child_id, r, input);
            }
            cur = next;
        }
    }

    fn widget_percent_size<const DIM: usize>(widget: &mut HmGuiWidget, size: f32) {
        // Child docking stretch has priority over fixed/percentage size
        // that in turn has higher priority than children stretch.
        if size > 0.0
            && !widget.alignment[DIM].is_extend()
            && let Length::Percent(percent) = widget.default_size[DIM]
        {
            let widget_size = size * percent / 100.0;

            widget.min_size[DIM] = widget_size;
            widget.inner_min_size[DIM] = widget_size
                - widget.border_width * 2.0
                - widget.margin_upper[DIM]
                - widget.margin_lower[DIM];
        }
    }

    /// The size the flow children take along the layout direction at their min
    /// sizes (percentages resolved), with the spacing between them.
    fn children_size_along<const DIM: usize>(&self, widgets: &[HmGuiWidget]) -> f32 {
        let mut size = 0.0;
        let mut has_child = false;

        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let widget = &widgets[child_id.index()];
            cur = widget.next_sibling;

            if widget.position.is_some() {
                continue;
            }
            if has_child {
                size += self.spacing;
            }
            has_child = true;
            size += widget.min_size[DIM];
        }

        size
    }

    fn child_receives_extra<const DIM: usize>(&self, widget: &HmGuiWidget, growing: bool) -> bool {
        if growing {
            widget.alignment[DIM].is_extend() // child stretching/expanding has always priority
                || widget.default_size[DIM].is_auto() // fixed/percent size has priority over children docking
                    && self.children_alignment[DIM].is_extend()
        } else {
            widget.alignment[DIM].is_expand() // child expanding has always priority
                || widget.default_size[DIM].is_auto() // fixed/percent size has priority over children docking
                    && self.children_alignment[DIM].is_expand()
        }
    }

    fn children_extra_size<const DIM: usize>(
        &self,
        widgets: &[HmGuiWidget],
        pos: &mut f32,
        extra: f32,
    ) -> f32 {
        let mut extra_per_child = 0.0;

        let offset_pos = if extra != 0.0 {
            let growing = extra > 0.0;
            let mut eligible_count = 0usize;

            let mut cur = self.first_child;
            while let Some(child_id) = cur {
                let widget = &widgets[child_id.index()];
                cur = widget.next_sibling;

                if widget.position.is_some() {
                    continue; // out of the layout
                }

                if self.child_receives_extra::<DIM>(widget, growing) {
                    eligible_count += 1;
                }
            }

            if eligible_count > 0 {
                extra_per_child = extra / eligible_count as f32;

                false // Eligible children absorb the extra/overflow - no offset needed
            } else {
                true // No eligible children - center/end the content block
            }
        } else {
            true // children should be centered
        };

        if offset_pos {
            if self.children_alignment[DIM].is_center() {
                // Either stretch or no docking at all - center children
                *pos += extra / 2.0;
            } else if self.children_alignment[DIM].is_end() {
                // Stick children to the right/bottom
                *pos += extra;
            }
        }

        extra_per_child
    }

    fn calculate_children_layout<const HSTRETCH: bool, const VSTRETCH: bool>(
        &self,
        hmgui: &mut HmGui,
        r: &mut Renderer,
        input: &Input,
        mut pos: Vec2,
        size: Vec2,
        extra_per_child: f32,
    ) -> Vec2 {
        let mut children_size = size;
        let mut spacing = 0.0;

        match self.layout {
            LayoutType::Stack => {
                let mut cur = self.first_child;
                while let Some(child_id) = cur {
                    let (next, is_positioned) = {
                        let widget = &mut hmgui.widgets.get_mut()[child_id.index()];
                        let next = widget.next_sibling;
                        if widget.position.is_some() {
                            (next, true)
                        } else {
                            self.calculate_layout::<0>(widget, pos.x, size.x);
                            self.calculate_layout::<1>(widget, pos.y, size.y);
                            (next, false)
                        }
                    };
                    cur = next;

                    if is_positioned {
                        continue; // placed by layout_positioned_children
                    }

                    hmgui.layout(child_id, r, input);

                    let widget_size = hmgui.widgets.get_mut()[child_id.index()].size;
                    if !HSTRETCH {
                        children_size.x = children_size.x.max(widget_size.x);
                    }

                    if !VSTRETCH {
                        children_size.y = children_size.y.max(widget_size.y);
                    }
                }
            }
            LayoutType::Horizontal => {
                children_size.x = 0.0;
                let growing = extra_per_child > 0.0;

                let mut cur = self.first_child;
                while let Some(child_id) = cur {
                    let (next, is_positioned) = {
                        let widget = &mut hmgui.widgets.get_mut()[child_id.index()];
                        let next = widget.next_sibling;
                        if widget.position.is_some() {
                            (next, true)
                        } else {
                            let child_extra = if extra_per_child != 0.0
                                && self.child_receives_extra::<0>(widget, growing)
                            {
                                extra_per_child
                            } else {
                                0.0
                            };

                            widget.pos.x = pos.x;
                            widget.size.x = widget.min_size.x + child_extra;
                            pos.x += widget.size.x + self.spacing; // Calculate position of the next widget

                            self.calculate_layout::<1>(widget, pos.y, size.y);
                            (next, false)
                        }
                    };
                    cur = next;

                    if is_positioned {
                        continue; // placed by layout_positioned_children
                    }

                    hmgui.layout(child_id, r, input);

                    if !HSTRETCH {
                        let widget_width = hmgui.widgets.get_mut()[child_id.index()].size.x;
                        children_size.x += widget_width + spacing;
                        spacing = self.spacing;
                    }
                }

                children_size.x = children_size.x.max(size.x);
            }
            LayoutType::Vertical => {
                children_size.y = 0.0;
                let growing = extra_per_child > 0.0;

                let mut cur = self.first_child;
                while let Some(child_id) = cur {
                    let (next, is_positioned) = {
                        let widget = &mut hmgui.widgets.get_mut()[child_id.index()];
                        let next = widget.next_sibling;
                        if widget.position.is_some() {
                            (next, true)
                        } else {
                            self.calculate_layout::<0>(widget, pos.x, size.x);

                            let child_extra = if extra_per_child != 0.0
                                && self.child_receives_extra::<1>(widget, growing)
                            {
                                extra_per_child
                            } else {
                                0.0
                            };

                            widget.pos.y = pos.y;
                            widget.size.y = widget.min_size.y + child_extra;
                            pos.y += widget.size.y + self.spacing; // Calculate position of the next widget
                            (next, false)
                        }
                    };
                    cur = next;

                    if is_positioned {
                        continue; // placed by layout_positioned_children
                    }

                    hmgui.layout(child_id, r, input);

                    if !VSTRETCH {
                        let widget_height = hmgui.widgets.get_mut()[child_id.index()].size.y;
                        children_size.y += widget_height + spacing;
                        spacing = self.spacing;
                    }
                }

                children_size.y = children_size.y.max(size.y);
            }
        }

        children_size
    }

    fn calculate_layout<const DIM: usize>(&self, widget: &mut HmGuiWidget, pos: f32, size: f32) {
        if widget.alignment[DIM].is_default() {
            // Widget alignment has a priority, so when it's default we can use the children's alignment
            self.calculate_widget_layout::<DIM>(widget, self.children_alignment[DIM], pos, size);
        } else {
            self.calculate_widget_layout::<DIM>(widget, widget.alignment[DIM], pos, size);
        }
    }

    fn calculate_widget_layout<const DIM: usize>(
        &self,
        widget: &mut HmGuiWidget,
        alignment: Alignment,
        pos: f32,
        size: f32,
    ) {
        if alignment.is_stretch() {
            // Stretch widget and center it in the parent one
            // Widget can go out of parent's scope
            widget.pos[DIM] = pos;
            widget.size[DIM] = size;
        } else if alignment.is_center() {
            // Center widget, size == min_size
            widget.pos[DIM] = pos + (size - widget.min_size[DIM]) / 2.0;
            widget.size[DIM] = widget.min_size[DIM];
        } else if alignment.is_end() {
            // Stick to right, size == min_size
            widget.pos[DIM] = pos + size - widget.min_size[DIM];
            widget.size[DIM] = widget.min_size[DIM];
        } else {
            // Otherwise stick to the left
            widget.pos[DIM] = pos;
            widget.size[DIM] = widget.min_size[DIM];
        }
    }

    pub(super) fn draw(&self, hmgui: &mut HmGui, pos: Vec2, size: Vec2) {
        if self.clip {
            hmgui.renderer.begin_layer(pos, size, true);
        }

        // In order: a later child is drawn over an earlier one, as the mouse
        // finds it first (`HmGui::check_mouse_over`).
        // Skip children completely outside a clipped container (e.g. scrolled
        // out of view in Overview, Market, or Contracts lists), keeping a
        // 64 px margin for panel shadows, borders, and text halos/glows.
        let clip_min = pos - Vec2::splat(64.0);
        let clip_max = pos + size + Vec2::splat(64.0);
        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let (next, skip) = {
                let widget = &hmgui.widgets.get_mut()[child_id.index()];
                let next = widget.next_sibling;
                let skip = if self.clip {
                    let w_min = widget.inner_pos;
                    let w_max = w_min + widget.inner_size;
                    w_max.x < clip_min.x
                        || w_min.x > clip_max.x
                        || w_max.y < clip_min.y
                        || w_min.y > clip_max.y
                } else {
                    false
                };
                (next, skip)
            };
            cur = next;

            if skip {
                continue;
            }
            hmgui.draw_widget(child_id);
        }

        if self.clip {
            hmgui.renderer.end_layer();
        }
    }

    // For testing.
    #[allow(dead_code)]
    #[rustfmt::skip]
    pub(crate) fn dump(&self, widgets: &[HmGuiWidget], ident: usize) {
        let ident_str = IDENT.repeat(ident).to_string();

        println!("{ident_str}- layout:         {:?}", self.layout);
        println!("{ident_str}- children_align: {:?}", self.children_alignment);
        println!("{ident_str}- padding_lower:  {:?}", self.padding_lower);
        println!("{ident_str}- padding_upper:  {:?}", self.padding_upper);
        println!("{ident_str}- spacing:        {}", self.spacing);
        println!("{ident_str}- children_hash:  {}", self.children_hash);
        println!("{ident_str}- children[{}]:", self.child_count);

        let mut cur = self.first_child;
        while let Some(child_id) = cur {
            let child = &widgets[child_id.index()];
            cur = child.next_sibling;
            child.dump(widgets, "CHILDREN", ident + 1);
        }
    }
}
