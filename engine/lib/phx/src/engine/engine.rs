use std::cell::RefCell;

use glam::*;
use internal::EngineSettings;
use mlua::{Function, Lua};
use tracing::*;
use winit::dpi::*;
use winit::event_loop::*;

use super::{
    EventBus, ExitCode, ExitRequest, FrameCap, MainLoop, TaskQueue, even_fps, panic_is_expected,
};
use crate::input::*;
use crate::logging::init_log;
use crate::render::Renderer;
use crate::rf::*;
use crate::system::*;
use crate::ui::hmgui::HmGui;
use crate::window::*;

/// The longest a script can keep the window hidden after the first frame, in seconds. The first frames make
/// the pipelines a driver hasn't cached yet, which can take well over 10 s on its own.
const HELD_LIMIT_S: f64 = 30.0;

pub struct Engine {
    pub init_time: TimeStamp,
    pub window: Window,
    pub cache: CachedWindow,
    pub hmgui: HmGui,
    pub input: Input,
    pub exit_request: ExitRequest,
    pub event_bus: EventBus,
    pub task_queue: TaskQueue,
    pub renderer: Renderer,
    pub lua: Rf<Lua>,
    /// Set from `settings.present_mode` (the `ltr --present-mode` flag),
    /// which forces the swap interval regardless of what Lua requests via
    /// `Window:setPresentMode`. `None` means scripts control it normally.
    present_mode_override: Option<PresentMode>,
    /// Whether `changed_window` has already logged that a script's present
    /// mode request was overridden - logged once, not every frame.
    present_mode_override_logged: bool,
    /// The cursor grab and visibility last applied to the OS window. In background mode
    /// (`LTHEORY_BACKGROUND`) they can differ from what the script asked for: the cursor is only
    /// grabbed, hidden or moved while the window has the focus.
    applied_grab: CursorGrabMode,
    applied_cursor_visible: bool,
    /// A window size asked of the OS that no `Resized` event has answered yet (see
    /// `changed_window`).
    size_request: Option<PhysicalSize<u32>>,
    /// When the first frame began: a held window (`Window::set_held`) shows `HELD_LIMIT_S` later at the latest.
    first_frame: Option<TimeStamp>,
    /// The most frames a second a script allows (`set_max_fps`).
    pub(crate) frame_cap: FrameCap,
    pub winit_window: WinitWindow,
}

// This thread local variable contains a ref counted instance of the current Lua VM.
// This is used by the panic hook to tell the Lua VM to generate backtrace.
thread_local! {
    static CURRENT_LUA_CTX: RefCell<Option<Rf<Lua>>> = const { RefCell::new(None) };
}

#[cfg(target_os = "windows")]
fn build_event_loop() -> EventLoop<()> {
    use winit::platform::windows::EventLoopBuilderExtWindows;
    EventLoop::builder()
        .with_any_thread(true)
        .build()
        .expect("Failed to build event loop")
}

