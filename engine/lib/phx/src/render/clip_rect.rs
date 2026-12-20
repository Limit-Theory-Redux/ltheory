use glam::IVec2;

use crate::render::Renderer;

const MAX_STACK_DEPTH: usize = 128;

#[derive(Copy, Clone)]
struct ClipRectTransform {
    tx: f32,
    ty: f32,
    sx: f32,
    sy: f32,
}

#[derive(Copy, Clone)]
pub struct ClipRect {
    x: f32,
    y: f32,
    sx: f32,
    sy: f32,
    enabled: bool,
}

/// What the scissor state should become. The pass records it lazily: a draw
/// (or an immediate batch) emits `SetScissor` when the wanted scissor differs
/// from the one last sent.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ScissorUpdate {
    Disable,
    Set {
        x: i32,
        y: i32,
        width: i32,
        height: i32,
    },
}

impl ScissorUpdate {
    /// This scissor restricted to `rect` (`[x, y, width, height]`, in the
    /// same coordinates): the overlap of both, empty if they do not overlap.
    pub fn within(self, rect: Option<[i32; 4]>) -> ScissorUpdate {
        let Some([x, y, width, height]) = rect else {
            return self;
        };
        let ScissorUpdate::Set {
            x: sx,
            y: sy,
            width: sw,
            height: sh,
        } = self
        else {
            return ScissorUpdate::Set {
                x,
                y,
                width,
                height,
            };
        };
        let (x0, y0) = (x.max(sx), y.max(sy));
        let (x1, y1) = ((x + width).min(sx + sw), (y + height).min(sy + sh));
        ScissorUpdate::Set {
            x: x0,
            y: y0,
            width: (x1 - x0).max(0),
            height: (y1 - y0).max(0),
        }
    }
}

// The operations only edit the stack. The open pass applies the resulting
// scissor lazily, right before the next draw that needs it (see
// `Renderer::pass_apply_scissor`, and `ImmBatcher` whose runs are keyed by it).
#[luajit_ffi_gen::luajit_ffi]
impl ClipRect {
    #[bind(meta = false)]
    pub fn push(r: &mut Renderer, x: f32, y: f32, sx: f32, sy: f32) {
        let vp_size = r.target_size();
        r.data.clip_rect.push(vp_size, x, y, sx, sy);
    }

    #[bind(meta = false)]
    pub fn push_combined(r: &mut Renderer, x: f32, y: f32, sx: f32, sy: f32) {
        let vp_size = r.target_size();
        r.data.clip_rect.push_combined(vp_size, x, y, sx, sy);
    }

    #[bind(meta = false)]
    pub fn push_disabled(r: &mut Renderer) {
        let vp_size = r.target_size();
        r.data.clip_rect.push_disabled(vp_size);
    }

    #[bind(meta = false)]
    pub fn push_transform(r: &mut Renderer, tx: f32, ty: f32, sx: f32, sy: f32) {
        let vp_size = r.target_size();
        r.data.clip_rect.push_transform(vp_size, tx, ty, sx, sy);
    }

    #[bind(meta = false)]
    pub fn pop(r: &mut Renderer) {
        let vp_size = r.target_size();
        r.data.clip_rect.pop(vp_size);
    }

    #[bind(meta = false)]
    pub fn pop_transform(r: &mut Renderer) {
        let vp_size = r.target_size();
        r.data.clip_rect.pop_transform(vp_size);
    }
}

/// Clip-rect stack, owned by `Renderer` (was `thread_local! CLIP_MANAGER`) -
/// the scissor state belongs with the renderer that records the passes. Its
/// methods are pure CPU bookkeeping: they return the scissor update to apply
/// rather than touching `Renderer` themselves, since they're called
/// through `renderer.clip_rect`, which already holds `Renderer` borrowed.
pub struct ClipManager {
    transforms: [ClipRectTransform; MAX_STACK_DEPTH],
    transforms_count: usize,
    rects: [ClipRect; MAX_STACK_DEPTH],
    rects_count: usize,
}

impl ClipManager {
    pub fn new() -> Self {
        Self {
            transforms: [ClipRectTransform {
                tx: 0.,
                ty: 0.,
                sx: 0.,
                sy: 0.,
            }; MAX_STACK_DEPTH],
            transforms_count: 0,
            rects: [ClipRect {
                x: 0.,
                y: 0.,
                sx: 0.,
                sy: 0.,
                enabled: false,
            }; MAX_STACK_DEPTH],
            rects_count: 0,
        }
    }

    /// The scissor the current stack asks for, against a target of
    /// `vp_size`.
    pub fn desired(&mut self, vp_size: IVec2) -> ScissorUpdate {
        if self.rects_count > 0 {
            self.activate(vp_size)
        } else {
            ScissorUpdate::Disable
        }
    }

    #[inline]
    fn transform_rect(&self, x: &mut f32, y: &mut f32, sx: &mut f32, sy: &mut f32) {
        if self.transforms_count > 0 {
            let t = &self.transforms[self.transforms_count - 1];
            *x = t.sx * *x + t.tx;
            *y = t.sy * *y + t.ty;
            *sx *= t.sx;
            *sy *= t.sy;
        }
    }

