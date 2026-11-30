package main

import "core:strconv"
import "core:strings"
import "core:testing"

@(test)
test_version_is_semver :: proc(t: ^testing.T) {
	parts := strings.split(version(), ".", context.temp_allocator)
	testing.expect_value(t, len(parts), 3)
	for p in parts {
		_, ok := strconv.parse_int(p)
		testing.expect(t, ok, "numeric component")
	}
	testing.expect_value(t, fmt_footer("1.2.3"), "Gen26 v1.2.3 - Genesis 2026")
}
