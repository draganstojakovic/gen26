package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl2"

DEFAULT_INI :: #load("../gen26.ini", string)

Config :: struct {
	path:     string,
	ini:      Ini,
	rom_crc:  u32,
	rom_sec:  string, // "rom:XXXXXXXX" or ""
	scope_rom: bool, // writes go to the per-ROM section
}

config: Config

// Keys that may be overridden per ROM.
ROM_KEYS := [?]string{"scale_mode", "scanlines", "pacing", "pad_p1", "pad_p2", "runahead", "region"}

// ---- value parsing / formatting ---------------------------------------------------------

parse_bool :: proc(v: string, def: bool) -> bool {
	switch strings.to_lower(v, context.temp_allocator) {
	case "on", "true", "yes", "1": return true
	case "off", "false", "no", "0": return false
	}
	return def
}

bool_str :: proc(b: bool) -> string {return "on" if b else "off"}

pad_str :: proc(p: Pad_Type) -> string {return "6button" if p == .Six_Button else "3button"}

parse_pad :: proc(v: string, def: Pad_Type) -> Pad_Type {
	switch strings.to_lower(v, context.temp_allocator) {
	case "6button", "6": return .Six_Button
	case "3button", "3": return .Three_Button
	}
	return def
}

region_str :: proc(r: Region) -> string {
	switch r {
	case .Auto: return "auto"
	case .USA: return "usa"
	case .Japan: return "japan"
	case .Europe: return "europe"
	}
	return "auto"
}

parse_region :: proc(v: string, def: Region) -> Region {
	switch strings.to_lower(v, context.temp_allocator) {
	case "auto": return .Auto
	case "usa", "us", "america": return .USA
	case "japan", "jp": return .Japan
	case "europe", "eu", "pal": return .Europe
	}
	return def
}

pacing_str :: proc(p: Pacing_Mode) -> string {
	switch p {
	case .Auto: return "auto"
	case .Audio: return "audio"
	case .Vsync: return "vsync"
	}
	return "auto"
}

parse_pacing :: proc(v: string, def: Pacing_Mode) -> Pacing_Mode {
	switch strings.to_lower(v, context.temp_allocator) {
	case "auto": return .Auto
	case "audio": return .Audio
	case "vsync", "on": return .Vsync
	}
	return def
}

scale_str :: proc(m: Scale_Mode) -> string {return "vesa" if m == .Vesa else "ntsc"}

parse_scale :: proc(v: string, def: Scale_Mode) -> Scale_Mode {
	switch strings.to_lower(v, context.temp_allocator) {
	case "vesa", "sharp": return .Vesa
	case "ntsc", "composite": return .NTSC
	}
	return def
}

parse_int_in :: proc(v: string, def, lo, hi: int) -> int {
	n, ok := strconv.parse_int(v)
	if !ok {return def}
	return clamp(n, lo, hi)
}

keys_to_str :: proc(keys: [KEY_COUNT]sdl.Scancode) -> string {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for k, i in keys {
		if i > 0 {strings.write_byte(&b, ',')}
		strings.write_int(&b, int(k))
	}
	return strings.to_string(b)
}

parse_keys :: proc(v: string, def: [KEY_COUNT]sdl.Scancode) -> (out: [KEY_COUNT]sdl.Scancode) {
	out = def
	parts := strings.split(v, ",", context.temp_allocator)
	if len(parts) != KEY_COUNT {return}
	tmp: [KEY_COUNT]sdl.Scancode
	for p, i in parts {
		n, ok := strconv.parse_int(strings.trim_space(p))
		if !ok || n <= 0 || n >= int(sdl.NUM_SCANCODES) {return}
		tmp[i] = sdl.Scancode(n)
	}
	return tmp
}

// ---- settings <-> ini --------------------------------------------------------------------

