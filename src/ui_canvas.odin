package main

import "core:math"
import sdl "vendor:sdl2"

// The UI is drawn on a 320x240 virtual canvas (ARGB, transparent background) that is
// stretched over the window with nearest-neighbour scaling.
UI_W :: 320
UI_H :: 240
CELL_X :: 8 // glyph advance (7 px glyph + 1 px gap)
CELL_Y :: 9 // text row pitch

Wave_Dir :: enum {
	None, // no shimmer (gray text)
	Down, // red / yellow text: white band travels top to bottom
	Up, // blue text: bottom to top
}

Gradient :: struct {
	top, bot: u32, // 0xRRGGBB
	wave:     Wave_Dir,
	rows:     [7]u32, // exact per-row colours (0xRRGGBB); used instead of top..bot when rows[0] != 0
}

// Palette from the KGen98 reference. Gradient bases are the *resting* colours measured from a
// DOSBox capture (earlier static screenshots caught the white shimmer mid-sweep, which made the
// titles look pink and the selection pale).
COL_MODAL  :: u32(0xFF3C0C59)
COL_BORDER :: u32(0xFFF3F3F3)
COL_BLACK  :: u32(0xFF000000)

G_TITLE  :: Gradient{0xFF4141, 0xFF0000, .Down, {}}
G_RED    :: Gradient{0xFF4141, 0xFF0000, .Down, {}}
G_SEL    :: Gradient{0xFFFF20, 0xFFEB00, .Down, {}}
G_NORM   :: Gradient{0, 0, .None, {0x595959, 0x757575, 0x929292, 0xC3C3C3, 0x929292, 0x757575, 0x595959}}
G_DIM    :: Gradient{0, 0, .None, {0x383838, 0x464646, 0x595959, 0x757575, 0x595959, 0x464646, 0x383838}}
G_PATH   :: Gradient{0x4048FF, 0x0000FF, .Up, {}}
G_FOOT   :: Gradient{0x4048FF, 0x0000FF, .Up, {}}
G_DIR    :: Gradient{0, 0, .None, {0xB2B6F3, 0xCFD3F3, 0xCFD3F3, 0xB2B6F3, 0x969EF7, 0x7982F7, 0x5965FB}} // directory entries: never shimmer
G_HELP   :: Gradient{0x0000FF, 0x0000FF, .Up, {}} // help page text: pure blue at rest, shimmers bottom to top
G_BLUE   :: Gradient{0x4048FF, 0x0000FF, .None, {}}
G_YELLOW :: Gradient{0xFFDB00, 0xFFDB00, .None, {}}

Canvas :: struct {
	pix: [UI_W * UI_H]u32,
}

canvas: Canvas

canvas_clear :: proc() {
	for &p in canvas.pix {p = 0}
}

fill_rect :: proc(x, y, w, h: int, color: u32) {
	for yy in max(y, 0) ..< min(y + h, UI_H) {
		for xx in max(x, 0) ..< min(x + w, UI_W) {
			canvas.pix[yy * UI_W + xx] = color
		}
	}
}

border_rect :: proc(x, y, w, h: int, color: u32) {
	fill_rect(x, y, w, 1, color)
	fill_rect(x, y + h - 1, w, 1, color)
	fill_rect(x, y, 1, h, color)
	fill_rect(x + w - 1, y, 1, h, color)
}

// box draws a filled rectangle with the flat KGen border.
box :: proc(x, y, w, h: int, fill: u32 = COL_MODAL) {
	fill_rect(x, y, w, h, fill)
	border_rect(x, y, w, h, COL_BORDER)
}

// dac_snap rounds an 8-bit channel to the nearest value a 6-bit VGA DAC entry can show
// (expanded as (c << 2) | (c >> 4)), so every gradient row is a real KGen98 palette colour.
dac_snap :: proc(v: u32) -> u32 {
	c := (v * 63 + 127) / 255
	return (c << 2) | (c >> 4)
}

lerp_rgb :: proc(a, b: u32, t: f32) -> u32 {
	ch :: proc(a, b: u32, shift: u32, t: f32) -> u32 {
		x := f32((a >> shift) & 0xFF)
		y := f32((b >> shift) & 0xFF)
		return dac_snap(u32(x + (y - x) * t + 0.5) & 0xFF)
	}
	return 0xFF000000 | (ch(a, b, 16, t) << 16) | (ch(a, b, 8, t) << 8) | ch(a, b, 0, t)
}

