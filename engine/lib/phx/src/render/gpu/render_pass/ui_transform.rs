//! The open pass's UI transform (`mWorldViewUI`): what UI quads are drawn
//! through, and what HmGui sets for a rotated or tilted widget.

use glam::Mat4;

use crate::render::{Renderer, Samplers};

impl Renderer {
    /// The open pass's UI transform (`mWorldViewUI`, see `setUiTransform`).
    pub(crate) fn ui_transform(&self) -> Mat4 {
        Mat4::from_cols_array(&self.data.pass.view.m_world_view_ui)
    }

    /// Set the open pass's UI transform, as `setUiTransform` does: what is
    /// drawn from now on goes through it.
    pub(crate) fn set_ui_transform(&mut self, m: Mat4) {
        self.pass_require_open("setUiTransform");
        self.imm_flush();
        self.data.pass.view.m_world_view_ui = m.to_cols_array();
        self.pass_emit_view();
    }

    /// `upright`, the sampler for texels that land on whole pixels, or a
    /// bilinear one while the UI is drawn rotated, sheared or in perspective
    /// (a rotated or tilted widget, or such a `setUiTransform`): there nearest
    /// texels would alias. A transform that only moves and scales keeps
    /// `upright`. It asks the pass's transform, so it sees one set outside
    /// HmGui too; HmGui's rects take their smooth edges from the layer tree
    /// instead (`UIRendererLayer::draw`), which sees only HmGui's turns.
    pub(crate) fn ui_sampler(&self, upright: Samplers) -> Samplers {
        let m = self.ui_transform();
        let turned =
            m.x_axis.y != 0.0 || m.y_axis.x != 0.0 || m.x_axis.w != 0.0 || m.y_axis.w != 0.0;
        if turned {
            Samplers::LinearClamp
        } else {
            upright
        }
    }
}
