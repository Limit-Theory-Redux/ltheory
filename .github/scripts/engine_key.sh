#!/bin/bash
# Prints two keys for the commit $1, as `name=value` lines:
#   engine  the same for two commits whose engine binaries are the same
#   tests   the same for two commits whose scripts and resources give the engine's tests the same result
set -euo pipefail

# Everything counts as part of the engine, except folders and documents known not to go into it.
engine_files() {
  awk -F '\t' '
    { path = $2; gsub(/"/, "", path) }
    path ~ /^(res\/images\/LTR-Icon\.|tools\/licenses\/)/ { print; next }
    path !~ /^(ai|doc|docs|res|script|tools)\// && path !~ /\.md$/
  '
}

# The shaders, fonts, saves and scripts the engine's tests load.
test_files() {
  awk -F '\t' '
    { path = $2; gsub(/"/, "", path) }
    path ~ /^(res\/(font|shader|test)|script\/(Core\/Util|Shared\/Helpers))\//
  '
}

files=$(git ls-tree -r "$1")
echo "engine=$(engine_files <<< "$files" | sha256sum | cut -c1-12)"
echo "tests=$(test_files <<< "$files" | sha256sum | cut -c1-12)"
