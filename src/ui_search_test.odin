package main

import "core:testing"

@(private = "file")
mk :: proc(names: []string) -> Browser {
	b: Browser
	append(&b.entries, Entry{name = "..", kind = .Up})
	for n in names {append(&b.entries, Entry{name = n, kind = .File})}
	return b
}

@(test)
test_prefix_search_buffer :: proc(t: ^testing.T) {
	b := mk({"Alex Kidd.bin", "Sonic 2.bin", "Sonic 3.bin", "Streets.bin", "Sword.bin", "Zool.smd"})
	defer delete(b.entries)
	s: Search

	browser_type(&b, &s, 's', 1000)
	testing.expect_value(t, b.entries[b.sel].name, "Sonic 2.bin") // first S...
	browser_type(&b, &s, 'o', 1100)
	browser_type(&b, &s, 'n', 1200)
	testing.expect_value(t, b.entries[b.sel].name, "Sonic 2.bin")
	testing.expect_value(t, search_text(&s), "son")

	// after the timeout a new letter restarts the buffer and cycles to the next initial match
	browser_type(&b, &s, 's', 1200 + SEARCH_TIMEOUT_MS + 5)
	testing.expect_value(t, search_text(&s), "s")
	testing.expect_value(t, b.entries[b.sel].name, "Sonic 3.bin")

	// no match leaves the cursor alone
	sel := b.sel
	browser_type(&b, &s, 'q', 1300 + SEARCH_TIMEOUT_MS * 2)
	testing.expect_value(t, b.sel, sel)
}

@(test)
test_search_backspace_and_expiry :: proc(t: ^testing.T) {
	b := mk({"Sonic.bin", "Streets.bin"})
	defer delete(b.entries)
	s: Search
	testing.expect(t, !browser_untype(&b, &s, 10)) // empty: falls through to Back
	browser_type(&b, &s, 's', 100)
	browser_type(&b, &s, 't', 150)
	testing.expect_value(t, b.entries[b.sel].name, "Streets.bin")
	testing.expect(t, browser_untype(&b, &s, 200))
	testing.expect_value(t, b.entries[b.sel].name, "Sonic.bin")
	testing.expect(t, !browser_untype(&b, &s, 200 + SEARCH_TIMEOUT_MS + 1)) // expired
}

@(test)
test_drive_jump_and_case :: proc(t: ^testing.T) {
	b := mk({"a.bin"})
	defer delete(b.entries)
	append(&b.entries, Entry{name = "D:\\", kind = .Drive})
	browser_drive(&b, 'd')
	testing.expect_value(t, b.sel, 2)
	testing.expect(t, has_prefix_ci("SONIC", "son"))
	testing.expect(t, !has_prefix_ci("so", "son"))
}

@(test)
test_dac_snap_grid :: proc(t: ^testing.T) {
	for v in u32(0) ..= 255 {
		s := dac_snap(v)
		c := s >> 2
		testing.expect_value(t, s, (c << 2) | (c >> 4))
	}
	testing.expect_value(t, dac_snap(0xFF), u32(0xFF))
	testing.expect_value(t, dac_snap(0x3C), u32(0x3C)) // modal channel is already on the grid
	// gradient rows always land on the grid
	for r in 0 ..< 7 {
		col := lerp_rgb(G_SEL.top, G_SEL.bot, f32(r) / 6)
		for sh in ([]u32{0, 8, 16}) {
			v := (col >> sh) & 0xFF
			testing.expect_value(t, dac_snap(v), v)
		}
	}
}

