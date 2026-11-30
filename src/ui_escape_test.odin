package main

import "core:testing"

// The menu stack is global; free it when the calling test ends so the tracking allocator sees no leak.
@(private = "file")
free_ui_stack :: proc() {
	delete(ui.stack)
	ui.stack = nil
}

@(private = "file", deferred_none = free_ui_stack)
reset_ui :: proc(state: App_State, loaded: bool) {
	app.state = state
	app.rom_loaded = loaded
	ui.def_active = false
	ui.text_active = false
	ui.genie = {}
	ui_reset()
}

@(test)
test_escape_opens_and_steps_back :: proc(t: ^testing.T) {
	reset_ui(.Running, true)
	ui_escape()
	testing.expect_value(t, app.state, App_State.Menu)

	ui_push(.Video)
	ui_escape()
	testing.expect_value(t, app.state, App_State.Menu)
	testing.expect_value(t, ui_top(), Menu_Id.Main)

	ui_escape() // root menu with a ROM closes the overlay
	testing.expect_value(t, app.state, App_State.Running)
}

@(test)
test_escape_from_pause_opens_menu :: proc(t: ^testing.T) {
	reset_ui(.Paused, true)
	ui_escape()
	testing.expect_value(t, app.state, App_State.Menu)
}

@(test)
test_escape_root_without_rom_stays :: proc(t: ^testing.T) {
	reset_ui(.Menu, false)
	ui_escape()
	testing.expect_value(t, app.state, App_State.Menu)
}

@(test)
test_escape_cancels_genie_list_first :: proc(t: ^testing.T) {
	reset_ui(.Menu, true)
	ui_push(.Genie)
	ui.genie.mode = 1
	ui_escape()
	testing.expect_value(t, ui_top(), Menu_Id.Genie)
	testing.expect_value(t, ui.genie.mode, 0)
	ui_escape()
	testing.expect_value(t, ui_top(), Menu_Id.Main)
}

@(test)
test_hold_due_cadence :: proc(t: ^testing.T) {
	next := u64(1000)
	testing.expect_value(t, hold_due(999, &next), 0)
	testing.expect_value(t, hold_due(1000, &next), 1)
	testing.expect_value(t, next, u64(1000 + NAV_RATE_MS))
	testing.expect_value(t, hold_due(1000 + 2 * NAV_RATE_MS, &next), 2)
	// a long stall is capped and resynchronised, not replayed
	testing.expect_value(t, hold_due(9000, &next), NAV_MAX_BURST)
	testing.expect_value(t, hold_due(9000, &next), 0)
	testing.expect(t, next > 9000)
}

@(test)
test_only_scroll_navs_repeat :: proc(t: ^testing.T) {
	testing.expect(t, nav_repeats(.Up) && nav_repeats(.Page_Down))
	testing.expect(t, !nav_repeats(.Select) && !nav_repeats(.Left) && !nav_repeats(.Back))
}

@(test)
test_browser_home_end :: proc(t: ^testing.T) {
	b: Browser
	defer delete(b.entries)
	for _ in 0 ..< 40 {append(&b.entries, Entry{name = "x", kind = .File})}
	browser_move(&b, len(b.entries))
	testing.expect_value(t, b.sel, 39)
	testing.expect(t, b.top + BROWSER_ROWS > 39)
	browser_move(&b, -len(b.entries))
	testing.expect_value(t, b.sel, 0)
	testing.expect_value(t, b.top, 0)
}
