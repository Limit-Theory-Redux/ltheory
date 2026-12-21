#![allow(clippy::too_many_arguments)]
#![allow(clippy::unnecessary_cast)]
#![allow(clippy::missing_safety_doc)]
#![allow(clippy::explicit_auto_deref)]
#![allow(clippy::new_without_default)]
#![allow(clippy::module_inception)] // Allow nested module with the same name as parent

pub mod audio;
pub mod crash;
pub mod crash_upload;
pub mod engine;
pub mod error;
pub mod input;
pub mod logging;
pub mod math;
pub mod physics;
pub mod render;
pub mod rf;
pub mod system;
pub mod ui;
pub mod window;

#[cfg(test)]
#[allow(unsafe_code)] // GlobalAlloc requires unsafe impl to count heap allocations in unit tests
pub(crate) mod test_alloc {
    use std::alloc::{GlobalAlloc, Layout, System};
    use std::cell::Cell;

    struct CountingAllocator;

    thread_local! {
        static ALLOC_COUNT: Cell<usize> = const { Cell::new(0) };
        static TRACKING: Cell<bool> = const { Cell::new(false) };
    }

    unsafe impl GlobalAlloc for CountingAllocator {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            TRACKING.with(|tracking| {
                if tracking.get() {
                    ALLOC_COUNT.with(|c| c.set(c.get() + 1));
                }
            });
            unsafe { System.alloc(layout) }
        }

        unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
            unsafe { System.dealloc(ptr, layout) }
        }

        unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
            TRACKING.with(|tracking| {
                if tracking.get() {
                    ALLOC_COUNT.with(|c| c.set(c.get() + 1));
                }
            });
            unsafe { System.alloc_zeroed(layout) }
        }

        unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
            TRACKING.with(|tracking| {
                if tracking.get() {
                    ALLOC_COUNT.with(|c| c.set(c.get() + 1));
                }
            });
            unsafe { System.realloc(ptr, layout, new_size) }
        }
    }

    #[global_allocator]
    static GLOBAL: CountingAllocator = CountingAllocator;

    struct TrackingGuard {
        prev_tracking: bool,
        prev_count: usize,
    }

    impl Drop for TrackingGuard {
        fn drop(&mut self) {
            ALLOC_COUNT.with(|c| c.set(self.prev_count));
            TRACKING.with(|t| t.set(self.prev_tracking));
        }
    }

    /// Runs `f` and returns `(result, allocation_count)` for heap allocations
    /// (`alloc`, `alloc_zeroed`, `realloc`) performed on the current thread.
    pub(crate) fn count_allocs<T>(f: impl FnOnce() -> T) -> (T, usize) {
        let prev_tracking = TRACKING.with(|t| t.replace(true));
        let prev_count = ALLOC_COUNT.with(|c| c.replace(0));
        let guard = TrackingGuard {
            prev_tracking,
            prev_count,
        };
        let result = f();
        let count = ALLOC_COUNT.with(Cell::get);
        drop(guard);
        (result, count)
    }
}
