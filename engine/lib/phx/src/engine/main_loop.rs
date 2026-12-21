use glam::*;
use internal::EngineSettings;
use mlua::Function;
use tracing::*;
use winit::application::ApplicationHandler;
use winit::event::{self, *};
use winit::event_loop::{ActiveEventLoop, ControlFlow};
use winit::keyboard::PhysicalKey;
use winit::window::WindowId;

use super::Engine;
use crate::render::Font;
use crate::window::*;

pub struct MainLoop {
    pub engine: Option<Engine>,
    pub settings: &'static EngineSettings,
}

impl ApplicationHandler for MainLoop {
    fn new_events(&mut self, event_loop: &ActiveEventLoop, start_cause: StartCause) {
        if start_cause == StartCause::Init {
            // Run the loop continuously (poll) instead of waiting for OS
            // events. With the default ControlFlow::Wait, Windows DWM paces
            // redraw delivery to the monitor refresh rate, which caps the
            // producer at the display's Hz even with PresentMode::NoVsync.
            // Poll + NoVsync = truly unbounded FPS; Vsync apps still cap via
            // the swap interval blocking on the render thread.
            event_loop.set_control_flow(ControlFlow::Poll);
            self.start(Some(event_loop));
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _: WindowId, event: WindowEvent) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };

        // If exit_app is true, then exit the event loop.
        if engine.exit_app {
            event_loop.exit();
        }

