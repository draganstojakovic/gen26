package main

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import lr "libretro"

// Core_Option is one libretro core variable ("key": "Description; a|b|c").
// Strings are owned copies; cvalues are persistent NUL-terminated copies because
// GET_VARIABLE hands the core a pointer it may keep.
Core_Option :: struct {
	key:     string,
	ckey:    cstring,
	desc:    string,
	values:  [dynamic]string,
	cvalues: [dynamic]cstring,
	cur:     int,
}

Content_Override :: struct {
	extensions:    string,
	need_fullpath: bool,
}

// Core_Env is everything the environment callback learns from the core.
Core_Env :: struct {
	sys_dir:          cstring,
	save_dir:         cstring,
	pixel_format:     lr.Pixel_Format,
	pixel_format_set: bool,
	geometry:         lr.Game_Geometry,
	timing:           lr.System_Timing,
	av_changed:       bool, // SET_GEOMETRY / SET_SYSTEM_AV_INFO seen during run
	options:          [dynamic]Core_Option,
	options_dirty:    bool,
	input_descs:      [dynamic]lr.Input_Descriptor,
	controller_types: [dynamic][dynamic]lr.Controller_Description, // per port
	overrides:        [dynamic]Content_Override,
	game_ext:         lr.Game_Info_Ext,
	game_ext_valid:   bool,
	av_enable:        c.int, // answer to GET_AUDIO_VIDEO_ENABLE
	shutdown:         bool,
	unhandled:        map[c.uint]int,
	log_level:        lr.Log_Level,

}

env: Core_Env

@(private = "file")
tag_of :: proc(level: lr.Log_Level) -> string {
	#partial switch level {
	case .Debug: return "dbg"
	case .Info:  return "inf"
	case .Warn:  return "wrn"
	case .Error: return "err"
	}
	return "???"
}

core_log :: proc "c" (level: lr.Log_Level, fmt_str: cstring) {
	if level < env.log_level || fmt_str == nil {return}
	context = runtime.default_context()
	msg := strings.trim_right_space(string(fmt_str))
	fmt.eprintfln("[core %s] %s", tag_of(level), msg)
}

// option_parse splits "Description; a|b|c" into description and values.
option_parse :: proc(value: string) -> (desc: string, values: []string) {
	i := strings.index(value, "; ")
	if i < 0 {return value, nil}
	desc = value[:i]
	values = strings.split(value[i + 2:], "|")
	return
}

// options_clear frees every stored option (used on core reload and in tests).
options_clear :: proc() {
	for &o in env.options {
		delete(o.key)
		delete(o.ckey)
		delete(o.desc)
		for v in o.values {delete(v)}
		for v in o.cvalues {delete(v)}
		delete(o.values)
		delete(o.cvalues)
	}
	delete(env.options)
	env.options = nil
}

option_find :: proc(key: string) -> ^Core_Option {
	for &o in env.options {
		if o.key == key {return &o}
	}
	return nil
}

// option_set selects a value by text. Returns false if key or value is unknown.
option_set :: proc(key, value: string) -> bool {
	o := option_find(key)
	if o == nil {return false}
	for v, i in o.values {
		if v == value {
			if o.cur != i {
				o.cur = i
				env.options_dirty = true
			}
			return true
		}
	}
	return false
}

// option_cycle moves to the next/previous value (wraps).
option_cycle :: proc(key: string, dir: int) {
	o := option_find(key)
	if o == nil || len(o.values) == 0 {return}
	o.cur = (o.cur + dir + len(o.values)) % len(o.values)
	env.options_dirty = true
}

option_value :: proc(key: string) -> string {
	o := option_find(key)
	if o == nil || o.cur >= len(o.values) {return ""}
	return o.values[o.cur]
}

set_variables :: proc(vars: [^]lr.Variable) {
	for i := 0; vars[i].key != nil; i += 1 {
		raw := string(vars[i].value) if vars[i].value != nil else ""
		desc, vals := option_parse(raw)
		defer delete(vals)
		o := Core_Option {
			key  = strings.clone(string(vars[i].key)),
			desc = strings.clone(desc),
		}
		o.ckey = strings.clone_to_cstring(o.key)
		for v in vals {
			append(&o.values, strings.clone(v))
			append(&o.cvalues, strings.clone_to_cstring(v))
		}
		append(&env.options, o)
	}
}

@(private = "file")
set_controller_info :: proc(infos: [^]lr.Controller_Info) {
	for i := 0; infos[i].types != nil; i += 1 {
		descs: [dynamic]lr.Controller_Description
		for j in 0 ..< int(infos[i].num_types) {
			d := infos[i].types[j]
			append(&descs, lr.Controller_Description{strings.clone_to_cstring(string(d.desc)), d.id})
		}
		append(&env.controller_types, descs)
	}
}

@(private = "file")
set_input_descriptors :: proc(descs: [^]lr.Input_Descriptor) {
	clear(&env.input_descs)
	for i := 0; descs[i].description != nil; i += 1 {
		d := descs[i]
		d.description = strings.clone_to_cstring(string(d.description))
		append(&env.input_descs, d)
	}
}

