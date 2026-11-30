#!/bin/sh
# Fetch the genesis_plus_gx core for the current platform (wrapper around fetch_core.py).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
exec python3 "$here/fetch_core.py" "$@"