/// Whether the app runs in the background (`LTHEORY_BACKGROUND` set): its window opens without
/// taking the focus or coming to the front (`WinitWindow::new`), and the engine never asks for
/// the focus, so a run (a capture, a test) doesn't interrupt what the user is doing.
pub(crate) fn run_in_background() -> bool {
    std::env::var_os("LTHEORY_BACKGROUND").is_some()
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
    pub fn new(event_loop: &ActiveEventLoop, settings: &'static EngineSettings) -> Self {
        Metric::reset();

        // Unsafe is required for FFI and JIT libs
        #[allow(unsafe_code)] // TODO: remove
        let lua = Rf::new(unsafe { Lua::unsafe_new() });

        std::panic::set_hook(Box::new(|panic_info| {
            // A panic the engine catches and handles (`catch_expected`) is no error.
            if panic_is_expected() {
                return;
            }
            error!(
                "Panic occurred in engine code!\nMessage: {panic_info}\nBacktrace:\n{}",
                std::backtrace::Backtrace::force_capture()
            );

            let location = if let Some(location) = panic_info.location() {
                format!("{}:{}", location.file(), location.line(),)
            } else {
                "<unknown>".to_string()
            };

            let panic_message = if let Some(s) = panic_info.payload().downcast_ref::<&str>() {
                format!("panic occurred at {location} - {s}")
            } else if let Some(s) = panic_info.payload().downcast_ref::<String>() {
                format!("panic occurred at {location} - {}", s.as_str())
            } else {
                format!("panic occurred at {location}")
            };

            CURRENT_LUA_CTX.with_borrow(|v| {
                if let Some(ctx) = v {
                    let lua = ctx.as_ref();
                    let handle_error_func: Function = lua
                        .globals()
                        .get("HandleEngineError")
                        .expect("Unknown function HandleEngineError");
                    if let Err(e) = handle_error_func.call::<()>(panic_message) {
                        trace!("{}", e);
                    }
                } else {
                    error!("No Lua VM context, cannot get Lua backtrace.\n{panic_message}");
                }
            });

            std::process::exit(1);
        }));

        // Create window.
        let present_mode_override = settings.present_mode.map(PresentMode::from);
        let mut window = Window {
            title: Window::title_for_app(&settings.app_name),
            ..Default::default()
        };
        if let Some(mode) = present_mode_override {
            info!("Present mode forced to {mode:?} by --present-mode");
            window.present_mode = mode;
        }
        let cache = CachedWindow {
            window: window.clone(),
        };
        let winit_window = WinitWindow::new(event_loop, &window);
        let scale_factor = window.scale_factor();

        // Every GPU-touching type submits through this renderer - see
        // doc/engine/render-thread.md. The surface bundle moves to the render
        // thread for good; frame end goes through
        // `renderer.end_frame_triple_buffered()`, driven from
        // `MainLoop::about_to_wait`.
        let bundle = winit_window
            .create_wgpu_surface(
                window.present_mode,
                window.width() as u32,
                window.height() as u32,
            )
            .expect("Failed to create wgpu surface bundle for renderer");
        let mut renderer = Renderer::start(bundle).expect("Failed to start renderer");

        // Optional live stats dashboard (feature `stats-server`, activated by
        // the ltr `--stats-server <port>` flag).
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
            exit_request: ExitRequest::default(),
            event_bus: EventBus::new(),
            task_queue: TaskQueue::new(),
            lua,
            renderer,
            present_mode_override,
            present_mode_override_logged: false,
            applied_grab: CursorGrabMode::None,
            applied_cursor_visible: true,
            size_request: None,
            first_frame: None,
            frame_cap: FrameCap::default(),
        }
    }

    /// Runs the app to completion and returns the process exit code.
    pub fn entry(settings: &'static EngineSettings) -> ExitCode {
        // Keep log till the end of the execution
        let _log = init_log(settings);

        if !settings.entry_point.exists() {
            // If we can't find it, set the current dir to one above the executable path and try that instead.
            let mut dir = std::env::current_exe().expect("Cannot get the path to the executable");
            dir.pop();
            dir.pop();
            debug!("Changing working directory to {:?}", dir);
            std::env::set_current_dir(dir).expect("Cannot change folder to parent");

            if !settings.entry_point.exists() {
                panic!(
                    "Can't find script entrypoint: {}",
                    settings.entry_point.display()
                );
            }
        }

        let mut app_state = MainLoop {
            engine: None,
            settings,
        };

        if let Err(err) = build_event_loop().run_app(&mut app_state) {
            error!("Event loop error: {err}");
            return libc::EXIT_FAILURE;
        }

        let Some(engine) = app_state.engine.take() else {
            error!("Event loop ended before the engine was created");
            return libc::EXIT_FAILURE;
        };
        let code = engine.exit_request.code();
        engine.shutdown();
        code
    }

    /// Stops the render thread and waits for it before the window handle is
    /// released. Dropping `Renderer` sends `Shutdown` and joins the thread.
    fn shutdown(self) {
        let Self {
            renderer,
            winit_window,
            ..
        } = self;
        // The render thread owns the surface: joining it destroys the surface
        // before the window handle goes.
        drop(renderer);
        drop(winit_window);
    }

    pub fn call_lua(&self, func_name: &str) -> Result<(), mlua::Error> {
        CURRENT_LUA_CTX.with_borrow_mut(|v| *v = Some(self.lua.clone()));

        let lua = self.lua.as_ref();
        let lua_func: Function = lua
            .globals()
            .get(func_name)
            .unwrap_or_else(|err| panic!("Unknown function {func_name}. Error: {err}"));
        let result = lua_func.call::<()>(());

        CURRENT_LUA_CTX.with_borrow_mut(|v| *v = None);

        result
    }

    // Apply user changes, and then detect changes to the window and update the winit window accordingly.
    /// The window's size is `size` (physical pixels): the resolution and the renderer follow it.
    fn adopt_window_size(&mut self, size: PhysicalSize<u32>) {
        self.window
            .resolution
            .set_physical_resolution(size.width, size.height);
        self.cache.window.resolution = self.window.resolution.clone();
        self.renderer.try_resize(size.width, size.height);
    }

    /// Whether the window stays hidden this frame, as a script asked (`Window::set_held`). Ends the hold
    /// `HELD_LIMIT_S` after the first frame, so that a script that never lets go can't hide the app.
    pub fn window_is_held(&mut self) -> bool {
        let first_frame = self.first_frame.get_or_insert_with(TimeStamp::now);
        if self.window.held && first_frame.get_elapsed() > HELD_LIMIT_S {
            warn!("The window was still held {HELD_LIMIT_S} s after the first frame: shown");
            self.window.held = false;
        }
        self.window.held
    }

    pub fn changed_window(&mut self) {
        // Apply user input changes first
        for user_change in self.input.user_changes() {
            match user_change {
                UserChange::CursorVisible(visible) => self.window.cursor.visible = *visible,
                UserChange::CursorPosition(x, y) => {
                    self.window.set_cursor_position(Some(Vec2::new(*x, *y)))
                }
            }
        }

        // Suspend/resume needs no action: the surface lives on the render
        // thread for the whole run.
        self.window.state = None;

        // Update title
        if self.window.title != self.cache.window.title {
            self.winit_window
                .window()
                .set_title(self.window.title.as_str());
        }

        // === Handle window mode changes ===
        self.apply_window_mode();

        // === Handle resolution changes ===
        // A size asked for last frame that no `Resized` event answered: the OS kept the window at a
        // size of its own (Windows clamps a window too big for the screen, and sends no event when
        // that leaves it as it was), and the resolution follows the window, else the scripts lay
        // out a window that isn't there.
        if let Some(requested) = self.size_request.take() {
            let actual = self.winit_window.window().inner_size();
            let ours = PhysicalSize::new(
                self.window.resolution.physical_width(),
                self.window.resolution.physical_height(),
            );
            if ours == requested && actual != requested && actual.width > 0 && actual.height > 0 {
                self.adopt_window_size(actual);
            }
        }
        if self.window.resolution != self.cache.window.resolution {
            let width = self.window.resolution.physical_width();
            let height = self.window.resolution.physical_height();
            let physical_size = PhysicalSize::new(width, height);

            // A size applied at once may come with no `Resized` event: it is taken here. Otherwise
            // the renderer follows the event the request produces, checked next frame.
            match self.winit_window.window().request_inner_size(physical_size) {
                Some(applied) => self.adopt_window_size(applied),
                None => self.size_request = Some(physical_size),
            }
        }

        // A run in the background (a capture or test started by a tool) leaves the user's cursor
        // alone while its window doesn't have the focus: no grab, no hiding, no moving it. The grab
        // and visibility the script asked for apply once the user focuses the window; a move it
        // asked for in between is dropped (see the cursor position requests below).
        let leave_cursor_alone = run_in_background() && !self.winit_window.window().has_focus();

        // === Handle cursor position ===
        if !leave_cursor_alone
            && self.window.physical_cursor_position()
                != self.cache.window.physical_cursor_position()
        {
            if let Some(physical_position) = self.window.physical_cursor_position() {
                let inner_size = self.winit_window.window().inner_size();

                let position = PhysicalPosition::new(
                    physical_position.x,
                    inner_size.height as f32 - physical_position.y,
                );

                if let Err(err) = self.winit_window.window().set_cursor_position(position) {
                    error!("Could not set cursor position: {:?}", err);
                }
            }
        }

        // === Handle cursors, grab, visibility ===
        if self.window.cursor.icon != self.cache.window.cursor.icon {
            self.winit_window
                .window()
                .set_cursor(convert_cursor_icon(self.window.cursor.icon));
        }

        let grab = if leave_cursor_alone {
            CursorGrabMode::None
        } else {
            self.window.cursor.grab_mode
        };
        if grab != self.applied_grab {
            if !self.winit_window.window().has_focus() && !run_in_background() {
                self.winit_window.window().focus_window();
            }
            // A grab holds the cursor where it is (macOS locks it in place), which can be outside
            // the window: on the Dock icon that focused it, say, where a click would land. It is
            // put in the window's middle first.
            if grab != CursorGrabMode::None {
                let size = self.winit_window.window().inner_size();
                let middle =
                    PhysicalPosition::new(size.width as f64 / 2.0, size.height as f64 / 2.0);
                if let Err(err) = self.winit_window.window().set_cursor_position(middle) {
                    warn!("Could not centre the cursor for its grab: {:?}", err);
                }
            }
            attempt_grab(self.winit_window.window(), grab);
            self.applied_grab = grab;
        }

        let cursor_visible = self.window.cursor.visible || leave_cursor_alone;
        if cursor_visible != self.applied_cursor_visible {
            self.winit_window
                .window()
                .set_cursor_visible(cursor_visible);
            self.applied_cursor_visible = cursor_visible;
        }

        if self.window.cursor.hit_test != self.cache.window.cursor.hit_test {
            if let Err(err) = self
                .winit_window
                .window()
                .set_cursor_hittest(self.window.cursor.hit_test)
            {
                self.window.cursor.hit_test = self.cache.window.cursor.hit_test;
                warn!(
                    "Could not set cursor hit test for window {:?}: {:?}",
                    self.window.title, err
                );
            }
        }

        // === Handle decorations & resizable ===
        if self.window.decorations != self.cache.window.decorations
            && self.window.decorations != self.winit_window.window().is_decorated()
        {
            self.winit_window
                .window()
                .set_decorations(self.window.decorations);
        }

        if self.window.resizable != self.cache.window.resizable
            && self.window.resizable != self.winit_window.window().is_resizable()
        {
            self.winit_window
                .window()
                .set_resizable(self.window.resizable);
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

            self.winit_window
                .window()
                .set_min_inner_size(Some(min_inner_size));
            if constraints.max_width.is_finite() && constraints.max_height.is_finite() {
                self.winit_window
                    .window()
                    .set_max_inner_size(Some(max_inner_size));
            }
        }

        // === Handle window position for windowed mode only ===
        if self.window.mode == WindowMode::Windowed
            && self.window.position != self.cache.window.position
        {
            if let Some(position) = winit_window_position(
                &self.window.position,
                &self.window.resolution,
                self.winit_window.window().available_monitors(),
                self.winit_window.window().primary_monitor(),
                self.winit_window.window().current_monitor(),
            ) {
                let should_set = match self.winit_window.window().outer_position() {
                    Ok(current_position) => current_position != position,
                    _ => true,
                };

                if should_set {
                    self.winit_window.window().set_outer_position(position);
                }
            }
        }

        // === Handle maximize / minimize requests ===
        if let Some(maximized) = self.window.internal.take_maximize_request() {
            self.winit_window.window().set_maximized(maximized);
        }

        if let Some(minimized) = self.window.internal.take_minimize_request() {
            self.winit_window.window().set_minimized(minimized);
        }

        // === Handle internal cursor position requests ===
        self.apply_cursor_position_request(leave_cursor_alone);

        // === Focus ===
        if self.window.focused != self.cache.window.focused
            && self.window.focused
            && !run_in_background()
        {
            self.winit_window.window().focus_window();
        }

        // === Present mode / IME / themes ===
        if self.window.present_mode != self.cache.window.present_mode {
            if let Some(forced_mode) = self.present_mode_override {
                // CLI (`ltr --present-mode`) wins over the script - restore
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
            self.winit_window
                .window()
                .set_ime_allowed(self.window.ime_enabled);
        }

        if self.window.ime_position != self.cache.window.ime_position {
            let position =
                LogicalPosition::new(self.window.ime_position.x, self.window.ime_position.y);
            let width = self.window.resolution.physical_width();
            let height = self.window.resolution.physical_height();
            let physical_size = PhysicalSize::new(width, height);
            self.winit_window
                .window()
                .set_ime_cursor_area(position, physical_size);
        }

        if self.window.window_theme != self.cache.window.window_theme {
            self.winit_window
                .window()
                .set_theme(self.window.window_theme.map(convert_window_theme));
        }

        // === Update cache at the end ===
        let mode = self.cache.window.mode;
        self.cache.window = self.window.clone();
        if self.window_mode_waits() {
            self.cache.window.mode = mode;
        }
    }

    /// Whether a change of the window's mode waits until a held window shows: on macOS, going fullscreen
    /// shows a hidden window.
    fn window_mode_waits(&self) -> bool {
        cfg!(target_os = "macos") && self.window.held
    }

    /// Puts the OS window in the mode the script asked for (`Window::set_fullscreen`), when it
    /// changed. A background run stays windowed: fullscreen would cover the user's screen, and on
    /// Windows the switch takes the focus, after which the game grabs the cursor.
    fn apply_window_mode(&mut self) {
        if self.window.mode == self.cache.window.mode || self.window_mode_waits() {
            return;
        }
        if run_in_background() {
            if self.window.mode != WindowMode::Windowed {
                info!(
                    "Background run: the window stays windowed ({:?} asked)",
                    self.window.mode
                );
            }
            return;
        }
        match self.window.mode {
            WindowMode::BorderlessFullscreen => {
                // Choose the monitor explicitly (primary monitor recommended)
                let monitor = self.winit_window.window().primary_monitor();
                if let Some(monitor) = monitor {
                    // Apply borderless fullscreen
                    let fullscreen = winit::window::Fullscreen::Borderless(Some(monitor.clone()));
                    self.winit_window.window().set_fullscreen(Some(fullscreen));

                    // Force correct position at monitor origin
                    let pos = monitor.position();
                    self.winit_window.window().set_outer_position(pos);
                }
            }
            WindowMode::Fullscreen => {
                let monitor = self
                    .winit_window
                    .window()
                    .current_monitor()
                    .unwrap_or_else(|| self.winit_window.window().primary_monitor().unwrap());
                let videomode = get_best_videomode(&monitor);
                self.winit_window
                    .window()
                    .set_fullscreen(Some(winit::window::Fullscreen::Exclusive(videomode)));
            }
            WindowMode::SizedFullscreen => {
                let monitor = self
                    .winit_window
                    .window()
                    .current_monitor()
                    .unwrap_or_else(|| self.winit_window.window().primary_monitor().unwrap());
                let videomode = get_fitting_videomode(
                    &monitor,
                    self.window.width() as u32,
                    self.window.height() as u32,
                );
                self.winit_window
                    .window()
                    .set_fullscreen(Some(winit::window::Fullscreen::Exclusive(videomode)));
            }
            WindowMode::Windowed => {
                self.winit_window.window().set_fullscreen(None);

                // Restore cached position for windowed mode
                if let Some(position) = winit_window_position(
                    &self.window.position,
                    &self.window.resolution,
                    self.winit_window.window().available_monitors(),
                    self.winit_window.window().primary_monitor(),
                    self.winit_window.window().current_monitor(),
                ) {
                    self.winit_window.window().set_outer_position(position);
                }
            }
        }
    }

    /// Moves the cursor where a script last asked (`Window::set_cursor_position`), if it did.
    /// While a background run leaves the cursor alone the request is dropped, not kept: a move
    /// such as centring the cursor at start is out of date by the time the window has the focus.
    /// Forgets the cursor grab and visibility applied to the OS window, so the next
    /// `changed_window` applies the script's again. The system lets a window's grab go when the
    /// window loses the focus (Windows releases its clip, macOS its lock, and macOS shows the
    /// cursor): the window that gets the focus back takes them again.
    pub(crate) fn reapply_cursor(&mut self) {
        self.applied_grab = CursorGrabMode::None;
        self.applied_cursor_visible = !self.window.cursor.visible;
    }

    fn apply_cursor_position_request(&mut self, leave_cursor_alone: bool) {
        let Some(position) = self.window.internal.take_cursor_position_request() else {
            return;
        };
        if leave_cursor_alone {
            return;
        }
        self.winit_window
            .window()
            .set_cursor_position(PhysicalPosition::new(position.x, position.y))
            .unwrap_or_else(|err| {
                error!("Could not set cursor position: {:?}", err);
            });
    }
}

