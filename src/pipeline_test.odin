package main

import "core:fmt"
import "core:os"
import "core:testing"
import lr "libretro"

@(test)
test_drc_ratio :: proc(t: ^testing.T) {
	target := 8820
	testing.expect_value(t, drc_ratio(target, target), 1.0)
	testing.expect(t, drc_ratio(0, target) > 1) // queue empty -> produce more
	testing.expect(t, drc_ratio(target * 2, target) < 1) // queue overfull -> produce less
	testing.expect(t, drc_ratio(0, target) <= 1 + DRC_MAX_ADJUST + 1e-9)
	testing.expect(t, drc_ratio(target * 10, target) >= 1 - DRC_MAX_ADJUST - 1e-9)
	testing.expect_value(t, drc_ratio(5, 0), 1.0)
}

@(test)
test_resample_length_and_continuity :: proc(t: ^testing.T) {
	in_ := make([]i16, 735 * 2)
	defer delete(in_)
	for i in 0 ..< 735 {in_[i * 2], in_[i * 2 + 1] = i16(i * 10), i16(-i * 10)}

	r1: Resampler
	out: [dynamic]i16
	defer delete(out)
	resample(&r1, in_, 1.0, &out)
	testing.expect_value(t, len(out), len(in_)) // identity length

	// Over many frames the output count tracks input * ratio.
	r2: Resampler
	total_in, total_out := 0, 0
	for _ in 0 ..< 200 {
		clear(&out)
		resample(&r2, in_, 1.005, &out)
		total_in += 735
		total_out += len(out) / 2
	}
	expected := f64(total_in) * 1.005
	testing.expect(t, abs(f64(total_out) - expected) < 2, "output length tracks ratio")

	clear(&out)
	r3: Resampler
	resample(&r3, in_, 0.995, &out)
	testing.expect(t, len(out) / 2 < 735) // fewer samples when ratio < 1
}

@(test)
test_compute_dest :: proc(t: ^testing.T) {
	// 4:3 source in a 4:3 window fills it.
	r := compute_dest(960, 720, 320, 240, 4.0 / 3.0, false)
	testing.expect_value(t, r.w, 960)
	testing.expect_value(t, r.h, 720)

	// Wider window letterboxes horizontally and centers.
	r = compute_dest(1920, 1080, 320, 224, 1.4286, false)
	testing.expect_value(t, r.h, 1080)
	testing.expect_value(t, r.x, (1920 - r.w) / 2)

	// Integer scale: 1080/224 = 4x lines.
	r = compute_dest(1920, 1080, 320, 224, 1.4286, true)
	testing.expect_value(t, r.h, 896)
	testing.expect_value(t, r.y, (1080 - 896) / 2)

	// Window smaller than 1x falls back to fit instead of 0.
	r = compute_dest(160, 100, 320, 224, 1.4286, true)
	testing.expect(t, r.w > 0 && r.h > 0 && r.w <= 160 && r.h <= 100)

	// Aspect 0 uses the source ratio.
	r = compute_dest(640, 448, 320, 224, 0, false)
	testing.expect_value(t, r.w, 640)
	r = compute_dest(0, 0, 320, 224, 1, false)
	testing.expect_value(t, r.w, 0)
}

@(test)
test_convert_frame :: proc(t: ^testing.T) {
	// 2x2 RGB565 with row padding (pitch 8 bytes).
	src := [8]u16{0xF800, 0x07E0, 0xAAAA, 0xAAAA, 0x001F, 0xFFFF, 0xAAAA, 0xAAAA}
	dst: [4]u32
	convert_frame(dst[:], &src, 2, 2, 8, .RGB565)
	testing.expect_value(t, dst[0], 0xFFFF0000) // red
	testing.expect_value(t, dst[1], 0xFF00FF00) // green
	testing.expect_value(t, dst[2], 0xFF0000FF) // blue
	testing.expect_value(t, dst[3], 0xFFFFFFFF) // white

	px := [2]u32{0x00123456, 0x00FFFFFF}
	d2: [2]u32
	convert_frame(d2[:], &px, 2, 1, 8, .XRGB8888)
	testing.expect_value(t, d2[0], 0xFF123456)

	p15 := [1]u16{0x7C00}
	d3: [1]u32
	convert_frame(d3[:], &p15, 1, 1, 2, .XRGB1555)
	testing.expect_value(t, d3[0], 0xFFFF0000)
}

