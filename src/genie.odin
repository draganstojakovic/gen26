package main

import "core:fmt"
import "core:os"
import "core:strings"

Cheat :: struct {
	code:    string,
	name:    string,
	enabled: bool,
}

cheats: [dynamic]Cheat

GG_ALPHABET :: "ABCDEFGHJKLMNPRSTVWXYZ0123456789"

// genie_code_kind classifies a cheat code: 1 = Game Genie (XXXX-XXXX), 2 = Action Replay
// (XXXXXX:XXXX hex), 0 = invalid. The input must already be upper-case.
genie_code_kind :: proc(code: string) -> int {
	if len(code) == 9 && code[4] == '-' {
		for i in 0 ..< 9 {
			if i == 4 {continue}
			if strings.index_byte(GG_ALPHABET, code[i]) < 0 {return 0}
		}
		return 1
	}
	if len(code) == 11 && code[6] == ':' {
		for i in 0 ..< 11 {
			if i == 6 {continue}
			c := code[i]
			if !((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F')) {return 0}
		}
		return 2
	}
	return 0
}

cheat_add :: proc(code, name: string) -> bool {
	c := strings.to_upper(strings.trim_space(code), context.temp_allocator)
	if genie_code_kind(c) == 0 {return false}
	n := strings.trim_space(name)
	if n == "" {n = fmt.tprintf("Code %d", len(cheats) + 1)}
	append(&cheats, Cheat{strings.clone(c), strings.clone(n), true})
	return true
}

cheats_clear :: proc() {
	for c in cheats {
		delete(c.code)
		delete(c.name)
	}
	clear(&cheats)
}

cheat_delete :: proc(i: int) {
	if i < 0 || i >= len(cheats) {return}
	delete(cheats[i].code)
	delete(cheats[i].name)
	ordered_remove(&cheats, i)
}

// cheats_apply resets the core's cheat list and activates every enabled code.
cheats_apply :: proc() {
	if !app.rom_loaded || app.core.cheat_reset == nil || app.core.cheat_set == nil {return}
	app.core.cheat_reset()
	for c, i in cheats {
		if c.enabled {app.core.cheat_set(u32(i), true, strings.clone_to_cstring(c.code, context.temp_allocator))}
	}
}

// cheats_encode / cheats_decode use one "code|enabled|name" line per cheat.
cheats_encode :: proc() -> string {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for c in cheats {
		fmt.sbprintf(&b, "%s|%d|%s\n", c.code, 1 if c.enabled else 0, c.name)
	}
	return strings.to_string(b)
}

cheats_decode :: proc(text: string) {
	t := text
	for line in strings.split_lines_iterator(&t) {
		parts := strings.split_n(strings.trim_space(line), "|", 3, context.temp_allocator)
		if len(parts) < 3 || genie_code_kind(parts[0]) == 0 {continue}
		append(&cheats, Cheat{strings.clone(parts[0]), strings.clone(parts[2]), parts[1] == "1"})
	}
}

cheats_path :: proc() -> string {
	return fmt.tprintf("%s/%s.cht", save_dir(), app.rom_name)
}

cheats_save :: proc() -> bool {
	return write_atomic(cheats_path(), transmute([]byte)cheats_encode())
}

cheats_load :: proc() {
	cheats_clear()
	if data, err := os.read_entire_file(cheats_path(), context.temp_allocator); err == nil {
		cheats_decode(string(data))
	}
}
