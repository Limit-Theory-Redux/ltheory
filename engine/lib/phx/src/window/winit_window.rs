use std::sync::Arc;

use tracing::{debug, error, info, warn};
use winit::dpi::{LogicalSize, PhysicalPosition};
use winit::monitor::MonitorHandle;

use super::{CursorGrabMode, PresentMode, Window, WindowMode, WindowPosition, WindowResolution};
use crate::engine::run_in_background;

#[derive(Debug)]
pub struct WinitWindow {
    /// Shared with the wgpu surface, which keeps the window alive for as
    /// long as it exists.
    window: Arc<winit::window::Window>,
}

impl WinitWindow {
    pub fn new(event_loop: &winit::event_loop::ActiveEventLoop, window: &Window) -> Self {
        info!("Create new window: {}", window.title);

        let mut window_attributes = winit::window::Window::default_attributes();

        // Hide window until it is properly initialized; in background runs also
        // keep it inactive so showing it does not steal focus.
        window_attributes = window_attributes
            .with_visible(false)
            .with_active(!run_in_background());
        window_attributes = match window.mode {
            WindowMode::BorderlessFullscreen => window_attributes.with_fullscreen(Some(
                winit::window::Fullscreen::Borderless(event_loop.primary_monitor()),
            )),
            WindowMode::Fullscreen => {
                let fullscreen = event_loop
                    .primary_monitor()
                    .and_then(|m| get_best_videomode(&m))
                    .map(winit::window::Fullscreen::Exclusive)
                    .unwrap_or_else(|| {
                        winit::window::Fullscreen::Borderless(event_loop.primary_monitor())
                    });
                window_attributes.with_fullscreen(Some(fullscreen))
            }
            WindowMode::SizedFullscreen => {
                let fullscreen = event_loop
                    .primary_monitor()
                    .and_then(|m| {
                        get_fitting_videomode(&m, window.width() as u32, window.height() as u32)
                    })
                    .map(winit::window::Fullscreen::Exclusive)
                    .unwrap_or_else(|| {
                        winit::window::Fullscreen::Borderless(event_loop.primary_monitor())
                    });
                window_attributes.with_fullscreen(Some(fullscreen))
            }
            WindowMode::Windowed => {
                if let Some(position) = winit_window_position(
                    &window.position,
                    &window.resolution,
                    event_loop.available_monitors(),
                    event_loop.primary_monitor(),
                    None,
                ) {
                    window_attributes = window_attributes.with_position(position);
                }

                let logical_size = LogicalSize::new(window.width(), window.height());
                if let Some(sf) = window.resolution.scale_factor_override() {
                    window_attributes.with_inner_size(logical_size.to_physical::<f64>(sf))
                } else {
                    window_attributes.with_inner_size(logical_size)
                }
            }
        };

        window_attributes = window_attributes
            .with_theme(window.window_theme.map(winit::window::Theme::from))
            .with_resizable(window.resizable)
            .with_decorations(window.decorations);

        let constraints = window.resize_constraints.check_constraints();
        let min_inner_size = LogicalSize {
            width: constraints.min_width,
            height: constraints.min_height,
        };
        let max_inner_size = LogicalSize {
            width: constraints.max_width,
            height: constraints.max_height,
        };

        window_attributes =
            if constraints.max_width.is_finite() && constraints.max_height.is_finite() {
                window_attributes
                    .with_min_inner_size(min_inner_size)
                    .with_max_inner_size(max_inner_size)
            } else {
                window_attributes.with_min_inner_size(min_inner_size)
            };

        window_attributes = window_attributes.with_title(window.title.as_str());

        let winit_window = event_loop
            .create_window(window_attributes)
            .expect("Cannot create window");

        if !run_in_background() {
            // Do not set the grab mode on window creation if it's none, this can fail on mobile
            if window.cursor.grab_mode != CursorGrabMode::None {
                attempt_grab(&winit_window, window.cursor.grab_mode);
            }

            winit_window.set_cursor_visible(window.cursor.visible);
        }

        // Do not set the cursor hittest on window creation if it's false, as it will always fail on some
        // platforms and log an unfixable warning.
        if !window.cursor.hit_test
            && let Err(err) = winit_window.set_cursor_hittest(window.cursor.hit_test)
        {
            warn!(
                "Could not set cursor hit test for window {:?}: {:?}",
                window.title, err
            );
        }

        Self {
            window: Arc::new(winit_window),
        }
    }

    pub fn window(&self) -> &winit::window::Window {
        &self.window
    }

    pub fn redraw(&self) {
        self.window.request_redraw();
    }

    /// Create the wgpu surface/device/queue bundle from this window, for the
    /// render thread to own.
    pub fn create_wgpu_surface(
        &self,
        present_mode: PresentMode,
        width: u32,
        height: u32,
    ) -> Result<crate::window::WgpuStartupBundle, crate::window::WgpuError> {
        debug!("Creating wgpu surface bundle for render thread");
        crate::window::create_surface_bundle(self.window.clone(), present_mode, width, height)
    }
}

