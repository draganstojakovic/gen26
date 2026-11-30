package main

import "core:strings"

// The single source of truth is the VERSION file at the repo root (MAJOR.MINOR.PATCH).
// Releases are cut by pushing a tag "v<VERSION>" on master; the release workflow checks they match.
VERSION_FILE :: #load("../VERSION", string)

version :: proc() -> string {
	return strings.trim_space(VERSION_FILE)
}

footer_text :: proc() -> string {
	return fmt_footer(version())
}

fmt_footer :: proc(v: string) -> string {
	return strings.concatenate({"Gen26 v", v, " - Genesis 2026"}, context.temp_allocator)
}
