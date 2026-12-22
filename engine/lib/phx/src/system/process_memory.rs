//! The memory the operating system counts for the process: what a task manager shows. It holds
//! everything the process uses (the engine's allocations, the Lua heap, the GPU driver's own memory
//! in system RAM), where the Lua census (`MemoryReport`) and the renderer's counts hold one part each.

/// The process's memory as the operating system counts it. Static methods are bound to Lua as
/// `ProcessMemory.<Method>()`.
pub struct ProcessMemory;

#[luajit_ffi_gen::luajit_ffi]
impl ProcessMemory {
    /// The memory the process has in RAM now (its working set on Windows, its resident set on
    /// Linux and macOS), in bytes; 0 where it isn't read (other platforms).
    pub fn resident_bytes() -> u64 {
        os::read().map_or(0, |m| m.resident)
    }

    /// The most the process has had in RAM since it started, in bytes; 0 where it isn't read.
    pub fn peak_resident_bytes() -> u64 {
        os::read().map_or(0, |m| m.peak)
    }
}

/// A reading of the process's memory, in bytes.
#[cfg_attr(
    not(any(target_os = "windows", target_os = "linux", target_os = "macos")),
    allow(dead_code)
)]
struct Reading {
    resident: u64,
    peak: u64,
}

#[cfg(target_os = "windows")]
#[allow(unsafe_code)]
mod os {
    use std::ffi::c_void;

    use super::Reading;

    /// `PROCESS_MEMORY_COUNTERS` (psapi.h), filled in by `K32GetProcessMemoryInfo`. Its layout is
    /// Windows'; only the working set's fields are read.
    #[repr(C)]
    #[derive(Default)]
    #[allow(dead_code)]
    struct ProcessMemoryCounters {
        cb: u32,
        page_fault_count: u32,
        peak_working_set_size: usize,
        working_set_size: usize,
        quota_peak_paged_pool_usage: usize,
        quota_paged_pool_usage: usize,
        quota_peak_non_paged_pool_usage: usize,
        quota_non_paged_pool_usage: usize,
        pagefile_usage: usize,
        peak_pagefile_usage: usize,
    }

    // Both are in kernel32 since Windows 7 (the K32 name of psapi's GetProcessMemoryInfo), so no
    // other library is linked for them.
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetCurrentProcess() -> *mut c_void;
        fn K32GetProcessMemoryInfo(
            process: *mut c_void,
            counters: *mut ProcessMemoryCounters,
            size: u32,
        ) -> i32;
    }

    pub(super) fn read() -> Option<Reading> {
        let size = std::mem::size_of::<ProcessMemoryCounters>() as u32;
        let mut counters = ProcessMemoryCounters {
            cb: size,
            ..Default::default()
        };
        // SAFETY: GetCurrentProcess returns a pseudo handle that needs no closing, and the call
        // writes at most `size` bytes into `counters`, which is that large and lives past the call.
        let ok = unsafe { K32GetProcessMemoryInfo(GetCurrentProcess(), &raw mut counters, size) };
        (ok != 0).then_some(Reading {
            resident: counters.working_set_size as u64,
            peak: counters.peak_working_set_size as u64,
        })
    }
}

#[cfg(target_os = "linux")]
mod os {
    use super::Reading;

    /// A `/proc/self/status` field in kB ("VmRSS:    123456 kB"), in bytes.
    fn field(status: &str, name: &str) -> Option<u64> {
        let line = status.lines().find(|l| l.starts_with(name))?;
        let kb: u64 = line[name.len()..]
            .trim()
            .trim_end_matches("kB")
            .trim()
            .parse()
            .ok()?;
        Some(kb * 1024)
    }

    pub(super) fn read() -> Option<Reading> {
        let status = std::fs::read_to_string("/proc/self/status").ok()?;
        Some(Reading {
            resident: field(&status, "VmRSS:")?,
            peak: field(&status, "VmHWM:")?,
        })
    }
}

#[cfg(target_os = "macos")]
#[allow(unsafe_code)]
mod os {
    use super::Reading;

    // The calling task's port, set before `main` runs: C's `mach_task_self()` is a macro that reads
    // it. `libc` declares it only as deprecated (in favour of the `mach2` crate), so it is declared
    // here; it is in libSystem, which every macOS program links.
    unsafe extern "C" {
        static mach_task_self_: libc::mach_port_t;
    }

    pub(super) fn read() -> Option<Reading> {
        // SAFETY: `mach_task_basic_info` holds only integers, for which all zeroes is a valid value.
        let mut info: libc::mach_task_basic_info = unsafe { std::mem::zeroed() };
        let mut count = libc::MACH_TASK_BASIC_INFO_COUNT;
        // SAFETY: `mach_task_self_` is the process's own task port, valid for as long as it runs.
        // `task_info` writes at most `count` `natural_t`s into `info`, which is that large
        // (`MACH_TASK_BASIC_INFO_COUNT` is its size in them) and lives past the call.
        let result = unsafe {
            libc::task_info(
                mach_task_self_,
                libc::MACH_TASK_BASIC_INFO,
                (&raw mut info).cast(),
                &raw mut count,
            )
        };
        (result == libc::KERN_SUCCESS).then_some(Reading {
            resident: info.resident_size,
            peak: info.resident_size_max,
        })
    }
}

#[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
mod os {
    use super::Reading;

    pub(super) fn read() -> Option<Reading> {
        None
    }
}

#[cfg(all(
    test,
    any(target_os = "windows", target_os = "linux", target_os = "macos")
))]
mod tests {
    use super::ProcessMemory;

    #[test]
    fn counts_the_memory_the_process_holds() {
        const BLOCK: u64 = 64 * 1024 * 1024;
        // Every byte is written, so every page of the block is in RAM while it is held.
        let block = vec![1u8; BLOCK as usize];
        let resident = ProcessMemory::resident_bytes();
        let peak = ProcessMemory::peak_resident_bytes();
        std::hint::black_box(&block);
        assert!(
            resident >= BLOCK,
            "{resident} bytes resident while holding {BLOCK}"
        );
        // The two are separate readings, with other tests allocating and freeing in
        // between, so they aren't compared with each other: each must cover the block.
        assert!(
            peak >= BLOCK,
            "a peak of {peak} bytes while holding {BLOCK}"
        );
    }
}