environment :: proc "c" (cmd: c.uint, data: rawptr) -> bool {
	context = runtime.default_context()
	switch cmd {
	case lr.ENV_GET_CAN_DUPE:
		(^bool)(data)^ = true
	case lr.ENV_SET_PIXEL_FORMAT:
		f := (^lr.Pixel_Format)(data)^
		#partial switch f {
		case .XRGB1555, .XRGB8888, .RGB565:
			env.pixel_format = f
			env.pixel_format_set = true
		case:
			return false
		}
	case lr.ENV_GET_SYSTEM_DIRECTORY:
		(^cstring)(data)^ = env.sys_dir
	case lr.ENV_GET_SAVE_DIRECTORY:
		(^cstring)(data)^ = env.save_dir
	case lr.ENV_GET_CONTENT_DIRECTORY:
		return false
	case lr.ENV_GET_LOG_INTERFACE:
		(^lr.Log_Callback)(data).log = core_log
	case lr.ENV_SET_VARIABLES:
		if data != nil {set_variables(cast([^]lr.Variable)data)}
	case lr.ENV_GET_VARIABLE:
		v := (^lr.Variable)(data)
		o := option_find(string(v.key))
		if o == nil || o.cur >= len(o.cvalues) {
			v.value = nil
			return false
		}
		v.value = o.cvalues[o.cur]
	case lr.ENV_GET_VARIABLE_UPDATE:
		(^bool)(data)^ = env.options_dirty
		env.options_dirty = false
	case lr.ENV_GET_CORE_OPTIONS_VERSION:
		// The core falls back to SET_VARIABLES (v0) when this returns false.
		return false
	case lr.ENV_SET_CORE_OPTIONS, lr.ENV_SET_CORE_OPTIONS_INTL, lr.ENV_SET_CORE_OPTIONS_V2, lr.ENV_SET_CORE_OPTIONS_V2_INTL:
		return false
	case lr.ENV_SET_CORE_OPTIONS_DISPLAY:
		return true
	case lr.ENV_SET_GEOMETRY:
		env.geometry = (^lr.Game_Geometry)(data)^
		env.av_changed = true
	case lr.ENV_SET_SYSTEM_AV_INFO:
		info := (^lr.System_AV_Info)(data)^
		env.geometry = info.geometry
		env.timing = info.timing
		env.av_changed = true
	case lr.ENV_SET_INPUT_DESCRIPTORS:
		set_input_descriptors(cast([^]lr.Input_Descriptor)data)
	case lr.ENV_SET_CONTROLLER_INFO:
		set_controller_info(cast([^]lr.Controller_Info)data)
	case lr.ENV_GET_INPUT_BITMASKS:
		return true
	case lr.ENV_SET_CONTENT_INFO_OVERRIDE:
		ov := cast([^]lr.Content_Info_Override)data
		for i := 0; ov[i].extensions != nil; i += 1 {
			append(&env.overrides, Content_Override{strings.clone(string(ov[i].extensions)), ov[i].need_fullpath})
		}
		return true
	case lr.ENV_GET_GAME_INFO_EXT:
		if !env.game_ext_valid {return false}
		(^^lr.Game_Info_Ext)(data)^ = &env.game_ext
	case lr.ENV_GET_AUDIO_VIDEO_ENABLE:
		(^c.int)(data)^ = env.av_enable
	case lr.ENV_GET_VFS_INTERFACE, lr.ENV_GET_LED_INTERFACE, lr.ENV_SET_AUDIO_BUFFER_STATUS_CB, lr.ENV_SET_MEMORY_MAPS,
	     lr.ENV_GET_LANGUAGE, lr.ENV_SET_KEYBOARD_CALLBACK, lr.ENV_GET_RUMBLE_INTERFACE, lr.ENV_GET_PERF_INTERFACE,
	     lr.ENV_GET_LIBRETRO_PATH, lr.ENV_GET_MESSAGE_INTERFACE_VERSION, lr.ENV_GET_INPUT_DEVICE_CAPABILITIES:
		return false // known and intentionally unsupported
	case lr.ENV_SET_PERFORMANCE_LEVEL, lr.ENV_SET_SERIALIZATION_QUIRKS, lr.ENV_SET_MINIMUM_AUDIO_LATENCY,
	     lr.ENV_SET_DISK_CONTROL_INTERFACE, lr.ENV_SET_DISK_CONTROL_EXT_INTERFACE, lr.ENV_SET_ROTATION,
	     lr.ENV_SET_SUPPORT_NO_GAME:
		return true // accepted and ignored
	case lr.ENV_SET_MESSAGE:
		// struct retro_message { const char *msg; unsigned frames; }
		m := (^struct {msg: cstring, frames: c.uint})(data)
		if m.msg != nil {fmt.eprintfln("[core msg] %s", m.msg)}
	case lr.ENV_SHUTDOWN:
		env.shutdown = true
	case:
		// Unknown or unsupported: report false per libretro convention.
		env.unhandled[cmd] += 1
		return false
	}
	return true
}

// ensure_dir creates a directory (and ignores "already exists").
ensure_dir :: proc(path: string) -> bool {
	if os.is_dir(path) {return true}
	return os.make_directory(path) == nil
}

// options_reset_defaults selects the first value of every option (the core lists its default
// first), so one ROM's per-game overrides never leak into the next.
options_reset_defaults :: proc() {
	for &o in env.options {
		if o.cur != 0 {env.options_dirty = true}
		o.cur = 0
	}
}
