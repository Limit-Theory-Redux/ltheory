#!/bin/bash
set -e

source ./utils.sh

run_tests=false
debug=false
fast=false
profile_server=false
bundle=false
universal=false

while test $# -gt 0; do
  case "$1" in
    -h|--help)
      echo "build.sh - Builds and packages Meridian."
      echo " "
      echo "options:"
      echo "-h, --help          show brief help"
      echo "    --run-tests     run tests"
      echo "    --debug         build and run tests in debug mode"
      echo "    --fast          optimized build with thin LTO, for local play-testing (not for shipping)"
      echo "    --profile-server  --fast build with the live stats/profiler server compiled in"
      echo "                    (it starts with the game: http://127.0.0.1:8777, or --stats-server <port>)"
      echo "    --bundle        assemble an app bundle (only has an effect on macOS)"
      echo "    --universal     build a universal macOS binary (arm64 + x86_64; macOS only)"
      exit 0
      ;;
    --run-tests)
      run_tests=true
      shift
      ;;
    --debug)
      debug=true
      shift
      ;;
    --fast)
      fast=true
      shift
      ;;
    --profile-server)
      profile_server=true
      fast=true
      shift
      ;;
    --bundle)
      bundle=true
      shift
      ;;
    --universal)
      universal=true
      shift
      ;;
    *)
      echo "Unknown flag $1"
      exit 1
      ;;
  esac
done

if [[ "$OSTYPE" == "darwin"* ]]; then
    # Oldest macOS the binaries run on. Keep in sync with LSMinimumSystemVersion
    # in utils.sh (create_app_bundle reads this variable).
    export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}"
    libprefix="lib"
    libsuffix=".dylib"
    binsuffix=""
elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
    libprefix="lib"
    libsuffix=".so"
    binsuffix=""
elif [[ "$OSTYPE" == "msys" || "$OSTYPE" == "cygwin" ]]; then
    libprefix=""
    libsuffix=".dll"
    binsuffix=".exe"
else
    echo "Unsupported OSTYPE: '$OSTYPE'"
    exit 1
fi

if [[ $universal == true && "$OSTYPE" != "darwin"* ]]; then
    echo "--universal is only supported on macOS." >&2
    exit 1
fi

if [[ -z "${PHX_VERSION:-}" || -z "${PHX_VERSION//[[:space:]]/}" ]]; then
    workspace_version=$(awk '
        { sub(/\r$/, "") }
        /^\[workspace\.package\][[:space:]]*(#.*)?$/ { in_section = 1; next }
        /^\[/ { in_section = 0 }
        in_section && /^[[:space:]]*version[[:space:]]*=[[:space:]]*"[^"]+"/ {
            sub(/^[^=]*=[[:space:]]*"/, "")
            sub(/".*/, "")
            print
            exit
        }
    ' Cargo.toml)
    if [[ -z "${workspace_version//[[:space:]]/}" ]]; then
        echo "Failed to determine [workspace.package] version from Cargo.toml" >&2
        exit 1
    fi
    export PHX_VERSION="${workspace_version}-dev"
fi

# The stats/profiler server is a cargo feature of meridian (doc/STAT_SERVER.md)
features=()
if [[ $profile_server == true ]]; then
    features=(--features stats-server)
fi

if [[ $debug == true ]]; then
    profile_dir="debug"
    cargo_profile_args=()
elif [[ $fast == true ]]; then
    profile_dir="release-fast"
    cargo_profile_args=(--profile release-fast)
else
    profile_dir="release"
    cargo_profile_args=(--release)
fi

if [[ $universal == true ]]; then
    if ! command -v lipo >/dev/null 2>&1; then
        echo "lipo is required for --universal builds (install Xcode Command Line Tools)." >&2
        exit 1
    fi
    if ! command -v codesign >/dev/null 2>&1; then
        echo "codesign is required for --universal builds (install Xcode Command Line Tools)." >&2
        exit 1
    fi
    if command -v rustup >/dev/null 2>&1; then
        installed_targets="$(rustup target list --installed)"
        for target in aarch64-apple-darwin x86_64-apple-darwin; do
            if ! grep -qx "$target" <<< "$installed_targets"; then
                echo "Missing Rust target '${target}'. Install both macOS targets with:" >&2
                echo "  rustup target add aarch64-apple-darwin x86_64-apple-darwin" >&2
                exit 1
            fi
        done
    fi

    cargo build --target aarch64-apple-darwin "${cargo_profile_args[@]}" "${features[@]}" --color auto
    cargo build --target x86_64-apple-darwin "${cargo_profile_args[@]}" "${features[@]}" --color auto
else
    target_dir="target/${profile_dir}"
    cargo build "${cargo_profile_args[@]}" "${features[@]}" --color auto
fi

if [[ $run_tests == true ]]; then
    # Debug builds test in the dev profile. Optimized builds test in the
    # ci-test profile rather than release: test binaries must unwind, and
    # release's fat LTO would make every test build as slow as a shipping one.
    if [[ $debug == true ]]; then
        test_profile="dev"
    else
        test_profile="ci-test"
    fi
    cargo clippy --profile "$test_profile" --workspace --all-targets "${features[@]}" -- -D warnings
    cargo test --profile "$test_profile" "${features[@]}" --no-fail-fast --color auto
fi

# Re-populate the 'bin' directory.
rm -rf bin && mkdir -p bin

if [[ $universal == true ]]; then
    echo "Combining arm64 and x86_64 slices into universal binaries..."
    lipo -create \
        "target/aarch64-apple-darwin/${profile_dir}/meridian${binsuffix}" \
        "target/x86_64-apple-darwin/${profile_dir}/meridian${binsuffix}" \
        -output "bin/meridian${binsuffix}"
    lipo -create \
        "target/aarch64-apple-darwin/${profile_dir}/${libprefix}phx${libsuffix}" \
        "target/x86_64-apple-darwin/${profile_dir}/${libprefix}phx${libsuffix}" \
        -output "bin/${libprefix}phx${libsuffix}"

    for binary in "bin/meridian${binsuffix}" "bin/${libprefix}phx${libsuffix}"; do
        archs="$(lipo -archs "${binary}")"
        if [[ " ${archs} " != *" arm64 "* || " ${archs} " != *" x86_64 "* ]]; then
            echo "Expected universal (arm64 + x86_64) Mach-O binary for ${binary}, got: ${archs}" >&2
            exit 1
        fi
    done

    # Ad-hoc sign the universal Mach-O binaries so both slices have valid
    # signatures when run directly from bin/.
    codesign --force --sign - "bin/${libprefix}phx${libsuffix}"
    codesign --force --sign - "bin/meridian${binsuffix}"
else
    cp "${target_dir}/meridian${binsuffix}" "bin/meridian${binsuffix}"
    cp "${target_dir}/${libprefix}phx${libsuffix}" "bin/${libprefix}phx${libsuffix}"
fi

if [[ $bundle == true ]]; then
    create_app_bundle bin
fi

if [[ $profile_server == true ]]; then
    echo "Built with the stats server: it starts with the game on http://127.0.0.1:8777"
    echo "(another port: bin/meridian${binsuffix} --stats-server <port>)"
fi