/// Gets the "best" video mode which fits the given dimensions.
///
/// The heuristic for "best" prioritizes width, height, and refresh rate in that order.
pub fn get_fitting_videomode(
    monitor: &winit::monitor::MonitorHandle,
    width: u32,
    height: u32,
) -> Option<winit::monitor::VideoModeHandle> {
    let mut modes = monitor.video_modes().collect::<Vec<_>>();

    fn abs_diff(a: u32, b: u32) -> u32 {
        if a > b {
            return a - b;
        }
        b - a
    }

    modes.sort_by(|a, b| {
        use std::cmp::Ordering::*;
        match abs_diff(a.size().width, width).cmp(&abs_diff(b.size().width, width)) {
            Equal => {
                match abs_diff(a.size().height, height).cmp(&abs_diff(b.size().height, height)) {
                    Equal => b
                        .refresh_rate_millihertz()
                        .cmp(&a.refresh_rate_millihertz()),
                    default => default,
                }
            }
            default => default,
        }
    });

    modes.first().cloned()
}

/// Gets the "best" videomode from a monitor.
///
/// The heuristic for "best" prioritizes width, height, and refresh rate in that order.
pub fn get_best_videomode(
    monitor: &winit::monitor::MonitorHandle,
) -> Option<winit::monitor::VideoModeHandle> {
    let mut modes = monitor.video_modes().collect::<Vec<_>>();
    modes.sort_by(|a, b| {
        use std::cmp::Ordering::*;
        match b.size().width.cmp(&a.size().width) {
            Equal => match b.size().height.cmp(&a.size().height) {
                Equal => b
                    .refresh_rate_millihertz()
                    .cmp(&a.refresh_rate_millihertz()),
                default => default,
            },
            default => default,
        }
    });

    modes.first().cloned()
}

pub(crate) fn attempt_grab(winit_window: &winit::window::Window, grab_mode: CursorGrabMode) {
    let grab_result = match grab_mode {
        CursorGrabMode::None => winit_window.set_cursor_grab(winit::window::CursorGrabMode::None),
        CursorGrabMode::Confined => winit_window
            .set_cursor_grab(winit::window::CursorGrabMode::Confined)
            .or_else(|_e| winit_window.set_cursor_grab(winit::window::CursorGrabMode::Locked)),
        CursorGrabMode::Locked => winit_window
            .set_cursor_grab(winit::window::CursorGrabMode::Locked)
            .or_else(|_e| winit_window.set_cursor_grab(winit::window::CursorGrabMode::Confined)),
    };

    if let Err(err) = grab_result {
        let err_desc = match grab_mode {
            CursorGrabMode::Confined | CursorGrabMode::Locked => "grab",
            CursorGrabMode::None => "ungrab",
        };

        error!("Unable to {} cursor: {}", err_desc, err);
    }
}

/// Compute the physical window position for a given [`WindowPosition`].
// Ideally we could generify this across window backends, but we only really have winit atm
// so whatever.
pub fn winit_window_position(
    position: &WindowPosition,
    resolution: &WindowResolution,
    mut available_monitors: impl Iterator<Item = MonitorHandle>,
    primary_monitor: Option<MonitorHandle>,
    current_monitor: Option<MonitorHandle>,
) -> Option<PhysicalPosition<i32>> {
    match position {
        WindowPosition::Automatic => {
            /* Window manager will handle position */
            None
        }
        WindowPosition::Centered(monitor_selection) => {
            use super::MonitorSelection::*;
            let maybe_monitor = match monitor_selection {
                Current => {
                    if current_monitor.is_none() {
                        warn!(
                            "Can't select current monitor on window creation or cannot find current monitor!"
                        );
                    }
                    current_monitor
                }
                Primary => primary_monitor,
                Index(n) => available_monitors.nth(*n),
            };

            if let Some(monitor) = maybe_monitor {
                let screen_size = monitor.size();

                // We use the monitors scale factor here since WindowResolution.scale_factor
                // is not yet populated when windows are created at plugin setup
                let scale_factor = monitor.scale_factor();

                // Logical to physical window size
                let (width, height): (u32, u32) =
                    LogicalSize::new(resolution.width(), resolution.height())
                        .to_physical::<u32>(scale_factor)
                        .into();

                let position = PhysicalPosition {
                    x: screen_size.width.saturating_sub(width) as f64 / 2.
                        + monitor.position().x as f64,
                    y: screen_size.height.saturating_sub(height) as f64 / 2.
                        + monitor.position().y as f64,
                };

                Some(position.cast::<i32>())
            } else {
                warn!("Couldn't get monitor selected with: {monitor_selection:?}");
                None
            }
        }
        WindowPosition::At(position) => {
            Some(PhysicalPosition::new(position[0] as f64, position[1] as f64).cast::<i32>())
        }
    }
}
