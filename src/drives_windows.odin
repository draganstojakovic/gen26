package main

import "core:fmt"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	GetLogicalDrives :: proc() -> u32 ---
}

// list_drives returns "A:\" style roots for mounted drives.
list_drives :: proc() -> []string {
	mask := GetLogicalDrives()
	out := make([dynamic]string, context.temp_allocator)
	for i in 0 ..< 26 {
		if mask & (1 << u32(i)) != 0 {
			append(&out, fmt.tprintf("%c:\\", 'A' + i))
		}
	}
	return out[:]
}
