use std::time::Instant;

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
            // The Dock's icon for a run without an app bundle (macOS).
            super::app_icon::set_app_icon();
            // We need the Engine type to have a stable pointer, so we construct it within `MainLoop` right away.
            self.engine = Some(Engine::new(event_loop, self.settings));
            let engine = self.engine.as_mut().unwrap();

            // Set engine pointer.

            let lua = engine.lua.as_ref();
            let globals = lua.globals();

            globals.set("__debug__", cfg!(debug_assertions)).unwrap();
            globals.set("__embedded__", true).unwrap();
            globals.set("__checklevel__", 0 as u64).unwrap();
            globals
                .set("__perf_panel__", self.settings.perf_panel)
                .unwrap();
            crate::system::save::register_lua(&lua).unwrap();
            crate::audio::register_lua(&lua).unwrap();

            if !self.settings.app_name.is_empty() {
                globals
                    .set("__app__", self.settings.app_name.clone())
                    .unwrap();
            }

            lua.load(&*self.settings.entry_point)
                .exec()
                .unwrap_or_else(|e| {
                    panic!("Error executing the entry point script: {e}");
                });

            let set_engine_func: Function = globals.get("SetEngine").unwrap();
            set_engine_func
                .call::<()>(engine as *const Engine as usize)
                .unwrap_or_else(|e| {
                    panic!("Error calling SetEngine: {e}");
                });

            engine.call_lua("InitSystem").unwrap_or_else(|e| {
                panic!("Error calling InitSystem: {e}");
            });

            // A failed InitSystem requests an exit; the app was never set up.
            if !engine.exit_request.is_requested() {
                engine.call_lua("AppInit").unwrap_or_else(|e| {
                    panic!("Error calling AppInit: {e}");
                });
            }
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _: WindowId, event: WindowEvent) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };

        match event {
            WindowEvent::Resized(size) => {
                engine
                    .window
                    .resolution
                    .set_physical_resolution(size.width, size.height);
                // Update the cache immediately so we don't try to resize again at the end of the frame.
                engine.cache.window.resolution = engine.window.resolution.clone();
                // Not blocking here: a resize the full channel turns away is
                // sent with the next frame's `SwapBuffers`.
                engine.renderer.try_resize(size.width, size.height);
            }
            WindowEvent::CloseRequested => {
                // If we close the window, then abort the main loop.
                event_loop.exit();
            }
            WindowEvent::KeyboardInput {
                device_id, event, ..
            } => {
                if let PhysicalKey::Code(keycode) = event.physical_key {
                    engine.input.update_keyboard(device_id, |state| {
                        state.update(
                            convert_keycode(keycode),
                            event.state == ElementState::Pressed,
                        )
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
                    // Physical pixels: in logical points, a trackpad scrolls the same on any display.
                    let p = p.to_logical::<f64>(engine.window.resolution.scale_factor());
                    engine.input.update_mouse(device_id, |state| {
                        state.update_scroll_pixel(p.x as f32, p.y as f32)
                    });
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
                        (location.x, location.x)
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

                let size = engine.winit_window.window().inner_size();

                engine
                    .window
                    .resolution
                    .set_physical_resolution(size.width, size.height);

                engine.cache.window.resolution = engine.window.resolution.clone();
                // The surface follows the window's physical size.
                engine.renderer.try_resize(size.width, size.height);
            }
            WindowEvent::Focused(focused) => {
                engine.window.focused = focused;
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
        let Some(engine) = self.engine.as_mut() else {
            return;
        };

        // After an exit request no frame Lua runs: a request made by a failed
        // Lua call leaves the app in an unknown state. `exiting` still closes it.
        if engine.exit_request.is_requested() {
            event_loop.exit();
            return;
        }

        // A frame before its time waits (`Engine::set_max_fps`). The input that comes meanwhile is the next frame's.
        if let Some(due) = engine.frame_cap.wait_until(Instant::now()) {
            event_loop.set_control_flow(ControlFlow::WaitUntil(due));
            return;
        }
        event_loop.set_control_flow(ControlFlow::Poll);

        // If the window is hidden, we can now show it, unless a script still holds it.
        if !engine.window_is_held()
            && !engine
                .winit_window
                .window()
                .is_visible()
                .unwrap_or_default()
        {
            engine.winit_window.window().set_visible(true);
        }

        // Load all gamepad events
        engine.input.update_gamepad(|state| state.update());

        // Tick operations
        // A new frame for the fonts' line caches.
        Font::next_frame();

        // Dispatch engine events
        engine.call_lua("AppEventLoop").unwrap_or_else(|e| {
            panic!("Error calling AppEventLoop: {e}");
        });

        // Apply window changes made by a script
        engine.changed_window();
        engine.input.reset();

        // Request the next redraw at the windowing-system level.
        engine.winit_window.redraw();

        // Present the frame (on the render thread) and pace frames in flight.
        engine.renderer.end_frame_triple_buffered();
    }

    fn exiting(&mut self, _: &ActiveEventLoop) {
        let Some(engine) = self.engine.as_mut() else {
            return;
        };

        debug!("Stopping main loop!");
        engine.call_lua("AppClose").unwrap_or_else(|e| {
            panic!("Error calling AppClose: {e}");
        });
    }

    fn memory_warning(&mut self, _: &ActiveEventLoop) {}
}