@(test)
test_state_codec_and_paths :: proc(t: ^testing.T) {
	payload := []byte{1, 2, 3, 4, 5}
	enc := state_encode(payload)
	defer delete(enc)
	got, ok := state_decode(enc)
	testing.expect(t, ok)
	testing.expect_value(t, len(got), 5)
	testing.expect_value(t, got[4], 5)

	bad := make([]byte, len(enc))
	defer delete(bad)
	copy(bad, enc)
	bad[0] = 0
	_, ok = state_decode(bad)
	testing.expect(t, !ok) // wrong magic
	_, ok = state_decode(enc[:len(enc) - 1])
	testing.expect(t, !ok) // truncated
	_, ok = state_decode(nil)
	testing.expect(t, !ok)

	testing.expect_value(t, state_path("saves", "Sonic", 3), "saves/Sonic.gs3")
	testing.expect_value(t, state_path("saves", "Sonic", 99), "saves/Sonic.gs9") // clamped
	testing.expect_value(t, sram_path("saves", "Sonic"), "saves/Sonic.srm")
}

@(test)
test_trim_and_sram_flush :: proc(t: ^testing.T) {
	buf := make([]byte, 64)
	defer delete(buf)
	for &b in buf {b = 0xFF}
	testing.expect_value(t, len(trim_ff(buf)), 0)
	buf[9] = 1
	testing.expect_value(t, len(trim_ff(buf)), 10)

	dir, derr := os.make_directory_temp("", "gen26test*", context.allocator)
	testing.expect(t, derr == nil)
	defer {os.remove_all(dir); delete(dir)}
	path := state_path(dir, "rom", 0)
	testing.expect(t, write_atomic(path, []byte{9, 8, 7}))
	data, rerr := os.read_entire_file(path, context.allocator)
	defer delete(data)
	testing.expect(t, rerr == nil)
	testing.expect_value(t, len(data), 3)
	testing.expect(t, !os.exists(fmt.tprintf("%s.tmp", path))) // temp renamed away

	s: Sram
	defer delete(s.shadow)
	srm := sram_path(dir, "rom")
	sram_load(&s, buf, srm) // no file yet
	testing.expect(t, !sram_flush(&s, buf, srm)) // unchanged
	buf[3] = 0x42
	testing.expect(t, sram_flush(&s, buf, srm)) // changed
	testing.expect(t, !sram_flush(&s, buf, srm)) // nothing new
	for i in 0 ..< 10 {buf[i] = 0xFF}
	sram_load(&s, buf, srm)
	testing.expect_value(t, buf[3], 0x42)
}

@(test)
test_choose_pacing :: proc(t: ^testing.T) {
	testing.expect(t, choose_pacing(.Auto, 60.0, 59.9227)) // NTSC on 60 Hz
	testing.expect(t, !choose_pacing(.Auto, 60.0, 49.7015)) // PAL on 60 Hz -> audio clock
	testing.expect(t, !choose_pacing(.Auto, 144.0, 59.9227))
	testing.expect(t, !choose_pacing(.Auto, 0, 59.9227)) // unknown refresh
	testing.expect(t, choose_pacing(.Vsync, 144, 60))
	testing.expect(t, !choose_pacing(.Audio, 60, 60))
}

@(test)
test_input_masks :: proc(t: ^testing.T) {
	state: [512]u8
	state[sdl_scancode_z] = 1
	state[sdl_scancode_return] = 1
	m := keys_mask(default_keys(0), raw_data(state[:]), false, false)
	testing.expect(t, m & (1 << GEN_A) != 0)
	testing.expect(t, m & (1 << lr.JOYPAD_START) != 0)
	// Alt+Enter must not reach the game as Start.
	m = keys_mask(default_keys(0), raw_data(state[:]), true, false)
	testing.expect(t, m & (1 << lr.JOYPAD_START) == 0)
	m = keys_mask(default_keys(0), raw_data(state[:]), false, true)
	testing.expect(t, m & (1 << lr.JOYPAD_START) == 0)

	in_: Input
	in_.pads[0] = m | (1 << lr.JOYPAD_UP)
	testing.expect_value(t, input_state(&in_, 0, lr.DEVICE_MDPAD_6B, lr.JOYPAD_UP), 1)
	testing.expect_value(t, input_state(&in_, 0, lr.DEVICE_JOYPAD, lr.JOYPAD_DOWN), 0)
	testing.expect_value(t, input_state(&in_, 0, lr.DEVICE_JOYPAD, lr.JOYPAD_MASK), i16(in_.pads[0]))
	testing.expect_value(t, input_state(&in_, 2, lr.DEVICE_JOYPAD, lr.JOYPAD_UP), 0) // bad port
	testing.expect_value(t, input_state(&in_, 0, lr.DEVICE_MOUSE, 0), 0)
}
