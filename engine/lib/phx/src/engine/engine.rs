use std::cell::RefCell;

use glam::*;
use internal::EngineSettings;
use mlua::{Function, Lua};
use tracing::*;
use winit::dpi::*;
use winit::event_loop::*;

use super::{EventBus, MainLoop, TaskQueue};
use crate::input::*;
use crate::logging::init_log;
use crate::render::Renderer;
use crate::rf::*;
use crate::system::*;
use crate::ui::hmgui::HmGui;
use crate::window::*;

thread_local! {
    /// Set while `catch_panic_quietly` runs: a panic in there is handled by
    /// its caller, so the panic hook neither reports it nor raises it in Lua.
    static PANIC_EXPECTED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Run `f`, catching a panic in it as an `Err` that the caller handles
/// (a fallback): the engine's panic hook stays quiet about it, instead of
/// turning it into a Lua error that ends the script that called in.
pub fn catch_panic_quietly<R>(f: impl FnOnce() -> R) -> std::thread::Result<R> {
    let was = PANIC_EXPECTED.with(|c| c.replace(true));
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(f));
    PANIC_EXPECTED.with(|c| c.set(was));
    result
}

/// A panic reached the FFI boundary of `function` (it has unwound; nothing
/// is half-done in Rust any more): the game's Lua error handler prints it
/// with the Lua traceback and writes the crash report, then the run ends.
#[allow(clippy::exit)] // ending the run is the point: the panic left no way on
fn on_ffi_panic(function: &str, message: &str) {
    let error = format!("engine error in {function}: {message}");
    let handled = CURRENT_LUA_CTX.with_borrow(|v| {
        let Some(ctx) = v else { return false };
        let lua = ctx.as_ref();
        match lua.globals().get::<Function>("HandleEngineError") {
            Ok(handler) => handler.call::<()>(error.clone()).is_ok(),
            Err(_) => false,
        }
    });
    if !handled {
        error!("{error}");
    }
    // Written by the Lua handler already, or now without its traceback
    crate::crash::write_report(&error, "");
    crate::crash_upload::finish();
    std::process::exit(1);
}

pub struct Engine {
    pub init_time: TimeStamp,
    pub window: Window,
    pub cache: CachedWindow,
    pub hmgui: HmGui,
    pub input: Input,
    pub exit_app: bool,
    pub event_bus: EventBus,
    pub task_queue: TaskQueue,
    pub renderer: Renderer,
    pub lua: Rf<Lua>,
    /// Set from `settings.present_mode` (the `meridian --present-mode` flag),
    /// which forces the swap interval regardless of what Lua requests via
    /// `Window:setPresentMode`. `None` means scripts control it normally.
    present_mode_override: Option<PresentMode>,
    /// Whether `changed_window` has already logged that a script's present
    /// mode request was overridden - logged once, not every frame.
    present_mode_override_logged: bool,
    /// None when headless (`--headless`): no window and no GPU.
    pub winit_window: Option<WinitWindow>,
    /// The platform cursors made from `window.cursor_images`, by id (None
    /// where the platform refused the image).
    custom_cursors: Vec<Option<winit::window::CustomCursor>>,
    /// Pending `request_inner_size` whose result was asynchronous (`None`);
    /// reconciled against `inner_size()` on the next frame in case the window
    /// manager declined or clamped the request.
    size_request: Option<PhysicalSize<u32>>,
    /// Last cursor grab mode actually applied to winit (may differ from
    /// `window.cursor.grab_mode` while unfocused in a background run).
    applied_grab: CursorGrabMode,
    /// Last cursor visibility actually applied to winit (may differ from
    /// `window.cursor.visible` while unfocused in a background run).
    applied_cursor_visible: bool,
}

// This thread local variable contains a ref counted instance of the current Lua VM.
// This is used by the panic hook to tell the Lua VM to generate backtrace.
thread_local! {
    static CURRENT_LUA_CTX: RefCell<Option<Rf<Lua>>> = const { RefCell::new(None) };
}

fn is_background_flag_enabled(value: Option<&str>) -> bool {
    value.is_some_and(|v| !v.is_empty() && v != "0")
}

fn run_in_background_from_env(meridian: Option<&str>, ltheory: Option<&str>) -> bool {
    is_background_flag_enabled(meridian) || is_background_flag_enabled(ltheory)
}

