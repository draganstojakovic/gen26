package main

import sdl "vendor:sdl2"
import lr "libretro"

Scale_Mode :: enum {
	Vesa, // crisp nearest-neighbor
	NTSC, // composite colour bleed + scanlines
}

Pacing_Mode :: enum {
	Auto,
	Audio,
	Vsync,
}

Pad_Type :: enum {
	Six_Button,
	Three_Button,
}

Region :: enum {
	Auto,
	USA,
	Japan,
	Europe,
}

// Settings is the effective configuration (global values with per-ROM overrides applied).
Settings :: struct {
	scale_mode:    Scale_Mode,
	scanlines:     bool,
	integer_scale: bool,
	fullscreen:    bool,
	dim:           f32,
	pacing:        Pacing_Mode,
	latency_ms:    int,
	pad:           [2]Pad_Type,
	runahead:      int, // 0..2
	region:        Region,
	ff_speed:      int, // frames per tick while fast-forwarding; 0 = uncapped (capped at 8)
	ff_toggle:     bool, // Tab toggles instead of hold
	checksums:     bool,
	joypad:        bool, // game controllers enabled
	last_dir:      string,
	keys:          [2][KEY_COUNT]sdl.Scancode,
}

KEY_COUNT :: 12

// Order of the keyboard bindings (also the order of the "Define Keys" prompts).
KEY_NAMES := [KEY_COUNT]string{"Up", "Down", "Left", "Right", "A", "B", "C", "X", "Y", "Z", "Start", "Mode"}
KEY_IDS := [KEY_COUNT]u32 {
	lr.JOYPAD_UP, lr.JOYPAD_DOWN, lr.JOYPAD_LEFT, lr.JOYPAD_RIGHT,
	GEN_A, GEN_B, GEN_C, GEN_X, GEN_Y, GEN_Z, lr.JOYPAD_START, lr.JOYPAD_SELECT,
}

default_keys :: proc(player: int) -> [KEY_COUNT]sdl.Scancode {
	if player == 0 {
		return {.UP, .DOWN, .LEFT, .RIGHT, .Z, .X, .C, .A, .S, .D, .RETURN, .RSHIFT}
	}
	return {.I, .K, .J, .L, .N, .M, .COMMA, .T, .Y, .U, .KP_ENTER, .KP_0}
}

settings_default :: proc() -> Settings {
	return Settings {
		scale_mode    = .Vesa,
		integer_scale = true,
		dim           = 0.12,
		pacing        = .Auto,
		latency_ms    = 50,
		pad           = {.Six_Button, .Three_Button},
		ff_speed      = 3,
		checksums     = true,
		joypad        = true,
		keys          = {default_keys(0), default_keys(1)},
	}
}
