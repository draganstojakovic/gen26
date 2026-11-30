package main

import "core:os"
import "core:path/filepath"
import "core:strings"

// join builds a path from elements using the temp allocator.
join :: proc(elems: ..string) -> string {
	s, _ := filepath.join(elems, context.temp_allocator)
	return s
}

// exe_dir returns the directory containing the running executable.
exe_dir :: proc() -> string {
	exe := os.args[0]
	abs, _ := filepath.abs(exe, context.temp_allocator)
	if abs == "" {abs = exe}
	return filepath.dir(abs)
}

APP_DIR :: "gen26"

// xdg_dir resolves an XDG base directory: the variable when set to an absolute path (as the
// spec requires), else $HOME/<fallback>.
@(private = "file")
xdg_dir :: proc(var: string, fallback: ..string) -> string {
	if x := os.get_env(var, context.temp_allocator); x != "" && filepath.is_abs(x) {return x}
	h := os.get_env("HOME", context.temp_allocator)
	if h == "" {return ""}
	return join(h, join(..fallback))
}

// app_base returns the per-user base directory for the given purpose ("config" or "data"):
//   Linux:   $XDG_CONFIG_HOME/gen26 (~/.config/gen26), $XDG_DATA_HOME/gen26 (~/.local/share/gen26)
//   Windows: %APPDATA%\gen26 for both
// Falls back to a directory beside the executable if no home can be determined.
app_base :: proc(purpose: string) -> string {
	when ODIN_OS == .Windows {
		if a := os.get_env("APPDATA", context.temp_allocator); a != "" {return join(a, APP_DIR)}
	} else {
		root := ""
		if purpose == "config" {
			root = xdg_dir("XDG_CONFIG_HOME", ".config")
		} else {
			root = xdg_dir("XDG_DATA_HOME", ".local", "share")
		}
		if root != "" {return join(root, APP_DIR)}
	}
	return join(exe_dir(), "userdata")
}

config_dir :: proc() -> string {return app_base("config")}

// data_dir holds saves/ (battery RAM, states, cheats) and system/ (core BIOS files).
data_dir :: proc() -> string {return app_base("data")}

core_filename :: proc() -> string {
	when ODIN_OS == .Windows {
		return "genesis_plus_gx_libretro.dll"
	} else {
		return "genesis_plus_gx_libretro.so"
	}
}

// find_core locates the core library: explicit dir, <exe>/cores, <exe>/../cores, ./cores.
find_core :: proc(explicit_dir: string) -> (path: string, ok: bool) {
	cands: [dynamic]string
	cands.allocator = context.temp_allocator
	if explicit_dir != "" {append(&cands, explicit_dir)}
	ed := exe_dir()
	append(&cands, join(ed, "cores"))
	append(&cands, join(ed, "..", "cores"))
	append(&cands, "cores")
	for d in cands {
		p := join(d, core_filename())
		if os.exists(p) {
			abs, _ := filepath.abs(p, context.allocator)
			return abs if abs != "" else strings.clone(p), true
		}
	}
	return "", false
}
