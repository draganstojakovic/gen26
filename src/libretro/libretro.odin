// libretro C ABI bindings (subset needed by a Genesis frontend).
// Transcribed from libretro.h; constants are plain integers so they can be used in switches.
package libretro

import "core:c"

API_VERSION :: 1

// Environment command ids.
ENV_EXPERIMENTAL :: 0x10000
ENV_PRIVATE      :: 0x20000

ENV_SET_ROTATION                   :: 1
ENV_GET_CAN_DUPE                   :: 3
ENV_SET_MESSAGE                    :: 6
ENV_SHUTDOWN                       :: 7
ENV_SET_PERFORMANCE_LEVEL          :: 8
ENV_GET_SYSTEM_DIRECTORY           :: 9
ENV_SET_PIXEL_FORMAT               :: 10
ENV_SET_INPUT_DESCRIPTORS          :: 11
ENV_SET_KEYBOARD_CALLBACK          :: 12
ENV_SET_DISK_CONTROL_INTERFACE     :: 13
ENV_GET_VARIABLE                   :: 15
ENV_SET_VARIABLES                  :: 16
ENV_GET_VARIABLE_UPDATE            :: 17
ENV_SET_SUPPORT_NO_GAME            :: 18
ENV_GET_LIBRETRO_PATH              :: 19
ENV_GET_RUMBLE_INTERFACE           :: 23
ENV_GET_INPUT_DEVICE_CAPABILITIES  :: 24
ENV_GET_LOG_INTERFACE              :: 27
ENV_GET_PERF_INTERFACE             :: 28
ENV_GET_CONTENT_DIRECTORY          :: 30
ENV_GET_SAVE_DIRECTORY             :: 31
ENV_SET_SYSTEM_AV_INFO             :: 32
ENV_SET_CONTROLLER_INFO            :: 35
ENV_SET_MEMORY_MAPS                :: 36 | ENV_EXPERIMENTAL
ENV_SET_GEOMETRY                   :: 37
ENV_GET_LANGUAGE                   :: 39
ENV_SET_SERIALIZATION_QUIRKS       :: 44
ENV_GET_VFS_INTERFACE              :: 45 | ENV_EXPERIMENTAL
ENV_GET_LED_INTERFACE              :: 46 | ENV_EXPERIMENTAL
ENV_GET_AUDIO_VIDEO_ENABLE         :: 47 | ENV_EXPERIMENTAL
ENV_GET_INPUT_BITMASKS             :: 51 | ENV_EXPERIMENTAL
ENV_GET_CORE_OPTIONS_VERSION       :: 52
ENV_SET_CORE_OPTIONS               :: 53
ENV_SET_CORE_OPTIONS_INTL          :: 54
ENV_SET_CORE_OPTIONS_DISPLAY       :: 55
ENV_SET_DISK_CONTROL_EXT_INTERFACE :: 58
ENV_GET_MESSAGE_INTERFACE_VERSION  :: 59
ENV_SET_AUDIO_BUFFER_STATUS_CB     :: 62
ENV_SET_MINIMUM_AUDIO_LATENCY      :: 63
ENV_SET_CONTENT_INFO_OVERRIDE      :: 65
ENV_GET_GAME_INFO_EXT              :: 66
ENV_SET_CORE_OPTIONS_V2            :: 67
ENV_SET_CORE_OPTIONS_V2_INTL       :: 68

// GET_AUDIO_VIDEO_ENABLE bit flags (run-ahead / fast-forward hints to the core).
AV_ENABLE_VIDEO        :: 1
AV_ENABLE_AUDIO        :: 2
AV_ENABLE_FAST_SAVE    :: 4
AV_ENABLE_HARD_DISABLE :: 8

// Devices.
DEVICE_NONE        :: 0
DEVICE_JOYPAD      :: 1
DEVICE_MOUSE       :: 2
DEVICE_KEYBOARD    :: 3
DEVICE_LIGHTGUN    :: 4
DEVICE_ANALOG      :: 5
DEVICE_POINTER     :: 6
DEVICE_TYPE_SHIFT  :: 8
DEVICE_MASK        :: (1 << DEVICE_TYPE_SHIFT) - 1

device_subclass :: #force_inline proc "contextless" (base, id: c.uint) -> c.uint {
	return ((id + 1) << DEVICE_TYPE_SHIFT) | base
}

