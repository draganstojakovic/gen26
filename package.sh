#!/usr/bin/env bash
# Builds a release and packs it as dist/gen26-<version>-linux-x86_64.tar.gz: the program, the
# libretro core (cores/, fetched by tools/fetch_core.py), the README, VERSION and licenses.
#
# The program looks for SDL2 in its own lib/ folder first, then on the system. Set SDL2_LIB to a
# libSDL2-2.0.so.0 to bundle that one; the CI release builds it from source so that it loads X11,
# Wayland and the sound servers itself. Without SDL2_LIB the package needs SDL2 installed.

set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(tr -d '[:space:]' < VERSION)
if [[ -z "$VERSION" ]]; then
    echo "Could not read VERSION" >&2
    exit 1
fi
NAME="gen26-$VERSION-linux-x86_64"
STAGE="dist/$NAME"
CORE=cores/genesis_plus_gx_libretro.so
if [[ ! -f "$CORE" ]]; then
    echo "$CORE is missing: run tools/fetch_core.py --platform linux" >&2
    exit 1
fi

LINKER_FLAGS='-Wl,-rpath,$ORIGIN/lib'
if [[ -n "${SDL2_LIB:-}" ]]; then
    LINKER_FLAGS+=" -L$(dirname "$SDL2_LIB")"
fi

rm -rf "$STAGE" "dist/$NAME.tar.gz"
mkdir -p "$STAGE/cores"
# Full speed optimization, no runtime checks. (-o:aggressive gave no gain; -lto is unusable with
# the LLVM the compiler bundles.)
odin build src \
    -o:speed -no-bounds-check -disable-assert -no-type-assert \
    -extra-linker-flags:"$LINKER_FLAGS" \
    -out:"$STAGE/gen26"
strip "$STAGE/gen26"
if [[ -n "${SDL2_LIB:-}" ]]; then
    mkdir -p "$STAGE/lib"
    cp -L "$SDL2_LIB" "$STAGE/lib/libSDL2-2.0.so.0"
fi
cp "$CORE" "$STAGE/cores/"
cp README.md VERSION LICENSE THIRD_PARTY.md "$STAGE/"
cp -r third_party "$STAGE/"
tar -C dist -czf "dist/$NAME.tar.gz" "$NAME"

GLIBC=$(objdump -T "$STAGE/gen26" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -n 1)
echo "Packed dist/$NAME.tar.gz (needs ${GLIBC/_/ } or newer)"
