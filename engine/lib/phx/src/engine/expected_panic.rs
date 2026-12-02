use std::cell::Cell;
use std::panic::{AssertUnwindSafe, catch_unwind};

thread_local! {
    /// Set while this thread runs code whose panics are caught and handled (`catch_expected`).
    static EXPECTED: Cell<bool> = const { Cell::new(false) };
}

/// Whether a panic on this thread now is one that `catch_expected` catches: the engine's panic
/// hook stays quiet for it. A panic on any other thread meanwhile is reported as usual.
pub fn panic_is_expected() -> bool {
    EXPECTED.with(Cell::get)
}

/// Runs `f`, catching a panic in it, which the engine's panic hook doesn't report (it isn't
/// fatal: the caller handles it). Only this thread's panics are quiet, and only during the call.
/// A release build must unwind on panic (`.cargo/config.toml`) for the catch to work.
pub fn catch_expected<R>(f: impl FnOnce() -> R) -> std::thread::Result<R> {
    let outer = EXPECTED.with(|expected| expected.replace(true));
    let result = catch_unwind(AssertUnwindSafe(f));
    EXPECTED.with(|expected| expected.set(outer));
    result
}