/// Whether this run should stay out of the user's way: keep the window
/// inactive and windowed, and leave the cursor alone until the window is
/// focused. Opt-in via `MERIDIAN_BACKGROUND` (or `LTHEORY_BACKGROUND` for
/// upstream compatibility) set to any non-empty value other than `"0"`.
pub(crate) fn run_in_background() -> bool {
    run_in_background_from_env(
        std::env::var("MERIDIAN_BACKGROUND").ok().as_deref(),
        std::env::var("LTHEORY_BACKGROUND").ok().as_deref(),
    )
}

fn should_leave_cursor_alone(background: bool, has_focus: bool) -> bool {
    background && !has_focus
}

fn desired_cursor_grab(requested: CursorGrabMode, leave_cursor_alone: bool) -> CursorGrabMode {
    if leave_cursor_alone {
        CursorGrabMode::None
    } else {
        requested
    }
}

fn desired_cursor_visible(requested: bool, leave_cursor_alone: bool) -> bool {
    if leave_cursor_alone { true } else { requested }
}

#[cfg(target_os = "windows")]
fn build_event_loop() -> EventLoop<()> {
    use winit::platform::windows::EventLoopBuilderExtWindows;
    EventLoop::builder()
        .with_any_thread(true)
        .build()
        .expect("Failed to build event loop")
}

