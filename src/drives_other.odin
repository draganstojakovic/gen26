#+build !windows
package main

import "core:os"

// list_drives returns the pseudo "drive" roots shown at the end of the ROM browser.
list_drives :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	append(&out, "/")
	if h := os.get_env("HOME", context.temp_allocator); h != "" {append(&out, h)}
	return out[:]
}
