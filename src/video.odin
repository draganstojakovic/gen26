package main

import "core:fmt"
import "core:math"
import "core:strings"
import sdl "vendor:sdl2"
import lr "libretro"

Video :: struct {
	win:        ^sdl.Window,
	ren:        ^sdl.Renderer,
	tex:        ^sdl.Texture,
	tex_w:      i32,
	tex_h:      i32,
	frame:      [dynamic]u32, // last converted frame (ARGB8888), also the UI freeze frame
	filtered:   [dynamic]u32, // output of the software filters
	w, h:       int,
	have_frame: bool,
	new_frame:  bool, // needs upload
	aspect:     f32,
	vsync:      bool,
	fullscreen: bool,
}

// convert_frame converts a core framebuffer to ARGB8888, honoring the row pitch (bytes).
convert_frame :: proc(dst: []u32, src: rawptr, w, h, pitch: int, fmt: lr.Pixel_Format) {
	base := cast([^]u8)src
	for y in 0 ..< h {
		row := base[y * pitch:]
		out := dst[y * w:][:w]
		switch fmt {
		case .RGB565:
			px := cast([^]u16)row
			for x in 0 ..< w {
				p := u32(px[x])
				r := (p >> 11) & 31
				g := (p >> 5) & 63
				b := p & 31
				out[x] = 0xFF000000 | ((r << 3 | r >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (b << 3 | b >> 2)
			}
		case .XRGB1555:
			px := cast([^]u16)row
			for x in 0 ..< w {
				p := u32(px[x])
				r := (p >> 10) & 31
				g := (p >> 5) & 31
				b := p & 31
				out[x] = 0xFF000000 | ((r << 3 | r >> 2) << 16) | ((g << 3 | g >> 2) << 8) | (b << 3 | b >> 2)
			}
		case .XRGB8888:
			px := cast([^]u32)row
			for x in 0 ..< w {
				out[x] = px[x] | 0xFF000000
			}
		}
	}
}

// compute_dest returns the destination rectangle for a w x h source with the given display
// aspect ratio inside a win_w x win_h window. With `integer`, the scale is a whole number
// of source lines (falls back to fitting when the window is smaller than 1x).
compute_dest :: proc(win_w, win_h, w, h: int, aspect: f32, integer: bool) -> (r: sdl.Rect) {
	if w <= 0 || h <= 0 || win_w <= 0 || win_h <= 0 {return}
	asp := f64(aspect)
	if asp <= 0 {asp = f64(w) / f64(h)}
	dw, dh: int
	if integer {
		s := min(win_h / h, int(f64(win_w) / (f64(h) * asp)))
		if s >= 1 {
			dh = h * s
			dw = int(math.round(f64(dh) * asp))
		}
	}
	if dw == 0 {
		if f64(win_w) / f64(win_h) > asp {
			dh = win_h
			dw = int(math.round(f64(dh) * asp))
		} else {
			dw = win_w
			dh = int(math.round(f64(dw) / asp))
		}
	}
	r = sdl.Rect{i32((win_w - dw) / 2), i32((win_h - dh) / 2), i32(dw), i32(dh)}
	return
}

video_init :: proc(v: ^Video, s: Settings) -> bool {
	flags := sdl.WINDOW_SHOWN | sdl.WINDOW_RESIZABLE
	v.win = sdl.CreateWindow(strings.clone_to_cstring(fmt.tprintf("Gen26 %s", version()), context.temp_allocator), sdl.WINDOWPOS_CENTERED, sdl.WINDOWPOS_CENTERED, 960, 720, flags)
	if v.win == nil {return false}
	v.ren = sdl.CreateRenderer(v.win, -1, {.ACCELERATED})
	if v.ren == nil {
		v.ren = sdl.CreateRenderer(v.win, -1, {.SOFTWARE})
		if v.ren == nil {return false}
	}
	v.aspect = 4.0 / 3.0
	video_set_fullscreen(v, s.fullscreen)
	return true
}

video_set_vsync :: proc(v: ^Video, on: bool) {
	v.vsync = on
	sdl.RenderSetVSync(v.ren, sdl.bool(on))
}

video_set_fullscreen :: proc(v: ^Video, on: bool) {
	v.fullscreen = on
	sdl.SetWindowFullscreen(v.win, sdl.WINDOW_FULLSCREEN_DESKTOP if on else sdl.WindowFlags{})
}

// video_invalidate_texture drops the game texture so it is recreated (e.g. new scale quality).
video_invalidate_texture :: proc(v: ^Video) {
	if v.tex != nil {sdl.DestroyTexture(v.tex)}
	v.tex = nil
	v.tex_w, v.tex_h = 0, 0
	v.new_frame = v.have_frame
}

video_destroy :: proc(v: ^Video) {
	if v.tex != nil {sdl.DestroyTexture(v.tex)}
	if v.ren != nil {sdl.DestroyRenderer(v.ren)}
	if v.win != nil {sdl.DestroyWindow(v.win)}
	delete(v.frame)
	delete(v.filtered)
	v^ = {}
}

@(private = "file")
ensure_texture :: proc(v: ^Video, w, h: int, linear: bool) {
	need_w := max(i32(w), 512)
	need_h := max(i32(h), 512)
	if v.tex != nil && v.tex_w >= need_w && v.tex_h >= need_h {return}
	if v.tex != nil {sdl.DestroyTexture(v.tex)}
	sdl.SetHint(sdl.HINT_RENDER_SCALE_QUALITY, "linear" if linear else "nearest")
	v.tex = sdl.CreateTexture(v.ren, .ARGB8888, .STREAMING, need_w, need_h)
	v.tex_w, v.tex_h = need_w, need_h
}

// video_submit stores a core frame (called from the video_refresh callback).
video_submit :: proc(v: ^Video, data: rawptr, w, h, pitch: int) {
	if data == nil {return} // duplicate frame: keep what we have
	if w * h > len(v.frame) {resize(&v.frame, w * h)}
	convert_frame(v.frame[:], data, w, h, pitch, env.pixel_format)
	v.w, v.h = w, h
	v.have_frame = true
	v.new_frame = true
}

// video_draw uploads (if needed) and draws the game frame. Does not present.
video_draw :: proc(v: ^Video, s: Settings) {
	sdl.SetRenderDrawColor(v.ren, 0, 0, 0, 255)
	sdl.RenderClear(v.ren)
	if !v.have_frame {return}
	ntsc := s.scale_mode == .NTSC
	use_filter := ntsc || s.scanlines
	fw, fh := v.w, v.h
	if use_filter && s.scanlines {fh = v.h * 2}
	ensure_texture(v, fw, fh, ntsc)
	if v.tex == nil {return}
	if v.new_frame {
		pixels := raw_data(v.frame)
		if use_filter {
			apply_filters(&v.filtered, v.frame[:v.w * v.h], v.w, v.h, ntsc, s.scanlines)
			pixels = raw_data(v.filtered)
		}
		r := sdl.Rect{0, 0, i32(fw), i32(fh)}
		sdl.UpdateTexture(v.tex, &r, pixels, i32(fw * 4))
		v.new_frame = false
	}
	ww, wh: i32
	sdl.GetRendererOutputSize(v.ren, &ww, &wh)
	dst := compute_dest(int(ww), int(wh), v.w, v.h, v.aspect, s.integer_scale)
	src := sdl.Rect{0, 0, i32(fw), i32(fh)}
	sdl.RenderCopy(v.ren, v.tex, &src, &dst)
}
