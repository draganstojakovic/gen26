package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import lr "libretro"

// Content is a loaded game image plus the persistent C strings the core keeps
// pointers to (GET_GAME_INFO_EXT) for as long as the game is loaded.
Content :: struct {
	path:      string, // path the core sees (virtual for zips: <zipdir>/<inner name>)
	data:      []byte,
	crc:       u32,
	temp_file: string, // extracted copy when the core insists on a real file
	cpath:     cstring,
	cdir:      cstring,
	cname:     cstring,
	cext:      cstring,
}

content: Content

// content_needs_fullpath resolves the effective need_fullpath for an extension:
// the core's declared default, overridden by SET_CONTENT_INFO_OVERRIDE.
content_needs_fullpath :: proc(info: lr.System_Info, ext: string) -> bool {
	need := info.need_fullpath
	for ov in env.overrides {
		exts := strings.split(ov.extensions, "|", context.temp_allocator)
		for e in exts {
			if strings.equal_fold(e, ext) {need = ov.need_fullpath}
		}
	}
	return need
}

content_unload :: proc() {
	if content.data != nil {delete(content.data)}
	if content.temp_file != "" {
		os.remove(content.temp_file)
		delete(content.temp_file)
	}
	delete(content.path)
	delete(content.cpath)
	delete(content.cdir)
	delete(content.cname)
	delete(content.cext)
	content = {}
	env.game_ext = {}
	env.game_ext_valid = false
}

// content_load reads a ROM (raw or zipped) and hands it to the core.
// pre_load runs after the ROM is read (CRC known) and before the core sees it.
content_load :: proc(core: ^lr.Core, path: string, verify_crc: bool, pre_load: proc(crc: u32) = nil) -> (ok: bool, msg: string) {
	abs_path, _ := filepath.abs(path, context.temp_allocator)
	if abs_path == "" {abs_path = path}

	img, lmsg := rom_load(abs_path, verify_crc)
	if lmsg != "" {return false, lmsg}
	defer delete(img.name)

	sysinfo: lr.System_Info
	core.get_system_info(&sysinfo)

	dir := filepath.dir(abs_path)
	ext := strings.to_lower(strings.trim_left(filepath.ext(img.name), "."), context.temp_allocator)
	name := img.name[:len(img.name) - len(filepath.ext(img.name))]
	fullpath := content_needs_fullpath(sysinfo, ext)

	content_unload()
	content.data = img.data
	content.crc = img.crc
	content.path = fmt.aprintf("%s/%s", dir, img.name)
	if !is_zip_name(abs_path) {
		delete(content.path)
		content.path = strings.clone(abs_path)
	}
	content.cpath = strings.clone_to_cstring(content.path)
	content.cdir = strings.clone_to_cstring(dir)
	content.cname = strings.clone_to_cstring(name)
	content.cext = strings.clone_to_cstring(ext)

	info := lr.Game_Info{path = content.cpath}
	if fullpath {
		if is_zip_name(abs_path) {
			// The core wants a real file: hand it an extracted temporary copy.
			tdir := os.get_env("TMPDIR", context.temp_allocator)
			if tdir == "" {tdir = os.get_env("TEMP", context.temp_allocator)}
			if tdir == "" {tdir = "/tmp"}
			tmp := fmt.aprintf("%s/gen26_%d_%s", tdir, os.get_pid(), img.name)
			if err := os.write_entire_file(tmp, img.data); err != nil {
				delete(tmp)
				return false, "cannot write temporary ROM file"
			}
			content.temp_file = tmp
			delete(content.cpath)
			content.cpath = strings.clone_to_cstring(tmp)
			info.path = content.cpath
		}
	} else {
		info.data = raw_data(img.data)
		info.size = len(img.data)
	}

	env.game_ext = lr.Game_Info_Ext {
		full_path       = content.cpath,
		dir             = content.cdir,
		name            = content.cname,
		ext             = content.cext,
		data            = info.data,
		size            = info.size,
		persistent_data = true,
	}
	env.game_ext_valid = true

	if pre_load != nil {pre_load(img.crc)}
	if !core.load_game(&info) {return false, "the core rejected this ROM"}
	return true, ""
}
