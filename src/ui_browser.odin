package main

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

Entry_Kind :: enum {
	Up,
	Dir,
	Drive,
	File,
}

Entry :: struct {
	name: string, // as displayed (original case)
	path: string,
	kind: Entry_Kind,
}

Browser :: struct {
	dir:     string, // "" = list of drives
	entries: [dynamic]Entry,
	sel:     int,
	top:     int,
}

BROWSER_ROWS :: 15

browser_clear :: proc(b: ^Browser) {
	for e in b.entries {
		delete(e.name)
		delete(e.path)
	}
	clear(&b.entries)
	delete(b.dir)
	b.dir = ""
}

@(private = "file")
entry_less :: proc(a, b: Entry) -> bool {
	return strings.compare(strings.to_lower(a.name, context.temp_allocator), strings.to_lower(b.name, context.temp_allocator)) < 0
}

// browser_open lists `dir` (directories first, then ROM/zip files, then drives).
browser_open :: proc(b: ^Browser, dir: string) {
	browser_clear(b)
	b.sel, b.top = 0, 0
	if dir != "" {
		b.dir = strings.clone(dir)
		parent := filepath.dir(dir)
		append(&b.entries, Entry{strings.clone(".."), strings.clone(parent if parent != dir else ""), .Up})

		dirs, files: [dynamic]Entry
		dirs.allocator = context.temp_allocator
		files.allocator = context.temp_allocator
		if infos, err := os.read_all_directory_by_path(dir, context.temp_allocator); err == nil {
			for fi in infos {
				if strings.has_prefix(fi.name, ".") {continue}
				full, _ := filepath.join({dir, fi.name}, context.temp_allocator)
				if fi.type == .Directory || (fi.type == .Symlink && os.is_dir(full)) {
					append(&dirs, Entry{fi.name, full, .Dir})
				} else if has_rom_ext(fi.name) || is_zip_name(fi.name) {
					append(&files, Entry{fi.name, full, .File})
				}
			}
		}
		slice.sort_by(dirs[:], entry_less)
		slice.sort_by(files[:], entry_less)
		for e in dirs {append(&b.entries, Entry{strings.clone(e.name), strings.clone(e.path), .Dir})}
		for e in files {append(&b.entries, Entry{strings.clone(e.name), strings.clone(e.path), .File})}
	}
	for d in list_drives() {
		append(&b.entries, Entry{strings.clone(d), strings.clone(d), .Drive})
	}
}

browser_move :: proc(b: ^Browser, delta: int) {
	if len(b.entries) == 0 {return}
	b.sel = clamp(b.sel + delta, 0, len(b.entries) - 1)
	if b.sel < b.top {b.top = b.sel}
	if b.sel >= b.top + BROWSER_ROWS {b.top = b.sel - BROWSER_ROWS + 1}
}

// browser_start_dir picks where to open: the remembered directory, else the home directory.
browser_start_dir :: proc() -> string {
	if d := app.settings.last_dir; d != "" && os.is_dir(d) {return d}
	h := os.get_env("HOME" when ODIN_OS != .Windows else "USERPROFILE", context.temp_allocator)
	if h != "" && os.is_dir(h) {return h}
	cwd, _ := os.get_working_directory(context.temp_allocator)
	return cwd
}

// ---- type-to-search ----------------------------------------------------------------------

SEARCH_TIMEOUT_MS :: 800
SEARCH_MAX :: 24

Search :: struct {
	buf:  [SEARCH_MAX]u8,
	n:    int,
	last: u64, // GetTicks() of the last keystroke
}

search_active :: proc(s: ^Search, now: u64) -> bool {
	return s.n > 0 && now - s.last < SEARCH_TIMEOUT_MS
}

search_text :: proc(s: ^Search) -> string {return string(s.buf[:s.n])}

search_clear :: proc(s: ^Search) {s.n = 0}

has_prefix_ci :: proc(name, prefix: string) -> bool {
	if len(prefix) > len(name) {return false}
	for i in 0 ..< len(prefix) {
		if to_upper_ascii(name[i]) != to_upper_ascii(prefix[i]) {return false}
	}
	return true
}

// browser_find_prefix returns the first selectable entry at or after `from` (wrapping) whose
// name starts with `prefix`, or -1.
browser_find_prefix :: proc(entries: []Entry, prefix: string, from: int) -> int {
	n := len(entries)
	for i in 0 ..< n {
		idx := (from + i) % n
		e := entries[idx]
		if e.kind == .Up || len(e.name) == 0 {continue}
		if has_prefix_ci(e.name, prefix) {return idx}
	}
	return -1
}

// browser_type handles one typed character: it extends the buffer (restarting it after the
// timeout) and jumps to the first entry with that prefix. Typing a single letter that already
// matches the selection cycles to the next entry with that initial.
browser_type :: proc(b: ^Browser, s: ^Search, c: u8, now: u64) {
	if !search_active(s, now) {s.n = 0}
	s.last = now
	fresh := s.n == 0
	if s.n < SEARCH_MAX {
		s.buf[s.n] = c
		s.n += 1
	}
	from := 0
	if fresh && b.sel < len(b.entries) && has_prefix_ci(b.entries[b.sel].name, search_text(s)) {
		from = b.sel + 1
	}
	if idx := browser_find_prefix(b.entries[:], search_text(s), from); idx >= 0 {
		browser_move(b, idx - b.sel)
	}
}

// browser_untype removes the last typed character; returns false when there was nothing to
// remove (so Backspace can fall through to "back").
browser_untype :: proc(b: ^Browser, s: ^Search, now: u64) -> bool {
	if !search_active(s, now) {s.n = 0; return false}
	s.n -= 1
	s.last = now
	if s.n > 0 {
		if idx := browser_find_prefix(b.entries[:], search_text(s), 0); idx >= 0 {
			browser_move(b, idx - b.sel)
		}
	}
	return true
}

// browser_drive jumps to the drive entry whose name starts with `c` (Shift+letter).
browser_drive :: proc(b: ^Browser, c: u8) -> bool {
	for e, i in b.entries {
		if e.kind == .Drive && len(e.name) > 0 && to_upper_ascii(e.name[0]) == to_upper_ascii(c) {
			browser_move(b, i - b.sel)
			return true
		}
	}
	return false
}

to_upper_ascii :: proc(c: u8) -> u8 {
	return c - 32 if c >= 'a' && c <= 'z' else c
}

// ellipsize_left keeps the tail of a long path so the current directory stays visible.
ellipsize_left :: proc(s: string, max_chars: int) -> string {
	if len(s) <= max_chars {return s}
	return strings.concatenate({"..", s[len(s) - (max_chars - 2):]}, context.temp_allocator)
}

ellipsize_right :: proc(s: string, max_chars: int) -> string {
	if len(s) <= max_chars {return s}
	return s[:max_chars]
}