// settings_apply reads keys from section names (all four equal for a per-ROM section).
settings_apply :: proc(s: ^Settings, ini: ^Ini, video, audio, input, system: string, global: bool) {
	if v, ok := ini_get(ini, video, "scale_mode"); ok {s.scale_mode = parse_scale(v, s.scale_mode)}
	if v, ok := ini_get(ini, video, "scanlines"); ok {s.scanlines = parse_bool(v, s.scanlines)}
	if v, ok := ini_get(ini, audio, "pacing"); ok {s.pacing = parse_pacing(v, s.pacing)}
	if v, ok := ini_get(ini, input, "pad_p1"); ok {s.pad[0] = parse_pad(v, s.pad[0])}
	if v, ok := ini_get(ini, input, "pad_p2"); ok {s.pad[1] = parse_pad(v, s.pad[1])}
	if v, ok := ini_get(ini, input, "runahead"); ok {s.runahead = parse_int_in(v, s.runahead, 0, 2)}
	if v, ok := ini_get(ini, system, "region"); ok {s.region = parse_region(v, s.region)}
	if !global {return}
	if v, ok := ini_get(ini, video, "integer_scale"); ok {s.integer_scale = parse_bool(v, s.integer_scale)}
	if v, ok := ini_get(ini, video, "fullscreen"); ok {s.fullscreen = parse_bool(v, s.fullscreen)}
	if v, ok := ini_get(ini, video, "dim"); ok {
		if f, fok := strconv.parse_f32(v); fok {s.dim = clamp(f, 0, 1)}
	}
	if v, ok := ini_get(ini, audio, "latency_ms"); ok {s.latency_ms = parse_int_in(v, s.latency_ms, 20, 250)}
	if v, ok := ini_get(ini, input, "joypad"); ok {s.joypad = parse_bool(v, s.joypad)}
	if v, ok := ini_get(ini, input, "ff_speed"); ok {s.ff_speed = parse_int_in(v, s.ff_speed, 0, 8)}
	if v, ok := ini_get(ini, input, "ff_toggle"); ok {s.ff_toggle = parse_bool(v, s.ff_toggle)}
	if v, ok := ini_get(ini, input, "p1_keys"); ok {s.keys[0] = parse_keys(v, s.keys[0])}
	if v, ok := ini_get(ini, input, "p2_keys"); ok {s.keys[1] = parse_keys(v, s.keys[1])}
	if v, ok := ini_get(ini, system, "checksums"); ok {s.checksums = parse_bool(v, s.checksums)}
	if v, ok := ini_get(ini, "paths", "last_dir"); ok {
		delete(s.last_dir)
		s.last_dir = strings.clone(v)
	}
}

rom_section_name :: proc(crc: u32) -> string {
	return fmt.aprintf("rom:%08X", crc)
}

// settings_resolve builds effective settings: defaults < global < per-ROM section.
settings_resolve :: proc(ini: ^Ini, rom_sec: string) -> Settings {
	s := settings_default()
	settings_apply(&s, ini, "video", "audio", "input", "system", true)
	if rom_sec != "" {
		if _, _, found := ini_range(ini, rom_sec); found {
			settings_apply(&s, ini, rom_sec, rom_sec, rom_sec, rom_sec, false)
		}
	}
	return s
}

// ---- file handling ----------------------------------------------------------------------------

config_locate :: proc() -> string {
	d := config_dir()
	os.make_directory_all(d)
	return strings.clone(join(d, "gen26.ini"))
}

config_load :: proc() {
	config.path = config_locate()
	text := DEFAULT_INI
	loaded: []byte
	if data, err := os.read_entire_file(config.path, context.allocator); err == nil {
		loaded = data
		text = string(data)
	} else if !os.exists(config.path) { 	// first run: start from the commented default file
		def := DEFAULT_INI
		write_atomic(config.path, transmute([]byte)def)
	}
	config.ini = ini_parse(text)
	delete(loaded)
}

config_save :: proc() {
	if config.path == "" {return}
	text := ini_text(&config.ini)
	if !write_atomic(config.path, transmute([]byte)strings.concatenate({text, "\n"}, context.temp_allocator)) {
		fmt.eprintfln("cannot write %s", config.path)
	}
}

// config_set_rom selects (or clears) the per-ROM section for a loaded game.
config_set_rom :: proc(crc: u32, loaded: bool) {
	delete(config.rom_sec)
	config.rom_sec = ""
	config.rom_crc = crc
	if loaded {config.rom_sec = rom_section_name(crc)}
}

@(private = "file")
is_rom_key :: proc(key: string) -> bool {
	for k in ROM_KEYS {
		if k == key {return true }
	}
	return false
}

// config_put stores a setting. With per-ROM scope active (and the key overridable) it goes to
// the ROM's section, otherwise to the global one.
config_put :: proc(section, key, value: string) {
	if config.scope_rom && config.rom_sec != "" && is_rom_key(key) {
		ini_set(&config.ini, config.rom_sec, key, value)
	} else {
		ini_set(&config.ini, section, key, value)
	}
	config_save()
}

config_put_core :: proc(option, value: string) {
	if config.scope_rom && config.rom_sec != "" {
		ini_set(&config.ini, config.rom_sec, strings.concatenate({"core.", option}, context.temp_allocator), value)
	} else {
		ini_set(&config.ini, "core", option, value)
	}
	config_save()
}

// config_apply_core_options pushes saved core options ([core] then the ROM's core.* keys) to the
// live option store. Call after the core has registered its variables.
config_apply_core_options :: proc() {
	for k in ini_keys(&config.ini, "core") {
		if k == "dir" {continue}
		if v, ok := ini_get(&config.ini, "core", k); ok {option_set(k, v)}
	}
	if config.rom_sec != "" {
		for k in ini_keys(&config.ini, config.rom_sec) {
			if strings.has_prefix(k, "core.") {
				if v, ok := ini_get(&config.ini, config.rom_sec, k); ok {option_set(k[5:], v)}
			}
		}
	}
}

// save_all_global writes every global setting (used after key definition etc.).
config_put_keys :: proc(player: int, keys: [KEY_COUNT]sdl.Scancode) {
	ini_set(&config.ini, "input", "p1_keys" if player == 0 else "p2_keys", keys_to_str(keys))
	config_save()
}
