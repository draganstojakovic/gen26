package main

import "core:testing"

@(test)
test_ntsc_blends_dither :: proc(t: ^testing.T) {
	// Alternating black/white columns (a dither pattern) collapse to a mid grey.
	src: [16]u32
	for i in 0 ..< 16 {src[i] = 0xFFFFFFFF if i % 2 == 0 else 0xFF000000}
	dst: [16]u32
	ntsc_row(dst[:], src[:])
	for i in 4 ..< 12 { // interior pixels (away from the clamped edges)
		r := (dst[i] >> 16) & 0xFF
		testing.expect(t, r > 90 && r < 165, "interior is grey")
		testing.expect_value(t, (dst[i] >> 24) & 0xFF, 0xFF)
	}
	// A flat colour is preserved.
	flat: [8]u32
	for &p in flat {p = 0xFF336699}
	out: [8]u32
	ntsc_row(out[:], flat[:])
	for p in out {
		testing.expect(t, abs(int((p >> 16) & 0xFF) - 0x33) <= 2)
		testing.expect(t, abs(int((p >> 8) & 0xFF) - 0x66) <= 2)
		testing.expect(t, abs(int(p & 0xFF) - 0x99) <= 2)
	}
}

@(test)
test_apply_filters_dims :: proc(t: ^testing.T) {
	src := make([]u32, 4 * 3)
	defer delete(src)
	for &p in src {p = 0xFFFFFFFF}
	dst: [dynamic]u32
	defer delete(dst)

	w, h := apply_filters(&dst, src, 4, 3, false, false)
	testing.expect_value(t, w, 4)
	testing.expect_value(t, h, 3)
	testing.expect_value(t, dst[0], 0xFFFFFFFF)

	w, h = apply_filters(&dst, src, 4, 3, false, true)
	testing.expect_value(t, h, 6)
	testing.expect_value(t, dst[0], 0xFFFFFFFF) // bright row
	testing.expect(t, (dst[4] & 0xFF) < 0xFF && (dst[4] & 0xFF) > 0x40) // dimmed gap row
	testing.expect_value(t, dst[8], 0xFFFFFFFF) // next source row

	w, h = apply_filters(&dst, src, 4, 3, true, true)
	testing.expect_value(t, w, 4)
	testing.expect_value(t, h, 6)
}

@(test)
test_dim_pixel :: proc(t: ^testing.T) {
	testing.expect_value(t, dim_pixel(0xFFFFFFFF, 256), 0xFFFFFFFF)
	testing.expect_value(t, dim_pixel(0xFFFFFFFF, 0), 0xFF000000)
	testing.expect_value(t, dim_pixel(0xFF808080, 128), 0xFF404040)
}
