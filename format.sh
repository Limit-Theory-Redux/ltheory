#!/bin/sh
set -eu

cargo +nightly fmt
cargo fmt --manifest-path tools/crash-relay/Cargo.toml
