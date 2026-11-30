package main

import "core:path/filepath"
import "core:strings"
import sdl "vendor:sdl2"

// Optional idle-screen backdrop: when no ROM is running, KGen98 shows a low-resolution
// dithered picture behind the menu. Gen26 ships NO such artwork. If the user places a
// `backdrop.bmp` in the config directory it is drawn nearest-neighbour scaled into a 248x224 window of the 4:3
// UI area, darkened, behind the dimmed menu. See README ("Backdrop") for legal notes.
BACKDROP_FILE :: "backdrop.bmp"
BACKDROP_DARKEN :: 100 // colour modulation 0..255 (drawn after the dim pass, ~0.39 brightness like the reference)
// The reference shows its picture in a 248x224 window at (36, 8) of the 320x240 frame; black elsewhere.
BACKDROP_X, BACKDROP_Y, BACKDROP_W, BACKDROP_H :: 36, 8, 248, 224

Backdrop :: struct {
	tex:    ^sdl.Texture,
	w, h:   int,
	tried:  bool,
	custom: string, // optional explicit path (tests / future setting)
}

backdrop: Backdrop

backdrop_path :: proc() -> string {
	if backdrop.custom != "" {return backdrop.custom}
	p, _ := filepath.join({config_dir(), BACKDROP_FILE}, context.temp_allocator)
	return p
}

// backdrop_load loads the file once; a missing or unreadable file simply means "no backdrop".
backdrop_load :: proc(ren: ^sdl.Renderer, path: string) -> bool {
	backdrop_free()
	surf := sdl.LoadBMP(strings.clone_to_cstring(path, context.temp_allocator))
	if surf == nil {return false}
	defer sdl.FreeSurface(surf)
	sdl.SetHint(sdl.HINT_RENDER_SCALE_QUALITY, "nearest")
	tex := sdl.CreateTextureFromSurface(ren, surf)
	if tex == nil {return false}
	sdl.SetTextureColorMod(tex, BACKDROP_DARKEN, BACKDROP_DARKEN, BACKDROP_DARKEN)
	backdrop.tex = tex
	backdrop.w, backdrop.h = int(surf.w), int(surf.h)
	return true
}

backdrop_free :: proc() {
	if backdrop.tex != nil {sdl.DestroyTexture(backdrop.tex)}
	backdrop.tex = nil
	backdrop.w, backdrop.h = 0, 0
}

// backdrop_draw paints the picture when the idle menu is showing. Cheap no-op otherwise.
backdrop_draw :: proc() {
	if app.rom_loaded || app.state != .Menu {return}
	if !backdrop.tried {
		backdrop.tried = true
		backdrop_load(app.video.ren, backdrop_path())
	}
	if backdrop.tex == nil {return}
	ww, wh: i32
	sdl.GetRendererOutputSize(app.video.ren, &ww, &wh)
	dst := compute_dest(int(ww), int(wh), UI_W, UI_H, 4.0 / 3.0, app.settings.integer_scale)
	sub := sdl.Rect {
		dst.x + i32(BACKDROP_X * int(dst.w) / UI_W),
		dst.y + i32(BACKDROP_Y * int(dst.h) / UI_H),
		i32(BACKDROP_W * int(dst.w) / UI_W),
		i32(BACKDROP_H * int(dst.h) / UI_H),
	}
	sdl.RenderCopy(app.video.ren, backdrop.tex, nil, &sub)
}