        match event {
            WindowEvent::Resized(size) => {
                engine
                    .window
                    .resolution
                    .set_physical_resolution(size.width, size.height);
                // Update the cache immediately so we don't try to resize again at the end of the frame.
                engine.cache.window.resolution = engine.window.resolution.clone();
                // Safe to drop: another Resized event supersedes it, and the
                // executor's surface reconfiguration only needs the latest size.
                engine.renderer.try_resize(size.width, size.height);
            }
            WindowEvent::CloseRequested => {
                // If we close the window, then abort the main loop.
                event_loop.exit();
            }
            WindowEvent::KeyboardInput {
                device_id, event, ..
            } => {
                if let PhysicalKey::Code(keycode) = event.physical_key
                    && let Some(button) = convert_keycode(keycode)
                {
                    engine.input.update_keyboard(device_id, |state| {
                        state.update(button, event.state == ElementState::Pressed)
                    });
                }
                // `text` is only set when a key is pressed (or repeats), not
                // when it is released, so every character comes once.
                if let Some(text) = event.text {
                    engine
                        .input
                        .update_keyboard(device_id, |state| state.add_text(text.as_str()));
                }
            }
            WindowEvent::CursorMoved {
                device_id,
                position,
                ..
            } => {
                engine.input.update_mouse(device_id, |state| {
                    state.update_position(position.x as f32, position.y as f32)
                });
            }
            WindowEvent::CursorEntered { device_id } => {
                engine
                    .input
                    .update_mouse(device_id, |state| state.update_in_window(true));
            }
            WindowEvent::CursorLeft { device_id } => {
                engine.input.update_mouse(device_id, |state| {
                    state.update_in_window(false);
                    true
                });
            }
            WindowEvent::MouseInput {
                device_id,
                state: elm_state,
                button,
                ..
            } => {
                let control = convert_mouse_button(button);

                if let Some(control) = control {
                    engine.input.update_mouse(device_id, |state| {
                        state.update_button(control, elm_state == ElementState::Pressed)
                    });
                }
            }
            WindowEvent::MouseWheel {
                device_id, delta, ..
            } => match delta {
                event::MouseScrollDelta::LineDelta(x, y) => {
                    engine
                        .input
                        .update_mouse(device_id, |state| state.update_scroll_line(x, y));
                }
                event::MouseScrollDelta::PixelDelta(p) => {
                    let p = p.to_logical::<f32>(engine.window.resolution.scale_factor());
                    engine
                        .input
                        .update_mouse(device_id, |state| state.update_scroll_pixel(p.x, p.y));
                }
            },
            WindowEvent::PinchGesture {
                device_id, delta, ..
            } => {
                engine
                    .input
                    .update_touchpad(device_id, |state| state.update_magnify_delta(delta as f32));
            }
            WindowEvent::RotationGesture {
                device_id, delta, ..
            } => {
                engine
                    .input
                    .update_touchpad(device_id, |state| state.update_rotate_delta(delta));
            }
            WindowEvent::Touch(touch) => {
                // TODO: expose more info from touch
                let location = touch
                    .location
                    .to_logical(engine.window.resolution.scale_factor());
                let (x, y) =
                    if touch.phase == TouchPhase::Started || touch.phase == TouchPhase::Moved {
                        (location.x, location.y)
                    } else {
                        (-1.0, -1.0) // TODO: special value for no touch?
                    };

                engine
                    .input
                    .update_touchpad(touch.device_id, |state| state.update_position(x, y));
            }
            WindowEvent::ScaleFactorChanged {
                scale_factor,
                inner_size_writer: _,
            } => {
                engine.hmgui.set_scale_factor(scale_factor);

                let Some(winit_window) = &engine.winit_window else {
                    return;
                };
                let size = winit_window.window().inner_size();

                engine.window.resolution.set_scale_factor(scale_factor);
                engine
                    .window
                    .resolution
                    .set_physical_resolution(size.width, size.height);

                engine.cache.window.resolution = engine.window.resolution.clone();
                engine.renderer.try_resize(size.width, size.height);
            }
            WindowEvent::Focused(focused) => {
                engine.window.focused = focused;
                // The mouse is not the game's while the window is away; when
                // it comes back, the cursor can be anywhere, and that is a
                // jump, not the mouse having been moved there
                engine.input.mouse_state_mut().set_focused(focused);
                // The OS lets go of a grabbed cursor and can reset cursor
                // visibility when the window loses focus: reapply both on the
                // next frame so the cursor stays centered, grabbed, and hidden.
                if focused {
                    engine.reapply_cursor();
                }
            }
            WindowEvent::DroppedFile(file) => {
                engine
                    .input
                    .update_drag_and_drop(|state| state.update_dropped(&file));
            }
            WindowEvent::HoveredFile(file) => {
                engine
                    .input
                    .update_drag_and_drop(|state| state.update_hovered(&file));
            }
            WindowEvent::HoveredFileCancelled => {
                engine
                    .input
                    .update_drag_and_drop(|state| state.update_cancelled());
            }
            WindowEvent::Moved(position) => {
                let position = ivec2(position.x, position.y);

                engine.window.position.set(position);
            }
            WindowEvent::Ime(event) => match event {
                event::Ime::Preedit(_value, _cursor) => {
                    // TODO: implement
                }
                event::Ime::Commit(_value) => {
                    // TODO: implement
                }
                event::Ime::Enabled => {
                    // TODO: implement
                }
                event::Ime::Disabled => {
                    // TODO: implement
                }
            },
            WindowEvent::ThemeChanged(_theme) => {
                // TODO: implement
            }
            WindowEvent::Destroyed => {
                // TODO: implement?
            }
            _ => {
                trace!("Unprocessed window event: {event:?}");
            }
        }
    }

    fn device_event(&mut self, _: &ActiveEventLoop, device_id: DeviceId, event: DeviceEvent) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };

        match event {
            DeviceEvent::MouseMotion { delta } => {
                // delta is (dx, dy) in platform device coordinates — feed it directly as raw movement
                engine.input.update_mouse(device_id, |state| {
                    state.update_raw_delta(delta.0 as f32, delta.1 as f32)
                });
            }
            _ => {
                // ignore other device events
            }
        }
    }

    fn resumed(&mut self, _: &ActiveEventLoop) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };
        engine.window.state = Some(WindowState::Resumed);
    }

    fn suspended(&mut self, _: &ActiveEventLoop) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };
        engine.window.state = Some(WindowState::Suspended);
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        if !self.frame(Some(event_loop)) {
            event_loop.exit();
        }
    }

    fn exiting(&mut self, _: &ActiveEventLoop) {
        self.close();
    }

    fn memory_warning(&mut self, _: &ActiveEventLoop) {}
}