// ---- white shimmer ----------------------------------------------------------------------
// Modelled on a KGen98 capture (then slowed to half speed): every ~1.9 s a soft white band sweeps vertically through
// each line of text. Red/yellow text is swept top to bottom, blue text bottom to top; gray
// text never shimmers. Each line animates on its own (the phase depends only on the row
// inside the line), driven by the wall clock so it keeps moving while emulation is paused.
WAVE_PERIOD :: 1.85
WAVE_LAG :: 0.3 // fraction of a period between the first and last glyph row
WAVE_PEAK :: 0.78

ui_clock: f64 // seconds, from SDL_GetPerformanceCounter

ui_clock_update :: proc() {
	ui_clock = f64(sdl.GetPerformanceCounter()) / f64(sdl.GetPerformanceFrequency())
}

// wave_k returns the white blend 0..1 for glyph row `row` of `rows` at time `t`.
wave_k :: proc(row, rows: int, t: f64, dir: Wave_Dir) -> f32 {
	if dir == .None {return 0}
	f := f64(row) / f64(max(rows - 1, 1))
	if dir == .Up {f = 1 - f}
	p := t / WAVE_PERIOD - WAVE_LAG * f
	p -= math.floor(p)
	rc := 0.5 - 0.5 * math.cos(2 * math.PI * p) // raised cosine, peak at p = 0.5
	k := clamp((rc - 0.2) / 0.8, 0, 1)
	return f32(k * k * (3 - 2 * k) * WAVE_PEAK)
}

blend_white :: proc(c: u32, k: f32) -> u32 {
	return lerp_rgb(c, 0xFFFFFF, k)
}

// The reference renders its UI natively into the 320x240 frame with an 8x8-cell font: glyphs are
// 7 px wide, rows 0..6 carry the per-row colour, row 7 is only used by descenders. There is no
// filtering of any kind; the soft look comes from the low resolution when the frame is scaled up.
GLYPH_ROWS :: 7 // coloured rows (row 7 reuses the last colour)

row_color :: proc(g: Gradient, r: int) -> u32 {
	if g.rows[0] != 0 {return 0xFF000000 | g.rows[r]}
	return lerp_rgb(g.top, g.bot, f32(r) / f32(GLYPH_ROWS - 1))
}

draw_glyph :: proc(x, y: int, c: u8, g: Gradient) {
	rows := glyph(c)
	for r in 0 ..< 8 {
		bits := rows[r]
		if bits == 0 {continue}
		gr := min(r, GLYPH_ROWS - 1)
		col := row_color(g, gr)
		if g.wave != .None {col = blend_white(col, wave_k(gr, GLYPH_ROWS, ui_clock, g.wave))}
		py := y + r
		if py < 0 || py >= UI_H {continue}
		for b in 0 ..< 7 {
			px := x + b
			if bits & (1 << u32(b)) != 0 && px >= 0 && px < UI_W {canvas.pix[py * UI_W + px] = col}
		}
	}
}

text_width :: proc(s: string) -> int {return len(s) * CELL_X}

draw_text :: proc(x, y: int, s: string, g: Gradient) -> int {
	for i in 0 ..< len(s) {draw_glyph(x + i * CELL_X, y, s[i], g)}
	return len(s) * CELL_X
}

draw_text_centered :: proc(cx, y: int, s: string, g: Gradient) {
	draw_text(cx - text_width(s) / 2, y, s, g)
}

// ---- icons (8x8 bitmaps copied from KGen98, see ui_icons.odin) ----

draw_icon :: proc(x, y: int, ic: ^Icon) {
	for r in 0 ..< 8 {
		for c in 0 ..< 8 {
			v := ic[r * 8 + c]
			px, py := x + c, y + r
			if v != 0 && px >= 0 && px < UI_W && py >= 0 && py < UI_H {canvas.pix[py * UI_W + px] = v}
		}
	}
}

canvas_upload :: proc(tex: ^sdl.Texture) {
	sdl.UpdateTexture(tex, nil, &canvas.pix, UI_W * 4)
}
