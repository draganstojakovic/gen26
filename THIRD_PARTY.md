# Third-party software

Gen26's own code is under the MIT License (`LICENSE`). Release archives also contain, or are built
with, the third-party components below. Their full license texts are in `third_party/`, and each
remains under its own terms.

| Component | Where it is | License | Text |
|---|---|---|---|
| Genesis Plus GX (libretro core) | `cores/genesis_plus_gx_libretro.*` in release archives, built from the libretro/Genesis-Plus-GX commit named in `third_party/GENESIS_PLUS_GX_VERSION.txt` inside each archive (not stored in the repository; local development builds use the nightly that `tools/fetch_core.py` downloads) | Custom, **non-commercial**: may not be sold or used in a commercial product or activity; notices must be reproduced. Contains parts under other licenses (Nuked OPN2: LGPL 2.1+; Tremor; minimp3: CC0; MAME-derived code) | `third_party/GENESIS_PLUS_GX.txt` |
| SDL2 | `SDL2.dll` (Windows archive), `lib/libSDL2-2.0.so.0` (Linux archive) | zlib | `third_party/SDL2.txt` |
| Odin runtime and `core:` / `vendor:` libraries | compiled into the `gen26` executable | zlib-style | `third_party/ODIN.txt` |
| libretro API header | `src/libretro/` bindings are transcribed from `libretro.h` | MIT | `third_party/LIBRETRO.txt` |
| Menu font (glyph shapes) | `src/font.odin` | Not Gen26's work: the 7x8 glyphs were reconstructed pixel for pixel from screenshots of the KGen98 emulator's menu font. Gen26 claims no rights in the glyph shapes, and the MIT License does not cover them | none |
| File browser icons | `src/ui_icons.odin` | Not Gen26's work: the five 8x8 icons were sampled pixel for pixel from screenshots of the KGen98 emulator's file browser. Gen26 claims no rights in them, and the MIT License does not cover them | none |

## What this means for you
- **Non-commercial.** Because the bundled Genesis Plus GX core forbids commercial use and sale,
  the release archives must not be sold or used in a commercial product or activity. Gen26's own
  source code is MIT, but a package that includes the core is bound by the core's terms too.
- **Redistribution.** Anyone redistributing the archives must keep `LICENSE`, `THIRD_PARTY.md` and
  the `third_party/` folder with them, as the licenses above require.
- **LGPL part of the core.** Nuked OPN2 is LGPL 2.1+. Every Gen26 release has the complete source of
  the exact core it ships attached as `genesis_plus_gx-<commit>-source.tar.gz`, where `<commit>` is
  the one named in `third_party/GENESIS_PLUS_GX_VERSION.txt` and in the release notes. Upstream:
  <https://github.com/libretro/Genesis-Plus-GX>.

## ROMs
Gen26 contains no games and no console firmware. You need to supply ROM files you are legally
entitled to use. The authors do not provide, host or endorse pirated ROMs.

## No affiliation
Gen26 is an independent project. "Sega", "Genesis" and "Mega Drive" are trademarks of their
respective owners. Gen26 is not affiliated with or endorsed by them, by the Genesis Plus GX or
libretro projects, or by the makers of the emulator whose menu look it imitates.