// Genesis Plus GX subclasses (libretro/libretro.c in the core).
DEVICE_MDPAD_3B :: (0 + 1) << DEVICE_TYPE_SHIFT | DEVICE_JOYPAD
DEVICE_MDPAD_6B :: (1 + 1) << DEVICE_TYPE_SHIFT | DEVICE_JOYPAD

// Joypad button ids.
JOYPAD_B      :: 0
JOYPAD_Y      :: 1
JOYPAD_SELECT :: 2
JOYPAD_START  :: 3
JOYPAD_UP     :: 4
JOYPAD_DOWN   :: 5
JOYPAD_LEFT   :: 6
JOYPAD_RIGHT  :: 7
JOYPAD_A      :: 8
JOYPAD_X      :: 9
JOYPAD_L      :: 10
JOYPAD_R      :: 11
JOYPAD_L2     :: 12
JOYPAD_R2     :: 13
JOYPAD_L3     :: 14
JOYPAD_R3     :: 15
JOYPAD_MASK   :: 256

// Memory ids.
MEMORY_MASK       :: 0xff
MEMORY_SAVE_RAM   :: 0
MEMORY_RTC        :: 1
MEMORY_SYSTEM_RAM :: 2
MEMORY_VIDEO_RAM  :: 3

REGION_NTSC :: 0
REGION_PAL  :: 1

Pixel_Format :: enum c.int {
	XRGB1555 = 0,
	XRGB8888 = 1,
	RGB565   = 2,
}

Log_Level :: enum c.int {
	Debug = 0,
	Info  = 1,
	Warn  = 2,
	Error = 3,
}

Game_Info :: struct {
	path: cstring,
	data: rawptr,
	size: c.size_t,
	meta: cstring,
}

Game_Info_Ext :: struct {
	full_path:       cstring,
	archive_path:    cstring,
	archive_file:    cstring,
	dir:             cstring,
	name:            cstring,
	ext:             cstring,
	meta:            cstring,
	data:            rawptr,
	size:            c.size_t,
	file_in_archive: bool,
	persistent_data: bool,
}

System_Info :: struct {
	library_name:     cstring,
	library_version:  cstring,
	valid_extensions: cstring,
	need_fullpath:    bool,
	block_extract:    bool,
}

Game_Geometry :: struct {
	base_width:   c.uint,
	base_height:  c.uint,
	max_width:    c.uint,
	max_height:   c.uint,
	aspect_ratio: f32,
}

System_Timing :: struct {
	fps:         f64,
	sample_rate: f64,
}

System_AV_Info :: struct {
	geometry: Game_Geometry,
	timing:   System_Timing,
}

Variable :: struct {
	key:   cstring,
	value: cstring,
}

Input_Descriptor :: struct {
	port:        c.uint,
	device:      c.uint,
	index:       c.uint,
	id:          c.uint,
	description: cstring,
}

Controller_Description :: struct {
	desc: cstring,
	id:   c.uint,
}

Controller_Info :: struct {
	types:     [^]Controller_Description,
	num_types: c.uint,
}

Content_Info_Override :: struct {
	extensions:      cstring,
	need_fullpath:   bool,
	persistent_data: bool,
}

Core_Option_Display :: struct {
	key:     cstring,
	visible: bool,
}

// The core's log callback is C-variadic, which Odin cannot define. A fixed
// (level, fmt) signature is ABI-compatible on SysV and Win64: extra arguments
// are simply ignored, so format specifiers are printed verbatim.
Log_Printf :: #type proc "c" (level: Log_Level, fmt: cstring)

Log_Callback :: struct {
	log: Log_Printf,
}

// Frontend callbacks handed to the core.
Environment_Cb         :: #type proc "c" (cmd: c.uint, data: rawptr) -> bool
Video_Refresh_Cb       :: #type proc "c" (data: rawptr, width, height: c.uint, pitch: c.size_t)
Audio_Sample_Cb        :: #type proc "c" (left, right: i16)
Audio_Sample_Batch_Cb  :: #type proc "c" (data: [^]i16, frames: c.size_t) -> c.size_t
Input_Poll_Cb          :: #type proc "c" ()
Input_State_Cb         :: #type proc "c" (port, device, index, id: c.uint) -> i16

#assert(size_of(Game_Geometry) == 20)
#assert(size_of(System_Timing) == 16)
#assert(size_of(System_AV_Info) == 40)
