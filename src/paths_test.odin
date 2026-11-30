#+build !windows
package main

import "core:os"
import "core:testing"

@(test)
test_xdg_dirs :: proc(t: ^testing.T) {
	os.set_env("XDG_CONFIG_HOME", "/cfg")
	os.set_env("XDG_DATA_HOME", "/dat")
	testing.expect_value(t, config_dir(), "/cfg/gen26")
	testing.expect_value(t, data_dir(), "/dat/gen26")

	// Relative values are invalid per the XDG spec and must be ignored.
	os.set_env("XDG_CONFIG_HOME", "relative")
	os.set_env("XDG_DATA_HOME", "")
	os.set_env("HOME", "/home/u")
	testing.expect_value(t, config_dir(), "/home/u/.config/gen26")
	testing.expect_value(t, data_dir(), "/home/u/.local/share/gen26")
}
