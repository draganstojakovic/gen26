# Gen26

A low-latency Sega Genesis / Mega Drive frontend written in Odin with SDL2. It runs the
`genesis_plus_gx` libretro core and borrows its menus from the 1998 KGen98 emulator: a purple
modal drawn straight over the dimmed, frozen game frame, with a chunky gradient bitmap font.

Targets: Linux x86_64 and Windows x86_64.

## Build
Requires [Odin](https://odin-lang.org) (a recent nightly), Python 3 and SDL2 development files
(Linux: `libsdl2-dev`).

    make              # fetch the core, debug build  -> build/gen26
    make release      # optimized build
    make test         # unit tests (or ./test.sh, test.bat)
    ./package.sh      # Linux archive in dist/   (package.bat on Windows)

`package.sh` uses the system `libSDL2` unless `SDL2_LIB=/path/to/libSDL2-2.0.so.0` is set, in which
case that library is bundled (CI does this with an SDL2 built from source). `package.bat` bundles
`SDL2.dll` from the Odin install. Both expect the core in `cores/` (`make core`, or
`python tools/fetch_core.py --platform windows`).
`tools/fetch_core.py` downloads the latest nightly core from the libretro buildbot into `cores/`.
Official release archives instead ship a core that CI builds from the commit pinned as `GPGX_COMMIT`
in `.github/workflows/build.yml`.

## Run
    gen26 [rom.md|.bin|.gen|.smd|.zip]

With no ROM the menu opens on the in-app file browser (Load ROM).

| Key | Action |
|---|---|
| Esc | menu (pauses, flushes battery RAM) |
| Arrows, Enter / Z | navigate / select; Left/Right change values |
| Backspace / X | back (in the file browser Z and X type letters instead; use Enter / Backspace) |
| Type letters (file browser) | jump to the first entry with that prefix; Shift+letter jumps to that drive; Home / End / PgUp / PgDn move |
| P | pause |
| F5 / F8 | quick save / quick load (slot 0-9) |
| F2 / F3 | previous / next slot |
| Tab | fast-forward (hold; `ff_toggle = on` to toggle) |
| F11, Alt+Enter | fullscreen |
| Ctrl+R | reset |

Player 1 default keys: arrows, Z/X/C = A/B/C, A/S/D = X/Y/Z, Enter = Start, Right Shift = Mode.
Player 2: I/J/K/L, N/M/, = A/B/C, T/Y/U = X/Y/Z, keypad Enter = Start. Rebind from
Controller Menu. Game controllers hot-plug (first two go to ports 1 and 2).

## Features
- Audio-clock pacing with dynamic rate control (the core runs at ~59.92 Hz, not 60); vsync pacing
  is used only when the display refresh is within 0.5% of the core rate.
- Mid-game resolution changes (256/320 x 224/448), pitch-aware RGB565 / XRGB8888 / 1555 upload.
- Battery RAM (`saves/<rom>.srm`, written atomically) and 10 save-state slots (`.gs0`-`.gs9`).
- Video: `vesa` (crisp, integer or aspect-correct) or `ntsc` (software composite colour bleed)
  plus optional scanlines.
- Optional 1-2 frame run-ahead (`runahead = 1`) to remove internal game lag. It turns itself
  off if the machine cannot keep up.
- Game Genie / Action Replay codes (`saves/<rom>.cht`).
- ROMs from `.zip` are extracted in memory.

## Files and configuration
| What | Linux | Windows |
|---|---|---|
| `gen26.ini` | `$XDG_CONFIG_HOME/gen26` (default `~/.config/gen26`) | `%APPDATA%\gen26` |
| `saves/` (battery RAM, save states, cheats) | `$XDG_DATA_HOME/gen26` (default `~/.local/share/gen26`) | `%APPDATA%\gen26` |
| `system/` (core BIOS files) | same as `saves/` | same as `saves/` |

The menus write to `gen26.ini`; a default one is created on first run. Per-ROM overrides use a
`[rom:XXXXXXXX]` section (CRC32 of the ROM) with the same keys, plus `core.<option>` for libretro
core options. The core library is found in `cores/` beside the executable.

## Backdrop
When no ROM is running the original KGen98 shows a small dithered picture behind the menu.
Gen26 ships none. To get the same look, put your own `backdrop.bmp` in the config directory
(`$XDG_CONFIG_HOME/gen26` or `%APPDATA%\gen26`); it is scaled with nearest-neighbour filtering
into a 248x224 window (like the original) and darkened. Use a 248x224 picture (reduced palette
and dithered for the authentic look). Only BMP is read.

Do not redistribute console promotional photography, box art, or logos/wordmarks (Sega and
Genesis are trademarks of their owners) in forks or releases without permission. Use a picture
you made yourself (a photo of your own console or original pixel art, with logos omitted) or
keep a personal file on your own machine.

## Development
`make test` runs the unit tests. Handy flags: `--stats`, `--check-state`, `--check-runahead`,
`--screenshot out.bmp --menu <page>`, `--browse DIR`, `--nav down,select`, `--pacing audio|vsync`,
`--runahead N`. Under CI-like conditions use `SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy`.

## Releasing
The version lives in the `VERSION` file (`MAJOR.MINOR.PATCH`) and is baked into the binary
(`gen26 --version`, window title, menu footer). To cut a release:

    # 1. bump VERSION, commit, merge to master
    # 2. tag the master commit and push the tag
    git tag v0.1.0
    git push origin v0.1.0

`.github/workflows/build.yml` builds, tests, smoke-tests and packages Linux and Windows archives
(`gen26-<version>-<platform>`) on every push to master and every pull request. A tag also publishes
them, with `SHA256SUMS`, as a GitHub release: it is created as a draft, filled with the files, and
published only when complete. The workflow rejects the tag up front unless it matches `VERSION` and
points at a commit on `master`.

## License and disclaimer
Gen26's source code is released under the [MIT License](LICENSE). Release archives also bundle
third-party software, including the Genesis Plus GX core, which is **non-commercial**: do not sell
the archives or use them in a commercial product or activity. See [THIRD_PARTY.md](THIRD_PARTY.md)
and `third_party/` for the components and their license texts.

**No warranty.** Gen26 is provided "as is", without warranty of any kind. To the fullest extent
permitted by law, the author is not liable for any damage, data loss (including save files), or
other harm arising from its use. You use it at your own risk.

Gen26 includes no games. Only use ROMs you are legally entitled to.
