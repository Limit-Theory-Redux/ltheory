//! The 2D primitives the immediate batcher draws (`Imm2D`): each one's
//! fragment shader and blend mode, and how its parameters pack into a
//! quad's vertices.

use crate::render::BlendMode;

/// The 2D primitives, each with its own pipeline (fragment shader, blend mode
/// baked in). Parameters (`a..d` of `Imm.Shape`):
///
/// | shape | a | b | c | d |
/// |---|---|---|---|---|
/// | Circle, CircleAlpha, Hex, Ring, RingGlow, RingDim | radius | | | |
/// | Panel | inner alpha | bevel | | |
/// | Wedge | r1 | r2 | to | tw |
/// | SolidSmooth (a smooth-edged rect in its padded quad) | x | y | w | h |
/// | Annulus | inner radius | outer radius | | |
/// | Box, Grid, PanelGlow, Point, PointGlow | none | | | |
///
/// Twins share a fragment shader and differ in blend mode: additive glow
/// brightens what is behind it, alpha blending can also darken it (a dark
/// halo under a glowing shape). `Ring`/`RingGlow`, `Point`/`PointGlow`,
/// `Circle`/`CircleAlpha` and `Triangle`/`TriangleAlpha`.
///
/// `Triangle`, `TriangleAlpha` and `LineGlow` have their own entry points
/// (`Imm.TriGlow`, `Imm.LineGlow`; `Renderer::imm_tri_shape`), and so has
/// `Stroke` (`Renderer::imm_stroke`), the bendable stroke whose look comes
/// from the shape parameter block: one pipeline, premultiplied, for additive
/// and alpha blended strokes alike.
///
/// `Text` and `TextOutlined` are the glyph quads of `Font::draw` and
/// `Font::draw_outlined` (`TextOutlined`: `p` = outline colour, `q` = halo
/// colour).
#[luajit_ffi_gen::luajit_ffi(repr = "u32")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Shape {
    Solid,
    Image,
    Text,
    Box,
    Circle,
    Grid,
    Hex,
    Icon,
    Panel,
    PanelGlow,
    Point,
    PointGlow,
    Ring,
    RingGlow,
    RingDim,
    Triangle,
    Wedge,
    Annulus,
    LineGlow,
    // New shapes go at the end, so the numbers Lua sees for the others stay.
    CircleAlpha,
    TriangleAlpha,
    Stroke,
    TextOutlined,
    SolidSmooth,
}

/// Each shape's fragment shader, blend mode and whether it samples a
/// texture, in `Shape`'s order (checked below, when compiling).
const SHAPE_INFO: [(Shape, &str, BlendMode, bool); Shape::COUNT] = {
    use BlendMode::{Additive, Alpha, PreMultAlpha};
    [
        (Shape::Solid, "fragment/ui/solidcolor", Alpha, false),
        (Shape::Image, "fragment/ui/image", Alpha, true),
        (Shape::Text, "fragment/ui/text", Alpha, true),
        (Shape::Box, "fragment/ui/box", Additive, false),
        (Shape::Circle, "fragment/ui/circle", Additive, false),
        (Shape::Grid, "fragment/ui/grid", Additive, false),
        (Shape::Hex, "fragment/ui/hex", Additive, false),
        (Shape::Icon, "fragment/ui/icon", Additive, true),
        (Shape::Panel, "fragment/ui/panel", Alpha, false),
        (Shape::PanelGlow, "fragment/ui/panelglow", Additive, false),
        (Shape::Point, "fragment/ui/point", Alpha, false),
        (Shape::PointGlow, "fragment/ui/point", Additive, false),
        (Shape::Ring, "fragment/ui/ring", Alpha, false),
        (Shape::RingGlow, "fragment/ui/ring", Additive, false),
        (Shape::RingDim, "fragment/ui/ringdim", Additive, false),
        (Shape::Triangle, "fragment/ui/triangle", Additive, false),
        (Shape::Wedge, "fragment/ui/wedge", Additive, false),
        (Shape::Annulus, "fragment/ui/annulus", Alpha, false),
        (Shape::LineGlow, "fragment/ui/line", Additive, false),
        (Shape::CircleAlpha, "fragment/ui/circle", Alpha, false),
        (Shape::TriangleAlpha, "fragment/ui/triangle", Alpha, false),
        // Light added, alpha covering what is behind: the look decides
        // how much (additive at 0, normal alpha at full coverage).
        (Shape::Stroke, "fragment/ui/stroke", PreMultAlpha, false),
        (
            Shape::TextOutlined,
            "fragment/ui/text_outlined",
            Alpha,
            true,
        ),
        (Shape::SolidSmooth, "fragment/ui/solid_smooth", Alpha, false),
    ]
};

const _: () = {
    let mut i = 0;
    while i < Shape::COUNT {
        assert!(
            SHAPE_INFO[i].0 as usize == i,
            "SHAPE_INFO is out of Shape's order"
        );
        i += 1;
    }
};

impl Shape {
    /// The number of shapes: the last one plus one.
    pub(super) const COUNT: usize = Shape::SolidSmooth as usize + 1;

    /// Fragment shader, blend mode and whether it samples a texture.
    pub(super) fn info(self) -> (&'static str, BlendMode, bool) {
        let (_, fragment, blend, texture) = SHAPE_INFO[self as usize];
        (fragment, blend, texture)
    }

    /// The `p` and `q` vertex parameters for a quad of `w` x `h` pixels.
    pub(super) fn pack(
        self,
        w: f32,
        h: f32,
        a: f32,
        b: f32,
        c: f32,
        d: f32,
    ) -> ([f32; 4], [f32; 4]) {
        match self {
            // radius, size
            Shape::Circle | Shape::CircleAlpha | Shape::Hex | Shape::RingDim => {
                ([a, w, h, 0.0], [0.0; 4])
            }
            // radius, size, glow flag
            Shape::Ring => ([a, w, h, 0.0], [0.0; 4]),
            Shape::RingGlow => ([a, w, h, 0.0], [1.0, 0.0, 0.0, 0.0]),
            // innerAlpha, size, bevel
            Shape::Panel => ([a, w, h, b], [0.0; 4]),
            // r1, r2, to, tw; size (Wedge), or the rect: x, y, w, h (SolidSmooth)
            Shape::Wedge | Shape::SolidSmooth => ([a, b, c, d], [w, h, 0.0, 0.0]),
            // innerRadius, outerRadius, size
            Shape::Annulus => ([a, b, w, h], [0.0; 4]),
            // size only
            Shape::Box | Shape::Grid | Shape::PanelGlow | Shape::Point | Shape::PointGlow => {
                ([w, h, 0.0, 0.0], [0.0; 4])
            }
            _ => ([0.0; 4], [0.0; 4]),
        }
    }
}