impl MainLoop {
    /// The engine and the game: the entry script, InitSystem and AppInit.
    fn start(&mut self, event_loop: Option<&ActiveEventLoop>) {
        // We need the Engine type to have a stable pointer, so we construct it within `MainLoop` right away.
        self.engine = Some(Engine::new(event_loop, self.settings));
        let lua_ref = {
            let engine = self.engine.as_mut().unwrap();
            let engine_ptr = engine as *const Engine as usize;
            let lua_ref = engine.lua.clone();
            {
                let lua = lua_ref.as_ref();
                let globals = lua.globals();

                globals.set("__debug__", cfg!(debug_assertions)).unwrap();
                globals.set("__embedded__", true).unwrap();
                globals.set("__checklevel__", 0 as u64).unwrap();

                if !self.settings.app_name.is_empty() {
                    globals
                        .set("__app__", self.settings.app_name.clone())
                        .unwrap();
                }

                lua.load(&*self.settings.entry_point)
                    .exec()
                    .unwrap_or_else(|e| {
                        let e = e.to_string();
                        if is_stale_build(&e) {
                            // Not a crash: no report, nothing to the crash relay
                            error!("{e}");
                            eprintln!(
                                "\nThe engine binary is older than the scripts: rebuild it (./build.sh) after pulling.\n"
                            );
                            crate::crash_upload::finish();
                            std::process::exit(1);
                        }
                        panic!("Error executing the entry point script: {e}");
                    });

                let set_engine_func: Function = globals.get("SetEngine").unwrap();
                set_engine_func.call::<()>(engine_ptr).unwrap_or_else(|e| {
                    panic!("Error calling SetEngine: {e}");
                });
            }
            lua_ref
        };

        Engine::call_lua_with(&lua_ref, "InitSystem").unwrap_or_else(|e| {
            panic!("Error calling InitSystem: {e}");
        });

        Engine::call_lua_with(&lua_ref, "AppInit").unwrap_or_else(|e| {
            panic!("Error calling AppInit: {e}");
        });
    }

    /// One frame: the game's AppEventLoop, then the window and the frame's
    /// end. false: the game is over.
    fn frame(&mut self, event_loop: Option<&ActiveEventLoop>) -> bool {
        let lua_ref = {
            let Some(engine) = self.engine.as_mut() else {
                return true;
            };

            if engine.exit_app {
                return false;
            }

            // If the window is hidden, we can now show it.
            if let Some(winit_window) = &engine.winit_window
                && !winit_window.window().is_visible().unwrap_or_default()
            {
                winit_window.window().set_visible(true);
            }

            // Load all gamepad events
            engine.input.update_gamepad(|state| state.update());

            // Tick operations
            // A new frame for the fonts' line caches.
            Font::next_frame();

            engine.lua.clone()
        };

        // Dispatch engine events without holding `&mut Engine` across Lua FFI callbacks.
        Engine::call_lua_with(&lua_ref, "AppEventLoop").unwrap_or_else(|e| {
            panic!("Error calling AppEventLoop: {e}");
        });

        let Some(engine) = self.engine.as_mut() else {
            return true;
        };

        if engine.exit_app {
            return false;
        }

        // Apply window changes made by a script
        match event_loop {
            Some(event_loop) => engine.changed_window(event_loop),
            None => {
                engine.apply_user_changes();
                engine.cache.window = engine.window.clone();
            }
        }
        engine.input.reset();

        // Request the next redraw at the windowing-system level.
        if let Some(winit_window) = &engine.winit_window {
            winit_window.redraw();
        }

        // Present the frame (on the render thread) and pace frames in flight.
        engine.renderer.end_frame_triple_buffered();
        true
    }

    /// The game's AppClose.
    fn close(&self) {
        let Some(lua_ref) = self.engine.as_ref().map(|e| e.lua.clone()) else {
            return;
        };

        debug!("Stopping main loop!");
        Engine::call_lua_with(&lua_ref, "AppClose").unwrap_or_else(|e| {
            panic!("Error calling AppClose: {e}");
        });
    }

    /// The game without a window or GPU (`--headless`): frames back to back
    /// until it quits, or for `--frames`.
    pub fn run_headless(&mut self) {
        self.start(None);
        let limit = self.settings.frames;
        let mut frames = 0u64;
        while self.frame(None) {
            frames += 1;
            if limit > 0 && frames >= limit {
                info!("Headless: {frames} frames run, stopping");
                break;
            }
        }
        self.close();
    }
}

/// Whether an error starting the scripts says the engine binary is older
/// than them: a generated binding naming a function the binary lacks (the
/// scripts were pulled and the engine not rebuilt). A local mix-up, not a bug.
fn is_stale_build(error: &str) -> bool {
    error.contains("Stale build:") || error.contains("cannot resolve symbol")
}

#[cfg(test)]
mod stale_build_tests {
    use super::is_stale_build;

    #[test]
    fn a_missing_engine_function_is_a_stale_build() {
        assert!(is_stale_build(
            "runtime error: ./engine/lib/phx/script/ffi_gen/Audio.lua:82: cannot resolve symbol 'Audio_StartFlightAudio': The specified procedure could not be found."
        ));
        assert!(is_stale_build(
            "runtime error: Stale build: the engine binary has no Audio_StartFlightAudio"
        ));
        assert!(!is_stale_build(
            "runtime error: ./script/UI/HmGui/Styles/EdgeStyle.lua:82: attempt to index local 'c' (a nil value)"
        ));
    }
}