@(test)
test_wave_direction_and_period :: proc(t: ^testing.T) {
	peak: f32
	for i in 0 ..< 500 {
		for row in 0 ..< GLYPH_ROWS {
			for d in ([]Wave_Dir{.Down, .Up}) {
				k := wave_k(row, GLYPH_ROWS, f64(i) * 0.01, d)
				testing.expect(t, k >= 0 && k <= 1)
				peak = max(peak, k)
			}
			testing.expect_value(t, wave_k(row, GLYPH_ROWS, f64(i) * 0.01, .None), f32(0))
		}
	}
	testing.expect(t, peak > 0.7)
	// periodic
	testing.expect(t, abs(wave_k(3, GLYPH_ROWS, 0.4, .Down) - wave_k(3, GLYPH_ROWS, 0.4 + WAVE_PERIOD, .Down)) < 1e-4)
	// Down: the top row peaks before the bottom row; Up is the mirror image
	peak_t :: proc(row: int, d: Wave_Dir) -> f64 {
		best, bt := f32(-1), 0.0
		for i in 0 ..< int(WAVE_PERIOD * 1000) {
			tt := f64(i) * 0.001
			if k := wave_k(row, GLYPH_ROWS, tt, d); k > best {best, bt = k, tt}
		}
		return bt
	}
	testing.expect(t, peak_t(0, .Down) < peak_t(GLYPH_ROWS - 1, .Down))
	testing.expect(t, peak_t(0, .Up) > peak_t(GLYPH_ROWS - 1, .Up))
}

@(test)
test_wave_colour_assignment :: proc(t: ^testing.T) {
	testing.expect_value(t, G_TITLE.wave, Wave_Dir.Down)
	testing.expect_value(t, G_SEL.wave, Wave_Dir.Down)
	testing.expect_value(t, G_PATH.wave, Wave_Dir.Up)
	testing.expect_value(t, G_FOOT.wave, Wave_Dir.Up)
	testing.expect_value(t, G_HELP.wave, Wave_Dir.Up)
	testing.expect_value(t, G_NORM.wave, Wave_Dir.None)
	testing.expect_value(t, G_DIM.wave, Wave_Dir.None)
}

@(test)
test_glyph_native_pixels :: proc(t: ^testing.T) {
	canvas_clear()
	g := Gradient{0xFFFFFF, 0xFFFFFF, .None, {}}
	draw_glyph(20, 20, 'I', g)
	// 'I' = .######/...##../.../.######: crisp pixels, nothing outside the 7x8 cell
	testing.expect_value(t, canvas.pix[20 * UI_W + 20], u32(0))
	testing.expect_value(t, canvas.pix[20 * UI_W + 21], u32(0xFFFFFFFF))
	testing.expect_value(t, canvas.pix[20 * UI_W + 27], u32(0))
	testing.expect_value(t, canvas.pix[19 * UI_W + 23], u32(0))
	testing.expect_value(t, canvas.pix[28 * UI_W + 23], u32(0))
	// descender row only on glyphs that have one
	canvas_clear()
	draw_glyph(20, 20, 'g', g)
	any := false
	for c in 0 ..< 8 {if canvas.pix[27 * UI_W + 20 + c] != 0 {any = true}}
	testing.expect(t, any)
	canvas_clear()
}

@(test)
test_font_is_7_wide_and_complete :: proc(t: ^testing.T) {
	for c in FONT_FIRST ..= FONT_LAST {
		rows := glyph(u8(c))
		for r in rows {testing.expect(t, r & 0x80 == 0)}
		if c != ' ' {
			any := false
			for r in rows {if r != 0 {any = true}}
			testing.expect(t, any)
		}
	}
	testing.expect_value(t, CELL_X, 8)
	testing.expect_value(t, CELL_Y, 9)
}

@(test)
test_gray_rows_are_symmetric :: proc(t: ^testing.T) {
	for r in 0 ..< 7 {testing.expect_value(t, row_color(G_NORM, r), row_color(G_NORM, 6 - r))}
	testing.expect_value(t, row_color(G_NORM, 3), u32(0xFFC3C3C3))
}

@(test)
test_backdrop_path :: proc(t: ^testing.T) {
	backdrop.custom = ""
	p := backdrop_path()
	testing.expect(t, len(p) > len(BACKDROP_FILE))
	testing.expect_value(t, p[len(p) - len(BACKDROP_FILE):], BACKDROP_FILE)
	backdrop.custom = "/x/y.bmp"
	testing.expect_value(t, backdrop_path(), "/x/y.bmp")
	backdrop.custom = ""
}
