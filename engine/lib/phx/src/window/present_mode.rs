/// The presentation mode specifies when a frame is presented to the window.
///
/// `Vsync` will cap the framerate by the display refresh rate, while `NoVsync` will present as fast as possible.
#[luajit_ffi_gen::luajit_ffi]
#[derive(Default, Copy, Clone, Debug, PartialEq, Eq, Hash)]
pub enum PresentMode {
    #[default]
    Vsync = 0,
    NoVsync = 1,
}

/// Converts the `meridian --present-mode` value carried in `EngineSettings`
/// (`internal::PresentMode`, not this type - see its doc comment for why)
/// into the real present mode.
impl From<internal::PresentMode> for PresentMode {
    fn from(value: internal::PresentMode) -> Self {
        match value {
            internal::PresentMode::Vsync => Self::Vsync,
            internal::PresentMode::NoVsync => Self::NoVsync,
        }
    }
}

impl PresentMode {
    /// The wgpu mode for this one on a surface that supports `supported`.
    ///
    /// Vsync is Fifo: it waits for the display refresh and every surface has
    /// it. NoVsync is Mailbox where the surface has it: frames as fast as the
    /// GPU makes them, the newest shown at each refresh, never torn. Else
    /// Immediate (which tears), else Fifo. Immediate first (wgpu's
    /// AutoNoVsync) tore the picture wherever the window had the display to
    /// itself: a focused borderless-fullscreen window on Windows flickered,
    /// and stopped once another window had the focus and the desktop
    /// composited it again.
    pub fn to_wgpu(self, supported: &[wgpu::PresentMode]) -> wgpu::PresentMode {
        match self {
            PresentMode::Vsync => wgpu::PresentMode::Fifo,
            PresentMode::NoVsync => [wgpu::PresentMode::Mailbox, wgpu::PresentMode::Immediate]
                .into_iter()
                .find(|mode| supported.contains(mode))
                .unwrap_or(wgpu::PresentMode::Fifo),
        }
    }
}

#[cfg(test)]
mod tests {
    use wgpu::PresentMode as W;

    use super::*;

    #[test]
    fn vsync_is_fifo() {
        assert_eq!(PresentMode::Vsync.to_wgpu(&[W::Fifo, W::Mailbox]), W::Fifo);
    }

    #[test]
    fn no_vsync_prefers_mailbox_then_immediate_then_fifo() {
        let all = [W::Fifo, W::Immediate, W::Mailbox];
        assert_eq!(PresentMode::NoVsync.to_wgpu(&all), W::Mailbox);
        assert_eq!(
            PresentMode::NoVsync.to_wgpu(&[W::Fifo, W::Immediate]),
            W::Immediate
        );
        assert_eq!(PresentMode::NoVsync.to_wgpu(&[W::Fifo]), W::Fifo);
    }
}