    fn activate(&mut self, vp_size: IVec2) -> ScissorUpdate {
        let rect = &mut self.rects[self.rects_count - 1];
        if !rect.enabled {
            return ScissorUpdate::Disable;
        }

        let mut x = rect.x;
        let mut y = rect.y;
        let mut sx = rect.sx;
        let mut sy = rect.sy;

        self.transform_rect(&mut x, &mut y, &mut sx, &mut sy);

        ScissorUpdate::Set {
            x: x as i32,
            y: vp_size.y - (y + sy) as i32,
            // A rectangle clipped away entirely has a negative extent, which a
            // scissor rect cannot hold, so it becomes empty.
            width: (sx as i32).max(0),
            height: (sy as i32).max(0),
        }
    }

    fn push_rect_intern(
        &mut self,
        vp_size: IVec2,
        x: f32,
        y: f32,
        sx: f32,
        sy: f32,
    ) -> ScissorUpdate {
        if self.rects_count >= MAX_STACK_DEPTH {
            panic!("ClipRect.Push: Maximum stack depth {MAX_STACK_DEPTH} exceeded");
        }

        let rect = &mut self.rects[self.rects_count];
        rect.x = x;
        rect.y = y;
        rect.sx = sx;
        rect.sy = sy;
        rect.enabled = true;

        self.rects_count += 1;
        self.activate(vp_size)
    }

    fn push_transform_intern(&mut self, tx: f32, ty: f32, sx: f32, sy: f32) {
        if self.transforms_count >= MAX_STACK_DEPTH {
            panic!("ClipRect.PushTransform: Maximum stack depth {MAX_STACK_DEPTH} exceeded");
        }

        let transform = &mut self.transforms[self.transforms_count];
        transform.tx = tx;
        transform.ty = ty;
        transform.sx = sx;
        transform.sy = sy;

        self.transforms_count += 1;
    }

    fn push(&mut self, vp_size: IVec2, x: f32, y: f32, sx: f32, sy: f32) -> Option<ScissorUpdate> {
        Some(self.push_rect_intern(vp_size, x, y, sx, sy))
    }

    fn push_combined(
        &mut self,
        vp_size: IVec2,
        x: f32,
        y: f32,
        sx: f32,
        sy: f32,
    ) -> Option<ScissorUpdate> {
        if self.rects_count > 0 {
            let curr = self.rects[self.rects_count - 1];
            if curr.enabled {
                let max_x = x + sx;
                let max_y = y + sy;
                let x = f32::max(x, curr.x);
                let y = f32::max(y, curr.y);
                let sx = f32::min(max_x, curr.x + curr.sx) - x;
                let sy = f32::min(max_y, curr.y + curr.sy) - y;

                return Some(self.push_rect_intern(vp_size, x, y, sx, sy));
            }
        }
        Some(self.push_rect_intern(vp_size, x, y, sx, sy))
    }

    fn push_disabled(&mut self, vp_size: IVec2) -> Option<ScissorUpdate> {
        if self.rects_count >= MAX_STACK_DEPTH {
            panic!("ClipRect_PushDisabled: Maximum stack depth exceeded");
        }

        let rect = &mut self.rects[self.rects_count];
        rect.enabled = false;

        self.rects_count += 1;
        Some(self.activate(vp_size))
    }

    fn push_transform(
        &mut self,
        vp_size: IVec2,
        tx: f32,
        ty: f32,
        sx: f32,
        sy: f32,
    ) -> Option<ScissorUpdate> {
        self.push_transform_intern(tx, ty, sx, sy);

        (self.rects_count > 0).then(|| self.activate(vp_size))
    }

    fn pop(&mut self, vp_size: IVec2) -> Option<ScissorUpdate> {
        if self.rects_count == 0 {
            panic!("ClipRect_Pop: Attempting to pop an empty stack");
        }
        self.rects_count -= 1;

        if self.rects_count > 0 {
            Some(self.activate(vp_size))
        } else {
            Some(ScissorUpdate::Disable)
        }
    }

    fn pop_transform(&mut self, vp_size: IVec2) -> Option<ScissorUpdate> {
        if self.transforms_count == 0 {
            panic!("ClipRect_PopTransform: Attempting to pop an empty stack");
        }
        self.transforms_count -= 1;

        (self.rects_count > 0).then(|| self.activate(vp_size))
    }
}

impl Default for ClipManager {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::ScissorUpdate;

    fn set(x: i32, y: i32, width: i32, height: i32) -> ScissorUpdate {
        ScissorUpdate::Set {
            x,
            y,
            width,
            height,
        }
    }

    #[test]
    fn within_is_the_overlap() {
        assert_eq!(set(0, 0, 10, 10).within(None), set(0, 0, 10, 10));
        assert_eq!(
            ScissorUpdate::Disable.within(Some([1, 2, 3, 4])),
            set(1, 2, 3, 4)
        );
        assert_eq!(
            set(0, 0, 10, 10).within(Some([5, 5, 10, 10])),
            set(5, 5, 5, 5)
        );
        // No overlap: an empty rectangle, never a negative one.
        assert_eq!(set(0, 0, 4, 4).within(Some([8, 8, 2, 2])), set(8, 8, 0, 0));
    }
}