#[cfg(target_os = "macos")]
fn build_event_loop() -> EventLoop<()> {
    use winit::platform::macos::EventLoopBuilderExtMacOS;
    EventLoop::builder()
        .with_activate_ignoring_other_apps(!run_in_background())
        .build()
        .expect("Failed to build event loop")
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
fn build_event_loop() -> EventLoop<()> {
    EventLoop::builder()
        .build()
        .expect("Failed to build event loop")
}

impl Engine {
    /// `event_loop` None: headless, with no window and a renderer without a
    /// GPU (every draw is dropped); the game's own logic runs as usual.
    pub fn new(event_loop: Option<&ActiveEventLoop>, settings: &'static EngineSettings) -> Self {
        // Unsafe is required for FFI and JIT libs
        #[allow(unsafe_code)] // TODO: remove
        let lua = Rf::new(unsafe { Lua::unsafe_new() });

        // A panic in engine code: logged and recorded for the crash report.
        // Lua is never called from in here (the VM may be in the middle of
        // the FFI call that panicked). On the Lua thread the panic unwinds to
        // that call's wrapper, where `on_ffi_panic` reports it with the Lua
        // traceback; on any other thread nothing will, so it is reported here.
        std::panic::set_hook(Box::new(|panic_info| {
            if PANIC_EXPECTED.with(|c| c.get()) {
                warn!("Handled panic in engine code: {panic_info}");
                return;
            }
            let backtrace = std::backtrace::Backtrace::force_capture().to_string();
            let message = format!("{panic_info}");
            error!(
                "Panic in engine code: {message}\n{}",
                crate::crash::trim_backtrace(&backtrace)
            );
            crate::crash::record_panic(&message, &backtrace);
            let on_lua_thread = CURRENT_LUA_CTX.with_borrow(|v| v.is_some());
            if !on_lua_thread {
                let thread = std::thread::current();
                let name = thread.name().unwrap_or("unnamed");
                crate::crash::write_report(&format!("panic on thread '{name}': {message}"), "");
                crate::crash_upload::finish();
                std::process::exit(1);
            }
        }));
        internal::set_ffi_panic_handler(on_ffi_panic);
        crate::crash::set_build(&settings.build);

        // Create window.
        let present_mode_override = settings.present_mode.map(PresentMode::from);
        let mut window = Window::default();
        if let Some(mode) = present_mode_override {
            info!("Present mode forced to {mode:?} by --present-mode");
            window.present_mode = mode;
        }
        let cache = CachedWindow {
            window: window.clone(),
        };
        let scale_factor = window.scale_factor();
        let (winit_window, mut renderer) = match event_loop {
            Some(event_loop) => {
                let winit_window = WinitWindow::new(event_loop, &window);
                // Every GPU-touching type submits through this renderer - see
                // doc/engine/render-thread.md. The surface bundle moves to the
                // render thread for good; frame end goes through
                // `renderer.end_frame_triple_buffered()`, driven from
                // `MainLoop::about_to_wait`.
                let bundle = winit_window
                    .create_wgpu_surface(
                        window.present_mode,
                        window.width() as u32,
                        window.height() as u32,
                    )
                    .expect("Failed to create wgpu surface bundle for renderer");
                let renderer = Renderer::start(bundle).expect("Failed to start renderer");
                (Some(winit_window), renderer)
            }
            None => {
                info!("Headless: no window, no GPU");
                (None, Renderer::without_gpu())
            }
        };

        // Optional live stats dashboard (feature `stats-server`, activated by
        // the meridian `--stats-server <port>` flag).
        #[cfg(feature = "stats-server")]
        {
            let sink = crate::render::start_stats_server(settings.stats_port);
            renderer.attach_stats_sink(sink);
        }

        let hmgui = HmGui::new(&mut renderer, scale_factor);

        Self {
            init_time: TimeStamp::now(),
            window,
            cache,
            winit_window,
            hmgui,
            input: Default::default(),
            exit_app: false,
            event_bus: EventBus::new(),
            task_queue: TaskQueue::new(),
            lua,
            renderer,
            present_mode_override,
            present_mode_override_logged: false,
            custom_cursors: Vec::new(),
            size_request: None,
            applied_grab: CursorGrabMode::None,
            applied_cursor_visible: true,
        }
    }

    pub fn entry(settings: &'static EngineSettings) {
        // Before the log starts: macOS launches an app with "/" as its working
        // directory, which is read-only.
        if !settings.entry_point.exists() {
            // If we can't find it, set the current dir to one above the executable path and try that instead.
            let mut dir = std::env::current_exe().expect("Cannot get the path to the executable");
            dir.pop();
            dir.pop();
            std::env::set_current_dir(dir).expect("Cannot change folder to parent");

            if !settings.entry_point.exists() {
                panic!(
                    "Can't find script entrypoint: {}",
                    settings.entry_point.display()
                );
            }
        }

        // Keep log till the end of the execution
        let _log = init_log(settings);

        // Reports from earlier runs go out before any script runs, so a game
        // that dies while starting up still sends them (not headless: a sim
        // or CI run is no player's launch)
        if !settings.headless {
            crate::crash_upload::upload_at_launch();
        }

        let mut app_state = MainLoop {
            engine: None,
            settings,
        };

        if settings.headless {
            app_state.run_headless();
            return;
        }

        if let Err(err) = build_event_loop().run_app(&mut app_state) {
            error!("Event loop error: {err}");
        }
        crate::crash_upload::finish();
    }

    pub fn call_lua(&self, func_name: &str) -> Result<(), mlua::Error> {
        Self::call_lua_with(&self.lua, func_name)
    }

    /// Invoke a global Lua function without holding a borrow on `Engine`,
    /// so Lua callbacks into `Engine_*` FFI functions do not alias `&mut Engine`.
    pub fn call_lua_with(lua_ref: &Rf<Lua>, func_name: &str) -> Result<(), mlua::Error> {
        CURRENT_LUA_CTX.with_borrow_mut(|v| *v = Some(lua_ref.clone()));

        let lua = lua_ref.as_ref();
        let lua_func: Function = lua
            .globals()
            .get(func_name)
            .unwrap_or_else(|err| panic!("Unknown function {func_name}. Error: {err}"));
        let result = lua_func.call::<()>(());

        CURRENT_LUA_CTX.with_borrow_mut(|v| *v = None);

        result
    }

    /// The cursor changes a script made through Input, into the window.
    pub fn apply_user_changes(&mut self) {
        for user_change in self.input.user_changes() {
            match user_change {
                UserChange::CursorVisible(visible) => self.window.cursor.visible = *visible,
                UserChange::CursorPosition(x, y) => {
                    self.window.set_cursor_position(Some(Vec2::new(*x, *y)))
                }
            }
        }
    }

    /// Adopt an actual physical window size reported by winit (ignoring
    /// zero-sized minimized windows) and forward it to the renderer.
    fn adopt_window_size(&mut self, size: PhysicalSize<u32>) {
        if size.width == 0 || size.height == 0 {
            return;
        }
        self.window
            .resolution
            .set_physical_resolution(size.width, size.height);
        self.renderer.try_resize(size.width, size.height);
    }

    /// Apply changes to `self.window.mode`, keeping background runs windowed.
    fn apply_window_mode(&mut self, winit_window: &WinitWindow) {
        if self.window.mode == self.cache.window.mode {
            return;
        }

        if run_in_background() && self.window.mode != WindowMode::Windowed {
            info!(
                "Ignoring script's {:?} request - keeping window windowed in background mode",
                self.window.mode
            );
            self.window.mode = WindowMode::Windowed;
            return;
        }

        match self.window.mode {
            WindowMode::BorderlessFullscreen => {
                // Choose the monitor explicitly (primary monitor recommended)
                let monitor = winit_window.window().primary_monitor();
                if let Some(monitor) = monitor {
                    // Apply borderless fullscreen
                    let fullscreen = winit::window::Fullscreen::Borderless(Some(monitor.clone()));
                    winit_window.window().set_fullscreen(Some(fullscreen));

                    // Force correct position at monitor origin
                    let pos = monitor.position();
                    winit_window.window().set_outer_position(pos);
                }
            }
            WindowMode::Fullscreen => {
                let monitor = winit_window
                    .window()
                    .current_monitor()
                    .or_else(|| winit_window.window().primary_monitor());
                let fullscreen = monitor
                    .as_ref()
                    .and_then(get_best_videomode)
                    .map(winit::window::Fullscreen::Exclusive)
                    .unwrap_or_else(|| winit::window::Fullscreen::Borderless(monitor));
                winit_window.window().set_fullscreen(Some(fullscreen));
            }
            WindowMode::SizedFullscreen => {
                let monitor = winit_window
                    .window()
                    .current_monitor()
                    .or_else(|| winit_window.window().primary_monitor());
                let fullscreen = monitor
                    .as_ref()
                    .and_then(|m| {
                        get_fitting_videomode(
                            m,
                            self.window.width() as u32,
                            self.window.height() as u32,
                        )
                    })
                    .map(winit::window::Fullscreen::Exclusive)
                    .unwrap_or_else(|| winit::window::Fullscreen::Borderless(monitor));
                winit_window.window().set_fullscreen(Some(fullscreen));
            }
            WindowMode::Windowed => {
                winit_window.window().set_fullscreen(None);

                // Restore cached position for windowed mode
                if let Some(position) = winit_window_position(
                    &self.window.position,
                    &self.window.resolution,
                    winit_window.window().available_monitors(),
                    winit_window.window().primary_monitor(),
                    winit_window.window().current_monitor(),
                ) {
                    winit_window.window().set_outer_position(position);
                }
            }
        }
    }

    // Apply user changes, and then detect changes to the window and update the winit window accordingly.
    pub fn changed_window(&mut self, event_loop: &ActiveEventLoop) {
        self.apply_user_changes();

        // Suspend/resume needs no action: the surface lives on the render
        // thread for the whole run.
        self.window.state = None;

        // Headless: nothing to change
        let Some(winit_window) = self.winit_window.take() else {
            self.cache.window = self.window.clone();
            return;
        };

        let background = run_in_background();
        let leave_cursor_alone =
            should_leave_cursor_alone(background, winit_window.window().has_focus());

        // Update title
        if self.window.title != self.cache.window.title {
            winit_window.window().set_title(self.window.title.as_str());
        }

        // === Handle window mode changes ===
        self.apply_window_mode(&winit_window);

        // === Handle resolution changes ===
        if self.window.resolution != self.cache.window.resolution {
            let width = self.window.resolution.physical_width();
            let height = self.window.resolution.physical_height();
            let physical_size = PhysicalSize::new(width, height);

            match winit_window.window().request_inner_size(physical_size) {
                Some(actual) => {
                    self.size_request = None;
                    self.adopt_window_size(actual);
                }
                None => {
                    self.size_request = Some(physical_size);
                }
            }
        } else if let Some(requested) = self.size_request.take() {
            let actual = winit_window.window().inner_size();
            if actual != requested {
                self.adopt_window_size(actual);
            }
        }

        // === Handle cursor position ===
        if !leave_cursor_alone
            && self.window.physical_cursor_position()
                != self.cache.window.physical_cursor_position()
            && let Some(physical_position) = self.window.physical_cursor_position()
        {
            let inner_size = winit_window.window().inner_size();

            let position = PhysicalPosition::new(
                physical_position.x,
                inner_size.height as f32 - physical_position.y,
            );

            if let Err(err) = winit_window.window().set_cursor_position(position) {
                error!("Could not set cursor position: {:?}", err);
            }
        }

        // === Handle cursors, grab, visibility ===
        // Custom images loaded since the last frame become platform cursors.
        while self.custom_cursors.len() < self.window.cursor_images.len() {
            let image = &self.window.cursor_images[self.custom_cursors.len()];
            let cursor = match winit::window::CustomCursor::from_rgba(
                image.rgba.clone(),
                image.width,
                image.height,
                image.hot_x,
                image.hot_y,
            ) {
                Ok(source) => Some(event_loop.create_custom_cursor(source)),
                Err(err) => {
                    error!(
                        "Could not make custom cursor {}: {err}",
                        self.custom_cursors.len()
                    );
                    None
                }
            };
            self.custom_cursors.push(cursor);
        }

        if self.window.cursor.icon != self.cache.window.cursor.icon
            || self.window.cursor.image != self.cache.window.cursor.image
        {
            let custom = usize::try_from(self.window.cursor.image)
                .ok()
                .and_then(|id| self.custom_cursors.get(id).cloned().flatten());
            match custom {
                Some(cursor) => winit_window.window().set_cursor(cursor),
                None => winit_window
                    .window()
                    .set_cursor(convert_cursor_icon(self.window.cursor.icon)),
            }
        }

        let target_grab = desired_cursor_grab(self.window.cursor.grab_mode, leave_cursor_alone);
        if target_grab != self.applied_grab {
            if target_grab != CursorGrabMode::None {
                if !background && !winit_window.window().has_focus() {
                    winit_window.window().focus_window();
                }
                let inner_size = winit_window.window().inner_size();
                let center = PhysicalPosition::new(
                    inner_size.width as f64 / 2.0,
                    inner_size.height as f64 / 2.0,
                );
                if let Err(err) = winit_window.window().set_cursor_position(center) {
                    warn!("Could not center cursor before grab: {err}");
                }
            }
            attempt_grab(winit_window.window(), target_grab);
            self.applied_grab = target_grab;
        }

        let target_visible = desired_cursor_visible(self.window.cursor.visible, leave_cursor_alone);
        if target_visible != self.applied_cursor_visible {
            winit_window.window().set_cursor_visible(target_visible);
            self.applied_cursor_visible = target_visible;
        }

        if self.window.cursor.hit_test != self.cache.window.cursor.hit_test
            && let Err(err) = winit_window
                .window()
                .set_cursor_hittest(self.window.cursor.hit_test)
        {
            self.window.cursor.hit_test = self.cache.window.cursor.hit_test;
            warn!(
                "Could not set cursor hit test for window {:?}: {:?}",
                self.window.title, err
            );
        }

        // === Handle decorations & resizable ===
        if self.window.decorations != self.cache.window.decorations
            && self.window.decorations != winit_window.window().is_decorated()
        {
            winit_window
                .window()
                .set_decorations(self.window.decorations);
        }

        if self.window.resizable != self.cache.window.resizable
            && self.window.resizable != winit_window.window().is_resizable()
        {
            winit_window.window().set_resizable(self.window.resizable);
        }

        // === Handle resize constraints ===
        if self.window.resize_constraints != self.cache.window.resize_constraints {
            let constraints = self.window.resize_constraints.check_constraints();
            let min_inner_size = LogicalSize {
                width: constraints.min_width,
                height: constraints.min_height,
            };
            let max_inner_size = LogicalSize {
                width: constraints.max_width,
                height: constraints.max_height,
            };

            winit_window
                .window()
                .set_min_inner_size(Some(min_inner_size));
            if constraints.max_width.is_finite() && constraints.max_height.is_finite() {
                winit_window
                    .window()
                    .set_max_inner_size(Some(max_inner_size));
            }
        }

        // === Handle window position for windowed mode only ===
        if self.window.mode == WindowMode::Windowed
            && self.window.position != self.cache.window.position
            && let Some(position) = winit_window_position(
                &self.window.position,
                &self.window.resolution,
                winit_window.window().available_monitors(),
                winit_window.window().primary_monitor(),
                winit_window.window().current_monitor(),
            )
        {
            let should_set = match winit_window.window().outer_position() {
                Ok(current_position) => current_position != position,
                _ => true,
            };

            if should_set {
                winit_window.window().set_outer_position(position);
            }
        }

        // === Handle maximize / minimize requests ===
        if let Some(maximized) = self.window.internal.take_maximize_request() {
            winit_window.window().set_maximized(maximized);
        }

        if let Some(minimized) = self.window.internal.take_minimize_request() {
            winit_window.window().set_minimized(minimized);
        }

        // === Handle internal cursor position requests ===
        // Always drain pending warps so stale startup requests do not fire
        // later when the user clicks the window.
        if let Some(position) = self.window.internal.take_cursor_position_request()
            && !leave_cursor_alone
        {
            winit_window
                .window()
                .set_cursor_position(PhysicalPosition::new(position.x, position.y))
                .unwrap_or_else(|err| {
                    error!("Could not set cursor position: {:?}", err);
                });
        }

        // === Focus ===
        if !background && self.window.focused != self.cache.window.focused && self.window.focused {
            winit_window.window().focus_window();
        }

        // === Present mode / IME / themes ===
        if self.window.present_mode != self.cache.window.present_mode {
            if let Some(forced_mode) = self.present_mode_override {
                // CLI (`meridian --present-mode`) wins over the script - restore
                // the forced mode so this branch doesn't keep re-firing, and
                // let the operator know their script's request was ignored.
                self.window.present_mode = forced_mode;
                if !self.present_mode_override_logged {
                    info!(
                        "Ignoring script's present mode request - overridden by --present-mode ({forced_mode:?})"
                    );
                    self.present_mode_override_logged = true;
                }
            } else {
                // The surface lives on the render thread, so the new mode is
                // applied there through a command.
                self.renderer.set_present_mode(self.window.present_mode);
            }
        }

        if self.window.ime_enabled != self.cache.window.ime_enabled {
            winit_window
                .window()
                .set_ime_allowed(self.window.ime_enabled);
        }

        if self.window.ime_position != self.cache.window.ime_position {
            let position =
                LogicalPosition::new(self.window.ime_position.x, self.window.ime_position.y);
            let width = self.window.resolution.physical_width();
            let height = self.window.resolution.physical_height();
            let physical_size = PhysicalSize::new(width, height);
            winit_window
                .window()
                .set_ime_cursor_area(position, physical_size);
        }

        if self.window.window_theme != self.cache.window.window_theme {
            winit_window
                .window()
                .set_theme(self.window.window_theme.map(convert_window_theme));
        }

        // === Update cache at the end ===
        self.cache.window = self.window.clone();
        self.winit_window = Some(winit_window);
    }

    /// Force the next `changed_window` pass to re-apply the cursor's grab mode
    /// and visibility after regaining focus.
    pub(crate) fn reapply_cursor(&mut self) {
        self.applied_grab = CursorGrabMode::None;
        self.applied_cursor_visible = !self.window.cursor.visible;
    }
}

/// Engine entry point called by the `meridian` launcher.
///
/// `settings` points at a leaked [`EngineSettings`] owned by the launcher;
/// the engine borrows it for the whole run and never drops it.
#[allow(unsafe_code, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn Engine_Entry(settings: &'static EngineSettings) {
    Engine::entry(settings)
}