/// Engine entry point called by the `ltr` launcher.
///
/// `settings` points at a leaked [`EngineSettings`] owned by the launcher;
/// the engine borrows it for the whole run and never drops it. Returns the
/// process exit code of the run.
#[allow(unsafe_code, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn Engine_Entry(settings: &'static EngineSettings) -> ExitCode {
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

    /// Draws at most `fps` frames a second from now on, waiting out the rest of each; 0 lifts the cap.
    pub fn set_max_fps(&mut self, fps: f64) {
        self.frame_cap.set(fps);
    }

    /// The lowest rate of at least `least` frames a second that the window's screen shows evenly (72 of 144 Hz for
    /// 60), or the screen's own when that is lower.
    pub fn get_even_fps(&self, least: f64) -> f64 {
        let monitor = self.winit_window.window().current_monitor();
        let refresh = monitor.and_then(|m| m.refresh_rate_millihertz());
        even_fps(refresh.unwrap_or(0) as f64 / 1000.0, least)
    }

    pub fn get_version() -> &'static str {
        env!("PHX_VERSION")
    }

    /// Ends the run with the success exit code (0).
    pub fn exit(&mut self) {
        self.exit_request.request(libc::EXIT_SUCCESS);
    }

    /// Ends the run with `code` as the process exit code. No frame Lua runs
    /// after the request; `AppClose` still does. The first non-zero code wins.
    // `i32`, not `ExitCode`: the FFI generator doesn't resolve aliases.
    pub fn exit_with_code(&mut self, code: i32) {
        self.exit_request.request(code);
    }

    pub fn terminate() {
        std::process::exit(0);
    }

    pub fn update() {
        Profiler::begin("Engine_Update");
        Metric::reset();
        Profiler::end();
    }
}
