# phx

`phx` is the core Rust and wgpu engine library crate for Meridian. It provides the low-level runtime subsystems—rendering (wgpu), windowing, input, physics (Rapier), audio (Kira), immediate-mode UI (HmGui), and background worker threads—while keeping game flow and logic in Lua.

Rather than acting as a monolithic framework, `phx` provides the engine *as a library* controlled by Lua scripts running under LuaJIT. Its C ABI, generated via `luajit-ffi-gen`, allows Lua scripts to call into Rust through LuaJIT FFI with minimal overhead, enabling fast iteration and moddable game logic while delegating performance-critical work to Rust.

