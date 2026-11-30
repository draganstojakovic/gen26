#!/usr/bin/env bash
# Runs the unit tests. The tests share one global core environment, so they run on one thread.
# Set SDL2_LIB to a libSDL2-2.0.so.0 (as package.sh does) to link against that SDL2 instead of
# the system one; the CI builds it from source.
set -euo pipefail
cd "$(dirname "$0")"

FLAGS=()
if [[ -n "${SDL2_LIB:-}" ]]; then
    DIR=$(dirname "$SDL2_LIB")
    FLAGS+=("-extra-linker-flags:-L$DIR -Wl,-rpath,$DIR")
fi

set -x
odin test src -vet-unused-imports -define:ODIN_TEST_THREADS=1 "${FLAGS[@]}"
