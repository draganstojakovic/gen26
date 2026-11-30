package libretro

import "core:c"
import "core:dynlib"
import "core:fmt"

// Core holds the dynamically loaded libretro entry points.
// Field names map to symbols as "retro_" + name.
Core :: struct {
	__handle: dynlib.Library,

	api_version:                  proc "c" () -> c.uint,
	init:                         proc "c" (),
	deinit:                       proc "c" (),
	get_system_info:              proc "c" (info: ^System_Info),
	get_system_av_info:           proc "c" (info: ^System_AV_Info),
	set_controller_port_device:   proc "c" (port, device: c.uint),
	reset:                        proc "c" (),
	run:                          proc "c" (),
	serialize_size:               proc "c" () -> c.size_t,
	serialize:                    proc "c" (data: rawptr, size: c.size_t) -> bool,
	unserialize:                  proc "c" (data: rawptr, size: c.size_t) -> bool,
	cheat_reset:                  proc "c" (),
	cheat_set:                    proc "c" (index: c.uint, enabled: bool, code: cstring),
	load_game:                    proc "c" (game: ^Game_Info) -> bool,
	unload_game:                  proc "c" (),
	get_region:                   proc "c" () -> c.uint,
	get_memory_data:              proc "c" (id: c.uint) -> rawptr,
	get_memory_size:              proc "c" (id: c.uint) -> c.size_t,

	set_environment:              proc "c" (cb: Environment_Cb),
	set_video_refresh:            proc "c" (cb: Video_Refresh_Cb),
	set_audio_sample:             proc "c" (cb: Audio_Sample_Cb),
	set_audio_sample_batch:       proc "c" (cb: Audio_Sample_Batch_Cb),
	set_input_poll:               proc "c" (cb: Input_Poll_Cb),
	set_input_state:              proc "c" (cb: Input_State_Cb),

	loaded: bool, // retro_init was called
}

Load_Error :: enum {
	None,
	Library_Not_Found,
	Missing_Symbols,
	Bad_API_Version,
}

// load opens the shared library and resolves every symbol.
// Callbacks must be registered by the caller before core_init.
load :: proc(core: ^Core, path: string) -> (err: Load_Error, detail: string) {
	count, ok := dynlib.initialize_symbols(core, path, "retro_", "__handle")
	if count < 0 {
		return .Library_Not_Found, dynlib.last_error()
	}
	_ = ok
	required := []struct {
		name: string,
		ok:   bool,
	}{
		{"api_version", core.api_version != nil},
		{"init", core.init != nil},
		{"deinit", core.deinit != nil},
		{"get_system_info", core.get_system_info != nil},
		{"get_system_av_info", core.get_system_av_info != nil},
		{"run", core.run != nil},
		{"reset", core.reset != nil},
		{"load_game", core.load_game != nil},
		{"unload_game", core.unload_game != nil},
		{"serialize_size", core.serialize_size != nil},
		{"serialize", core.serialize != nil},
		{"unserialize", core.unserialize != nil},
		{"get_memory_data", core.get_memory_data != nil},
		{"get_memory_size", core.get_memory_size != nil},
		{"set_environment", core.set_environment != nil},
		{"set_video_refresh", core.set_video_refresh != nil},
		{"set_audio_sample_batch", core.set_audio_sample_batch != nil},
		{"set_input_poll", core.set_input_poll != nil},
		{"set_input_state", core.set_input_state != nil},
	}
	for r in required {
		if !r.ok {
			unload(core)
			return .Missing_Symbols, fmt.tprintf("retro_%s", r.name)
		}
	}
	if v := core.api_version(); v != API_VERSION {
		unload(core)
		return .Bad_API_Version, fmt.tprintf("core API %d, frontend %d", v, API_VERSION)
	}
	return .None, ""
}

core_init :: proc(core: ^Core) {
	core.init()
	core.loaded = true
}

unload :: proc(core: ^Core) {
	if core.loaded {
		core.deinit()
		core.loaded = false
	}
	if core.__handle != nil {
		dynlib.unload_library(core.__handle)
		core.__handle = nil
	}
}
