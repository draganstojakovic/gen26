package main

import "core:testing"

SAMPLE :: `; header comment
[video]
scale_mode = ntsc        ; vesa | ntsc
scanlines = ON

[input]
pad_p1 = 3button

[rom:DEADBEEF]
pad_p1 = 6button
core.genesis_plus_gx_ym2612 = nuked (ym2612)
`

@(test)
test_ini_get_set :: proc(t: ^testing.T) {
	ini := ini_parse(SAMPLE)
	defer ini_destroy(&ini)

	v, ok := ini_get(&ini, "video", "scale_mode")
	testing.expect(t, ok)
	testing.expect_value(t, v, "ntsc") // inline comment stripped
	v, ok = ini_get(&ini, "VIDEO", "SCANLINES") // case-insensitive
	testing.expect_value(t, v, "ON")
	_, ok = ini_get(&ini, "video", "missing")
	testing.expect(t, !ok)
	_, ok = ini_get(&ini, "nosection", "x")
	testing.expect(t, !ok)

	// Replace keeps the inline comment.
	ini_set(&ini, "video", "scale_mode", "vesa")
	text := ini_text(&ini)
	testing.expect(t, contains(text, "scale_mode = vesa        ; vesa | ntsc"))

	// New key lands inside the section, new section appended.
	ini_set(&ini, "video", "dim", "0.5")
	v, ok = ini_get(&ini, "video", "dim")
	testing.expect_value(t, v, "0.5")
	ini_set(&ini, "audio", "latency_ms", "80")
	v, _ = ini_get(&ini, "audio", "latency_ms")
	testing.expect_value(t, v, "80")
	// Other sections untouched.
	v, _ = ini_get(&ini, "input", "pad_p1")
	testing.expect_value(t, v, "3button")
	// Round trip through text.
	ini2 := ini_parse(ini_text(&ini))
	defer ini_destroy(&ini2)
	v, _ = ini_get(&ini2, "audio", "latency_ms")
	testing.expect_value(t, v, "80")
	testing.expect(t, contains(ini_text(&ini2), "; header comment"))
}

@(private = "file")
contains :: proc(s, sub: string) -> bool {
	for i in 0 ..= len(s) - len(sub) {
		if s[i:i + len(sub)] == sub {return true}
	}
	return false
}

@(test)
test_settings_override_precedence :: proc(t: ^testing.T) {
	ini := ini_parse(SAMPLE)
	defer ini_destroy(&ini)

	g := settings_resolve(&ini, "")
	testing.expect_value(t, g.scale_mode, Scale_Mode.NTSC)
	testing.expect(t, g.scanlines)
	testing.expect_value(t, g.pad[0], Pad_Type.Three_Button)
	testing.expect_value(t, g.pad[1], Pad_Type.Three_Button) // default

	r := settings_resolve(&ini, "rom:DEADBEEF")
	testing.expect_value(t, r.pad[0], Pad_Type.Six_Button) // ROM override wins
	testing.expect_value(t, r.scale_mode, Scale_Mode.NTSC) // inherited from global

	none := settings_resolve(&ini, "rom:00000000") // no such section -> global
	testing.expect_value(t, none.pad[0], Pad_Type.Three_Button)
}

@(test)
test_value_parsers :: proc(t: ^testing.T) {
	testing.expect(t, parse_bool("On", false))
	testing.expect(t, !parse_bool("no", true))
	testing.expect(t, parse_bool("junk", true))
	testing.expect_value(t, parse_region("EU", .Auto), Region.Europe)
	testing.expect_value(t, parse_region("???", .Japan), Region.Japan)
	testing.expect_value(t, parse_pacing("vsync", .Auto), Pacing_Mode.Vsync)
	testing.expect_value(t, parse_int_in("99", 0, 0, 2), 2) // clamped
	testing.expect_value(t, parse_int_in("x", 7, 0, 9), 7)

	keys := default_keys(0)
	back := parse_keys(keys_to_str(keys), default_keys(1))
	testing.expect_value(t, back, keys)
	bad := parse_keys("1,2,3", default_keys(1)) // wrong count -> default
	testing.expect_value(t, bad, default_keys(1))
}

@(test)
test_rom_section_name :: proc(t: ^testing.T) {
	s := rom_section_name(0xABCD)
	defer delete(s)
	testing.expect_value(t, s, "rom:0000ABCD")
}

@(test)
test_default_ini_parses :: proc(t: ^testing.T) {
	ini := ini_parse(DEFAULT_INI)
	defer ini_destroy(&ini)
	s := settings_resolve(&ini, "")
	d := settings_default()
	testing.expect_value(t, s.scale_mode, d.scale_mode)
	testing.expect_value(t, s.latency_ms, d.latency_ms)
	testing.expect_value(t, s.integer_scale, d.integer_scale)
	testing.expect_value(t, s.pad[0], Pad_Type.Six_Button)
	delete(s.last_dir)
}
