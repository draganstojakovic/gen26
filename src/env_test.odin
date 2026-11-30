package main

import "core:testing"
import lr "libretro"

@(private = "file")
reset_env :: proc() {
	options_clear()
	delete(env.overrides)
	env.overrides = nil
	env.options_dirty = false
}

@(test)
test_option_parse :: proc(t: ^testing.T) {
	desc, vals := option_parse("System Region; auto|ntsc-u|pal|ntsc-j")
	defer delete(vals)
	testing.expect_value(t, desc, "System Region")
	testing.expect_value(t, len(vals), 4)
	testing.expect_value(t, vals[0], "auto")
	testing.expect_value(t, vals[3], "ntsc-j")

	d2, v2 := option_parse("no values here")
	testing.expect_value(t, d2, "no values here")
	testing.expect(t, v2 == nil)
}

@(test)
test_variables_roundtrip :: proc(t: ^testing.T) {
	reset_env()
	defer reset_env()
	vars := [?]lr.Variable{{"k_hw", "Hardware; auto|a|b"}, {"k_f", "Filter; off|on"}, {}}
	set_variables(raw_data(vars[:]))
	testing.expect_value(t, len(env.options), 2)
	testing.expect_value(t, option_value("k_hw"), "auto") // first value is the default

	var := lr.Variable{key = "k_f"}
	testing.expect(t, environment(lr.ENV_GET_VARIABLE, &var))
	testing.expect_value(t, string(var.value), "off")

	testing.expect(t, option_set("k_f", "on"))
	testing.expect(t, !option_set("k_f", "bogus"))
	testing.expect(t, !option_set("missing", "x"))
	testing.expect_value(t, option_value("k_f"), "on")

	update: bool
	environment(lr.ENV_GET_VARIABLE_UPDATE, &update)
	testing.expect(t, update)
	environment(lr.ENV_GET_VARIABLE_UPDATE, &update)
	testing.expect(t, !update) // cleared after read

	option_cycle("k_hw", -1) // wraps to last
	testing.expect_value(t, option_value("k_hw"), "b")
	option_cycle("k_hw", 1)
	testing.expect_value(t, option_value("k_hw"), "auto")

	unknown := lr.Variable{key = "nope"}
	testing.expect(t, !environment(lr.ENV_GET_VARIABLE, &unknown))
	testing.expect(t, unknown.value == nil)
}

@(test)
test_env_basics :: proc(t: ^testing.T) {
	// Options v1/v2 must be refused so the core falls back to SET_VARIABLES.
	ver: u32
	testing.expect(t, !environment(lr.ENV_GET_CORE_OPTIONS_VERSION, &ver))
	testing.expect(t, !environment(lr.ENV_SET_CORE_OPTIONS_V2, nil))

	bad := lr.Pixel_Format(7)
	testing.expect(t, !environment(lr.ENV_SET_PIXEL_FORMAT, &bad))
	good := lr.Pixel_Format.RGB565
	testing.expect(t, environment(lr.ENV_SET_PIXEL_FORMAT, &good))
	testing.expect_value(t, env.pixel_format, lr.Pixel_Format.RGB565)

	geo := lr.Game_Geometry{base_width = 320, base_height = 448}
	testing.expect(t, environment(lr.ENV_SET_GEOMETRY, &geo))
	testing.expect_value(t, env.geometry.base_height, 448)
	testing.expect(t, env.av_changed)
	env.av_changed = false

	testing.expect(t, !environment(0xDEAD, nil)) // unknown commands report false
}

@(test)
test_content_override :: proc(t: ^testing.T) {
	reset_env()
	defer reset_env()
	info := lr.System_Info{need_fullpath = true}
	testing.expect(t, content_needs_fullpath(info, "smd"))
	append(&env.overrides, Content_Override{"mdx|md|bin|smd|gen", false})
	testing.expect(t, !content_needs_fullpath(info, "smd"))
	testing.expect(t, !content_needs_fullpath(info, "BIN"))
	testing.expect(t, content_needs_fullpath(info, "cue")) // not overridden
}

@(test)
test_device_ids :: proc(t: ^testing.T) {
	// Values taken from the core's controller list (0x101 / 0x201).
	testing.expect_value(t, lr.DEVICE_MDPAD_3B, 0x101)
	testing.expect_value(t, lr.DEVICE_MDPAD_6B, 0x201)
	testing.expect_value(t, lr.device_subclass(lr.DEVICE_JOYPAD, 1), 0x201)
}
