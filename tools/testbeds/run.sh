#!/usr/bin/env bash
# Starts a developer testbed (a scenario that is not part of the game:
# Config/Scenarios/Developer.lua). Run from anywhere:
#
#   tools/testbeds/run.sh <testbed> [engine options, e.g. --headless]
#
# LTR_SEED=<seed> in front picks another seed.
#
# The binary is the first of bin/meridian, target/release-fast,
# target/release and target/debug; MERIDIAN_BIN overrides it.
set -euo pipefail

usage() {
    cat <<'TXT'
Usage: tools/testbeds/run.sh <testbed> [engine options]

  weapons     armed capital ship against target drones  (Testbeds/WeaponSystem)
  explosion   one volumetric explosion to tune           (Testbeds/Explosion)
  sensors     passive/active sensor setups               (Testbeds/Sensor)
  planet      a generated planet with moons              (PlanetTest)
  moon        a generated moon                           (MoonTest)
TXT
}

state_of() {
    case "$1" in
        weapons) echo "Testbeds/WeaponSystem" ;;
        explosion) echo "Testbeds/Explosion" ;;
        sensors) echo "Testbeds/Sensor" ;;
        planet) echo "PlanetTest" ;;
        moon) echo "MoonTest" ;;
        *) return 1 ;;
    esac
}

if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
    usage
    exit 0
fi
if ! state=$(state_of "$1"); then
    echo "No testbed '$1'." >&2
    usage >&2
    exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
bin="${MERIDIAN_BIN:-}"
if [ -z "$bin" ]; then
    for candidate in bin/meridian target/release-fast/meridian target/release/meridian target/debug/meridian; do
        if [ -x "$candidate" ]; then bin="$candidate"; break; fi
    done
fi
if [ -z "$bin" ]; then
    echo "No meridian binary: build one (cargo build --profile release-fast) or set MERIDIAN_BIN." >&2
    exit 1
fi
shift
exec "$bin" "$@" "$state"