#[luajit_ffi_gen::luajit_ffi]
impl Engine {
    pub fn window(&mut self) -> &mut Window {
        &mut self.window
    }

    pub fn input(&mut self) -> &mut Input {
        &mut self.input
    }

    pub fn event_bus(&mut self) -> &mut EventBus {
        &mut self.event_bus
    }

    pub fn task_queue(&mut self) -> &mut TaskQueue {
        &mut self.task_queue
    }

    #[bind(name = "HmGui")]
    pub fn hmgui(&mut self) -> &mut HmGui {
        &mut self.hmgui
    }

    pub fn renderer(&mut self) -> &mut Renderer {
        &mut self.renderer
    }

    pub fn abort() {
        std::process::abort();
    }

    pub fn get_bits() -> i32 {
        8_usize.wrapping_mul(std::mem::size_of::<*mut libc::c_void>()) as i32
    }

    /// Return time passed since engine start.
    pub fn get_time(&self) -> f64 {
        self.init_time.get_elapsed()
    }

    /// Whether this run has no window and no GPU (`--headless`): drawing
    /// is dropped, and the game may skip it.
    pub fn is_headless(&self) -> bool {
        self.winit_window.is_none()
    }

    /// Whether the console log is in colour (ANSI codes in a message show).
    pub fn console_color() -> bool {
        crate::logging::console_color()
    }

