package main

import "core:testing"

@(test)
test_genie_codes :: proc(t: ^testing.T) {
	testing.expect_value(t, genie_code_kind("SCRA-BJX0"), 1)
	testing.expect_value(t, genie_code_kind("SCRA-BJXO"), 0) // letter O is not in the alphabet
	testing.expect_value(t, genie_code_kind("AB3D-EF45"), 1)
	testing.expect_value(t, genie_code_kind("FFE000:0063"), 2)
	testing.expect_value(t, genie_code_kind("FFE00G:0063"), 0)
	testing.expect_value(t, genie_code_kind("ABCD-EFG"), 0)
	testing.expect_value(t, genie_code_kind(""), 0)
	testing.expect_value(t, genie_code_kind("AB3D_EF45"), 0)
}

@(test)
test_cheat_list :: proc(t: ^testing.T) {
	cheats_clear()
	defer {cheats_clear(); delete(cheats); cheats = nil}
	testing.expect(t, cheat_add("ab3d-ef45", "Infinite lives"))
	testing.expect(t, !cheat_add("nonsense", "x"))
	testing.expect(t, cheat_add("ffe000:0063", ""))
	testing.expect_value(t, len(cheats), 2)
	testing.expect_value(t, cheats[0].code, "AB3D-EF45") // upper-cased
	testing.expect_value(t, cheats[1].name, "Code 2") // default name

	cheats[1].enabled = false
	text := cheats_encode()
	cheats_clear()
	cheats_decode(text)
	testing.expect_value(t, len(cheats), 2)
	testing.expect_value(t, cheats[0].name, "Infinite lives")
	testing.expect(t, cheats[0].enabled)
	testing.expect(t, !cheats[1].enabled)

	cheat_delete(0)
	testing.expect_value(t, len(cheats), 1)
	testing.expect_value(t, cheats[0].code, "FFE000:0063")
}
