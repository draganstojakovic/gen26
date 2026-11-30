package main

// Software video filters. They run on the converted ARGB frame before upload, so the SDL
// renderer stays portable (no GL/shader dependency).

MAX_FILTER_W :: 1024

@(private = "file")
Yiq :: struct {
	y, i, q: f32,
}

@(private = "file")
to_yiq :: #force_inline proc "contextless" (p: u32) -> Yiq {
	r := f32((p >> 16) & 0xFF)
	g := f32((p >> 8) & 0xFF)
	b := f32(p & 0xFF)
	return {
		0.299 * r + 0.587 * g + 0.114 * b,
		0.596 * r - 0.274 * g - 0.322 * b,
		0.211 * r - 0.523 * g + 0.312 * b,
	}
}

@(private = "file")
from_yiq :: #force_inline proc "contextless" (c: Yiq) -> u32 {
	clamp8 :: #force_inline proc "contextless" (v: f32) -> u32 {
		return u32(clamp(v, 0, 255) + 0.5)
	}
	r := c.y + 0.956 * c.i + 0.621 * c.q
	g := c.y - 0.272 * c.i - 0.647 * c.q
	b := c.y - 1.106 * c.i + 1.703 * c.q
	return 0xFF000000 | (clamp8(r) << 16) | (clamp8(g) << 8) | clamp8(b)
}

// ntsc_row blends one row horizontally like a composite signal: luma is lightly low-passed
// (so 1-pixel dither columns merge) and chroma is smeared over about five pixels.
ntsc_row :: proc(dst, src: []u32) {
	w := len(src)
	if w == 0 || w > MAX_FILTER_W {
		copy(dst, src)
		return
	}
	px: [MAX_FILTER_W]Yiq
	for x in 0 ..< w {px[x] = to_yiq(src[x])}
	at :: #force_inline proc "contextless" (px: ^[MAX_FILTER_W]Yiq, x, w: int) -> Yiq {
		return px[clamp(x, 0, w - 1)]
	}
	for x in 0 ..< w {
		a := at(&px, x - 2, w)
		b := at(&px, x - 1, w)
		c := px[x]
		d := at(&px, x + 1, w)
		e := at(&px, x + 2, w)
		out := Yiq {
			y = (b.y + 2 * c.y + d.y) * 0.25,
			i = (a.i + 2 * b.i + 3 * c.i + 2 * d.i + e.i) * (1.0 / 9.0),
			q = (a.q + 2 * b.q + 3 * c.q + 2 * d.q + e.q) * (1.0 / 9.0),
		}
		dst[x] = from_yiq(out)
	}
}

// SCANLINE_DIM is the brightness of the gap row between scanlines (0..256).
SCANLINE_DIM :: 150

dim_pixel :: #force_inline proc "contextless" (p: u32, k: u32) -> u32 {
	r := (((p >> 16) & 0xFF) * k) >> 8
	g := (((p >> 8) & 0xFF) * k) >> 8
	b := ((p & 0xFF) * k) >> 8
	return 0xFF000000 | (r << 16) | (g << 8) | b
}

// apply_filters writes the filtered frame into dst and returns its dimensions. With
// scanlines every source row becomes a bright row followed by a dimmed gap row.
apply_filters :: proc(dst: ^[dynamic]u32, src: []u32, w, h: int, ntsc, scanlines: bool) -> (ow, oh: int) {
	ow = w
	oh = h * 2 if scanlines else h
	if len(dst) < ow * oh {resize(dst, ow * oh)}
	row := make([]u32, w, context.temp_allocator)
	for y in 0 ..< h {
		s := src[y * w:][:w]
		if ntsc {
			ntsc_row(row, s)
		} else {
			copy(row, s)
		}
		if scanlines {
			copy(dst[(2 * y) * w:][:w], row)
			gap := dst[(2 * y + 1) * w:][:w]
			for x in 0 ..< w {gap[x] = dim_pixel(row[x], SCANLINE_DIM)}
		} else {
			copy(dst[y * w:][:w], row)
		}
	}
	return
}