    /// Something in progress, for a crash report ("generating station X"),
    /// until `pop_context`.
    pub fn push_context(text: &str) {
        crate::crash::push_context(text);
    }

    /// The last `push_context` is done.
    pub fn pop_context() {
        crate::crash::pop_context();
    }

    /// A fact for a crash report (`scenario`, `seed` ...); "" removes it.
    pub fn set_crash_fact(key: &str, value: &str) {
        crate::crash::set_fact(key, value);
    }

    /// Write the crash report (once a run) for `message`, with the Lua
    /// traceback `lua_trace`; its path, or "" if it could not be written.
    pub fn write_crash_report(message: &str, lua_trace: &str) -> String {
        crate::crash::write_report(message, lua_trace)
            .map(|p| p.display().to_string())
            .unwrap_or_default()
    }

    /// Whether the GPU device was lost: nothing drawn reaches the screen
    /// any more, and only a restart brings it back.
    pub fn gpu_lost() -> bool {
        crate::render::gpu_status::is_lost()
    }

    /// What went wrong with the GPU this run (the device lost, the first
    /// error it reported), or "" when nothing did.
    pub fn gpu_problem() -> String {
        crate::render::gpu_status::describe()
    }

    pub fn get_version() -> &'static str {
        env!("PHX_VERSION")
    }

    pub fn exit(&mut self) {
        self.exit_app = true;
    }

    pub fn terminate() {
        crate::crash_upload::finish();
        std::process::exit(0);
    }

    pub fn update() {
        Profiler::begin("Engine_Update");
        Profiler::end();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn background_env_parsing() {
        assert!(!run_in_background_from_env(None, None));
        assert!(!run_in_background_from_env(Some(""), None));
        assert!(!run_in_background_from_env(Some("0"), None));
        assert!(!run_in_background_from_env(None, Some("")));
        assert!(!run_in_background_from_env(None, Some("0")));
        assert!(!run_in_background_from_env(Some("0"), Some("0")));
        assert!(!run_in_background_from_env(Some(""), Some("0")));

        assert!(run_in_background_from_env(Some("1"), None));
        assert!(run_in_background_from_env(Some("true"), None));
        assert!(run_in_background_from_env(None, Some("1")));
        assert!(run_in_background_from_env(None, Some("yes")));
        assert!(run_in_background_from_env(Some("0"), Some("1")));
        assert!(run_in_background_from_env(Some("1"), Some("0")));
    }

    #[test]
    fn cursor_decisions_background_unfocused() {
        let leave_alone = should_leave_cursor_alone(true, false);
        assert!(leave_alone);
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::Locked, leave_alone),
            CursorGrabMode::None
        );
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::Confined, leave_alone),
            CursorGrabMode::None
        );
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::None, leave_alone),
            CursorGrabMode::None
        );
        assert!(desired_cursor_visible(false, leave_alone));
        assert!(desired_cursor_visible(true, leave_alone));
    }

    #[test]
    fn cursor_decisions_background_focused() {
        let leave_alone = should_leave_cursor_alone(true, true);
        assert!(!leave_alone);
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::Locked, leave_alone),
            CursorGrabMode::Locked
        );
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::Confined, leave_alone),
            CursorGrabMode::Confined
        );
        assert_eq!(
            desired_cursor_grab(CursorGrabMode::None, leave_alone),
            CursorGrabMode::None
        );
        assert!(!desired_cursor_visible(false, leave_alone));
        assert!(desired_cursor_visible(true, leave_alone));
    }

    #[test]
    fn cursor_decisions_foreground() {
        for has_focus in [false, true] {
            let leave_alone = should_leave_cursor_alone(false, has_focus);
            assert!(!leave_alone);
            assert_eq!(
                desired_cursor_grab(CursorGrabMode::Locked, leave_alone),
                CursorGrabMode::Locked
            );
            assert_eq!(
                desired_cursor_grab(CursorGrabMode::Confined, leave_alone),
                CursorGrabMode::Confined
            );
            assert!(!desired_cursor_visible(false, leave_alone));
            assert!(desired_cursor_visible(true, leave_alone));
        }
    }
}
