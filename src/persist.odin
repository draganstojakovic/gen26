package main

import "core:fmt"
import "core:mem"
import "core:os"
import lr "libretro"

STATE_MAGIC :: u32(0x3153474B) // "KGS1"
STATE_SLOTS :: 10

sram_path :: proc(save_dir, rom_name: string) -> string {
	return fmt.tprintf("%s/%s.srm", save_dir, rom_name)
}

state_path :: proc(save_dir, rom_name: string, slot: int) -> string {
	return fmt.tprintf("%s/%s.gs%d", save_dir, rom_name, clamp(slot, 0, STATE_SLOTS - 1))
}

// write_atomic writes to <path>.tmp then renames over <path>, so a crash never leaves a
// half-written file in place.
write_atomic :: proc(path: string, data: []byte) -> bool {
	tmp := fmt.tprintf("%s.tmp", path)
	if err := os.write_entire_file(tmp, data); err != nil {return false}
	if err := os.rename(tmp, path); err != nil {
		os.remove(tmp)
		return false
	}
	return true
}

// state_encode prefixes the core payload with magic + payload size.
state_encode :: proc(payload: []byte) -> []byte {
	out := make([]byte, 8 + len(payload))
	(^u32le)(&out[0])^ = u32le(STATE_MAGIC)
	(^u32le)(&out[4])^ = u32le(len(payload))
	copy(out[8:], payload)
	return out
}

state_decode :: proc(file: []byte) -> (payload: []byte, ok: bool) {
	if len(file) < 8 {return}
	if u32((^u32le)(&file[0])^) != STATE_MAGIC {return}
	n := int((^u32le)(&file[4])^)
	if n != len(file) - 8 {return}
	return file[8:], true
}

// ---- SRAM ----

Sram :: struct {
	shadow: [dynamic]byte, // copy of what is on disk / last flushed
}

sram_slice :: proc(core: ^lr.Core) -> []byte {
	size := int(core.get_memory_size(lr.MEMORY_SAVE_RAM))
	ptr := core.get_memory_data(lr.MEMORY_SAVE_RAM)
	if size <= 0 || ptr == nil {return nil}
	return mem.slice_ptr(cast(^byte)ptr, size)
}

// trim_ff drops trailing 0xFF bytes: the core reports only the modified span of battery RAM
// while running, so the shadow copy is trimmed the same way.
trim_ff :: proc(b: []byte) -> []byte {
	n := len(b)
	for n > 0 && b[n - 1] == 0xFF {n -= 1}
	return b[:n]
}

// sram_load fills `live` from the .srm file (must be called before the first retro_run, when
// the core reports the full 64 KB) and records the trimmed shadow.
sram_load :: proc(s: ^Sram, live: []byte, path: string) {
	clear(&s.shadow)
	if live == nil {return}
	if data, err := os.read_entire_file(path, context.temp_allocator); err == nil {
		copy(live, data[:min(len(data), len(live))])
	}
	append(&s.shadow, ..trim_ff(live))
}

// sram_flush writes battery RAM if it changed since the last flush. Returns true if written.
sram_flush :: proc(s: ^Sram, live: []byte, path: string) -> bool {
	if live == nil {return false}
	cur := trim_ff(live)
	if mem.compare(s.shadow[:], cur) == 0 {return false}
	if len(cur) == 0 {return false}
	if !write_atomic(path, cur) {return false}
	clear(&s.shadow)
	append(&s.shadow, ..cur)
	return true
}

state_save :: proc(core: ^lr.Core, path: string) -> bool {
	size := int(core.serialize_size())
	if size <= 0 {return false}
	buf := make([]byte, size)
	defer delete(buf)
	if !core.serialize(raw_data(buf), uint(size)) {return false}
	enc := state_encode(buf)
	defer delete(enc)
	return write_atomic(path, enc)
}

state_load :: proc(core: ^lr.Core, path: string) -> bool {
	file, err := os.read_entire_file(path, context.allocator)
	if err != nil {return false}
	defer delete(file)
	payload, ok := state_decode(file)
	if !ok {return false}
	return core.unserialize(raw_data(payload), uint(len(payload)))
}
