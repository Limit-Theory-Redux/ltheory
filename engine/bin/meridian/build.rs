use std::env;
use std::path::{Path, PathBuf};

use winres::WindowsResource;

fn main() {
    // The target platform, not the host: `cfg!(target_os = ...)` in a build
    // script describes the machine running the script, which is wrong when
    // cross-compiling.
    let target_os = env::var("CARGO_CFG_TARGET_OS").expect("CARGO_CFG_TARGET_OS is not set");
    let target_env = env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();

    if target_os == "windows" && target_env == "msvc" {
        // App Icon
        WindowsResource::new()
            .set_icon("../../../res/images/meridian_icon.ico")
            .compile()
            .unwrap();

        let manifest = Path::new("src/meridian.exe.manifest")
            .canonicalize()
            .unwrap();
        println!("cargo::rustc-link-arg-bins=/MANIFEST:EMBED");
        println!(
            "cargo::rustc-link-arg-bins=/MANIFESTINPUT:{}",
            manifest.display()
        );
        println!("cargo::rerun-if-changed=src/meridian.exe.manifest");

        // Prefer dedicated graphics.
        println!("cargo::rustc-link-arg=/EXPORT:NvOptimusEnablement");
        println!("cargo::rustc-link-arg=/EXPORT:AmdPowerXpressRequestHighPerformance");
    }

    if target_os == "linux" {
        println!("cargo::rustc-link-arg=-Wl,-rpath,$ORIGIN");
        println!("cargo::rustc-link-arg=-Wl,-rpath,$ORIGIN/deps");
    } else if target_os == "macos" {
        println!("cargo::rustc-link-arg=-Wl,-rpath,@executable_path");
        println!("cargo::rustc-link-arg=-Wl,-rpath,@executable_path/deps");
    }

    // libphx is linked with the #[link] attribute in main.rs. The phx library is placed in the
    // `target` directory, so we need to add that to the linker search path.
    //
    // OUT_DIR is somewhere below the profile directory (e.g. `target/debug`), but how deep
    // depends on Cargo's build directory layout, which changed in Cargo 1.100:
    // - old layout: target/<profile>/build/meridian-<hash>/out
    // - new layout: target/<profile>/build/meridian/<hash>/out
    // In both, the profile directory is the parent of the nearest `build` directory.
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let profile_dir = out_dir
        .ancestors()
        .find(|dir| dir.file_name().is_some_and(|name| name == "build"))
        .and_then(Path::parent)
        .expect("OUT_DIR is not inside a `build` directory");

    // `cargo build` uplifts libphx to the profile directory. `cargo test` doesn't uplift it there
    // since phx is only a dependency in that case, so we also add `target/debug/deps`, where the
    // old layout always places the library.
    println!("cargo::rustc-link-search={}", profile_dir.display());
    println!(
        "cargo::rustc-link-search={}",
        profile_dir.join("deps").display()
    );

    // If we don't specify rerun-if-changed, then Cargo will always rerun build.rs, causing
    // meridian to always be rebuilt.
    //
    // Here, we just specify build.rs as the file that should be used to guide if meridian's build
    // script needs to be re-run.
    println!("cargo::rerun-if-changed=build.rs");
}
