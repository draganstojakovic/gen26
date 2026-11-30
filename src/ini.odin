package main

import "core:strings"

// Ini keeps the original lines so comments and layout survive edits.
Ini :: struct {
	lines: [dynamic]string,
}

ini_parse :: proc(text: string) -> (ini: Ini) {
	t := strings.trim_right(text, "\r\n")
	if len(t) == 0 {return}
	for line in strings.split_lines_iterator(&t) {
		append(&ini.lines, strings.clone(strings.trim_right(line, "\r")))
	}
	return
}

ini_destroy :: proc(ini: ^Ini) {
	for l in ini.lines {delete(l)}
	delete(ini.lines)
	ini^ = {}
}

ini_text :: proc(ini: ^Ini) -> string {
	return strings.join(ini.lines[:], "\n", context.temp_allocator)
}

@(private = "file")
section_header :: proc(line: string) -> (name: string, ok: bool) {
	l := strings.trim_space(line)
	if len(l) >= 2 && l[0] == '[' && l[len(l) - 1] == ']' {
		return strings.trim_space(l[1:len(l) - 1]), true
	}
	return
}

// ini_range returns the line indices [start, end) of a section's body.
ini_range :: proc(ini: ^Ini, section: string) -> (start, end: int, found: bool) {
	for l, i in ini.lines {
		if name, ok := section_header(l); ok {
			if found {return start, i, true}
			if strings.equal_fold(name, section) {
				start, found = i + 1, true
			}
		}
	}
	if found {return start, len(ini.lines), true}
	return
}

// split_entry parses "key = value ; comment" -> key, value, comment suffix (with its spacing).
@(private = "file")
split_entry :: proc(line: string) -> (key, value, comment: string, ok: bool) {
	l := strings.trim_left_space(line)
	if len(l) == 0 || l[0] == ';' || l[0] == '#' || l[0] == '[' {return}
	eq := strings.index_byte(l, '=')
	if eq < 0 {return}
	key = strings.trim_space(l[:eq])
	rest := l[eq + 1:]
	cut := len(rest)
	for i in 0 ..< len(rest) {
		if rest[i] == ';' && (i == 0 || rest[i - 1] == ' ' || rest[i - 1] == '\t') {
			cut = i
			break
		}
	}
	value = strings.trim_space(rest[:cut])
	// keep the spacing that precedes the comment
	cs := cut
	for cs > 0 && (rest[cs - 1] == ' ' || rest[cs - 1] == '\t') {cs -= 1}
	comment = rest[cs:]
	return key, value, comment, true
}

ini_get :: proc(ini: ^Ini, section, key: string) -> (value: string, ok: bool) {
	s, e, found := ini_range(ini, section)
	if !found {return}
	for i in s ..< e {
		k, v, _, kok := split_entry(ini.lines[i])
		if kok && strings.equal_fold(k, key) {return v, true}
	}
	return
}

ini_set :: proc(ini: ^Ini, section, key, value: string) {
	line := strings.concatenate({key, " = ", value}, context.temp_allocator)
	s, e, found := ini_range(ini, section)
	if !found {
		if len(ini.lines) > 0 && strings.trim_space(ini.lines[len(ini.lines) - 1]) != "" {
			append(&ini.lines, strings.clone(""))
		}
		append(&ini.lines, strings.concatenate({"[", section, "]"}))
		append(&ini.lines, strings.clone(line))
		return
	}
	for i in s ..< e {
		k, _, comment, kok := split_entry(ini.lines[i])
		if kok && strings.equal_fold(k, key) {
			delete(ini.lines[i])
			ini.lines[i] = strings.concatenate({line, comment})
			return
		}
	}
	// insert after the last non-blank line of the section
	at := e
	for at > s && strings.trim_space(ini.lines[at - 1]) == "" {at -= 1}
	inject_at(&ini.lines, at, strings.clone(line))
}

ini_keys :: proc(ini: ^Ini, section: string, allocator := context.temp_allocator) -> []string {
	out := make([dynamic]string, allocator)
	s, e, found := ini_range(ini, section)
	if !found {return out[:]}
	for i in s ..< e {
		if k, _, _, ok := split_entry(ini.lines[i]); ok {append(&out, k)}
	}
	return out[:]
}
