package main

import "core:fmt"
import "core:strings"
import sdl "vendor:sdl2"

Menu_Id :: enum {
	Main,
	Snapshots,
	Controllers,
	Genie,
	Version,
	Video,
	Sound,
	Help,
	Browser,
	Define_Keys,
}

Act :: enum {
	None,
	Load_ROM, Snapshots, Reset, Controllers, Genie, Version, Video, Sound, Checksums, Help, Exit, Main_Menu,
	Slot, Save_State, Load_State,
	Joypad, Pad1, Pad2, Define1, Define2, Scope,
	Region_JP, Region_US, Region_EU, Region_Auto,
	Pacing, Filter, Scanlines, Integer, Fullscreen, Runahead, Vdp_Mode,
	Audio_Filter, FM_Core, Sound_Out, Latency,
	Genie_Toggle, Genie_Add, Genie_Delete, Genie_Save,
}

Item :: struct {
	label: string,
	value: string, // right column; "" = none
	act:   Act, // .None with an empty label is a spacer
}

Genie_UI :: struct {
	stage:  int, // 0 idle, 1 typing code, 2 typing name
	mode:   int, // 0 none, 1 toggle list, 2 delete list
	sel:    int,
	code:   [dynamic]u8,
	name:   [dynamic]u8,
	status: string,
}

UI :: struct {
	stack:       [dynamic]Menu_Id,
	sel:         [Menu_Id]int,
	br:          Browser,
	tex:         ^sdl.Texture,
	// key definition
	def_active:  bool,
	def_player:  int,
	def_index:   int,
	def_keys:    [KEY_COUNT]sdl.Scancode,
	// text entry (Game Genie)
	text_active: bool,
	genie:       Genie_UI,
	search:      Search, // file browser type-to-search
}

ui: UI

LATENCIES := [?]int{30, 50, 80, 120}

// ---- helpers --------------------------------------------------------------------------------

up :: proc(s: string) -> string {return strings.to_upper(s, context.temp_allocator)}
onoff :: proc(b: bool) -> string {return "ON" if b else "OFF"}

spacer :: proc() -> Item {return Item{}}

ui_top :: proc() -> Menu_Id {
	if len(ui.stack) == 0 {append(&ui.stack, Menu_Id.Main)}
	return ui.stack[len(ui.stack) - 1]
}

ui_push :: proc(id: Menu_Id) {
	append(&ui.stack, id)
	if id == .Browser {
		browser_open(&ui.br, browser_start_dir())
		search_clear(&ui.search)
	}
}

ui_reset :: proc() {
	clear(&ui.stack)
	append(&ui.stack, Menu_Id.Main)
}

ui_resume :: proc() {
	if !app.rom_loaded {return}
	stop_text()
	set_state(.Running)
}

ui_back :: proc() {
	if len(ui.stack) > 1 {
		pop(&ui.stack)
	} else {
		ui_resume()
	}
}

ui_toggle :: proc() {
	switch app.state {
	case .Running:
		ui_reset()
		set_state(.Menu)
	case .Paused:
		set_state(.Running)
	case .Menu:
		ui_resume()
	}
}

// ui_escape is the single Esc handler: open the menu from gameplay/pause, otherwise step
// back exactly one level (cancelling any text/key entry first); the root menu closes the
// overlay when a ROM is loaded.
ui_escape :: proc() {
	switch app.state {
	case .Running, .Paused:
		ui_reset()
		set_state(.Menu)
	case .Menu:
		switch {
		case ui.def_active:
			stop_text()
			ui_back()
		case ui.text_active:
			stop_text()
		case ui_top() == .Genie && ui.genie.mode != 0:
			ui.genie.mode = 0
		case:
			ui_back()
		}
	}
}

stop_text :: proc() {
	if ui.text_active {sdl.StopTextInput()}
	ui.text_active = false
	ui.genie.stage = 0
	ui.def_active = false
}

core_opt_label :: proc(key: string) -> string {
	return up(option_value(key))
}

// ---- menu content ---------------------------------------------------------------------------

menu_title :: proc(id: Menu_Id) -> string {
	switch id {
	case .Main: return "Main Menu"
	case .Snapshots: return "Snapshots"
	case .Controllers: return "Controllers"
	case .Genie: return "Game Genie"
	case .Version: return "Hardware Version"
	case .Video: return "Video Menu"
	case .Sound: return "Sound Menu"
	case .Help: return "Help Page"
	case .Browser: return "Load ROM"
	case .Define_Keys: return "Define Keys"
	}
	return ""
}

build_items :: proc(id: Menu_Id) -> []Item {
	s := &app.settings
	items := make([dynamic]Item, context.temp_allocator)
	add :: proc(items: ^[dynamic]Item, label: string, value: string, act: Act) {
		append(items, Item{label, value, act})
	}
	switch id {
	case .Main:
		add(&items, "Load ROM", "", .Load_ROM)
		add(&items, "Snapshot Menu", "", .Snapshots)
		add(&items, "Reset Game", "", .Reset)
		append(&items, spacer())
		add(&items, "Controller Menu", "", .Controllers)
		add(&items, "Game Genie Menu", "", .Genie)
		add(&items, "Version Menu", "", .Version)
		add(&items, "Video Menu", "", .Video)
		add(&items, "Sound Menu", "", .Sound)
		append(&items, spacer())
		add(&items, fmt.tprintf("Checksums %s", onoff(s.checksums)), "", .Checksums)
		append(&items, spacer())
		add(&items, "Help Page", "", .Help)
		append(&items, spacer())
		add(&items, "Exit", "", .Exit)
	case .Snapshots:
		add(&items, "Slot", fmt.tprintf("%d", app.slot), .Slot)
		add(&items, "Save Snapshot", "", .Save_State)
		add(&items, "Load Snapshot", "", .Load_State)
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Controllers:
		add(&items, "Joypad Reading", onoff(app.input.use_pads), .Joypad)
		add(&items, fmt.tprintf("Player 1 Key - %s", "6 Button" if s.pad[0] == .Six_Button else "3 Button"), "", .Pad1)
		add(&items, fmt.tprintf("Player 2 Key - %s", "6 Button" if s.pad[1] == .Six_Button else "3 Button"), "", .Pad2)
		add(&items, "Define Player 1 Keys", "", .Define1)
		add(&items, "Define Player 2 Keys", "", .Define2)
		add(&items, "Apply Changes To", "THIS ROM" if config.scope_rom else "ALL ROMS", .Scope)
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Genie:
		add(&items, "Toggle Codes", "", .Genie_Toggle)
		add(&items, "Add Code", "", .Genie_Add)
		add(&items, "Delete Codes", "", .Genie_Delete)
		add(&items, "Save Codes", "", .Genie_Save)
		add(&items, "Main Menu", "", .Main_Menu)
	case .Version:
		add(&items, "Japanese", onoff(s.region == .Japan), .Region_JP)
		add(&items, "American", onoff(s.region == .USA), .Region_US)
		add(&items, "European", onoff(s.region == .Europe), .Region_EU)
		add(&items, "Auto Detect", onoff(s.region == .Auto), .Region_Auto)
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Video:
		add(&items, "Pacing", up(pacing_str(s.pacing)), .Pacing)
		add(&items, "Filter", "VESA SHARP" if s.scale_mode == .Vesa else "NTSC COMPOSITE", .Filter)
		add(&items, "Scanlines", onoff(s.scanlines), .Scanlines)
		add(&items, "Integer Scale", onoff(s.integer_scale), .Integer)
		add(&items, "Fullscreen", onoff(app.video.fullscreen), .Fullscreen)
		add(&items, "Run-Ahead", fmt.tprintf("%d", s.runahead), .Runahead)
		add(&items, "50Hz Mode", up(strings.trim_suffix(option_value("genesis_plus_gx_vdp_mode"), "hz")) if option_find("genesis_plus_gx_vdp_mode") != nil else "N/A", .Vdp_Mode)
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Sound:
		add(&items, "Audio Filter", core_opt_label("genesis_plus_gx_audio_filter"), .Audio_Filter)
		add(&items, "FM Chip", core_opt_label("genesis_plus_gx_ym2612"), .FM_Core)
		add(&items, "Sound Output", core_opt_label("genesis_plus_gx_sound_output"), .Sound_Out)
		add(&items, "Latency", fmt.tprintf("%dMS", s.latency_ms), .Latency)
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Help:
		for l in HELP_LINES {add(&items, l, "", .None)}
		append(&items, spacer())
		add(&items, "Main Menu", "", .Main_Menu)
	case .Browser, .Define_Keys:
	}
	return items[:]
}

HELP_LINES := [?]string {
	"Esc      Menu",
	"Arrows   Move / change",
	"Enter Z  Select",
	"Bksp X   Back",
	"F5 / F8  Quick save / load",
	"F2 / F3  Slot - / +",
	"Tab      Fast forward",
	"P        Pause",
	"F11      Fullscreen",
	"Ctrl+R   Reset",
}

is_selectable :: proc(it: Item) -> bool {
	return it.label != "" && !(it.act == .None)
}

// ---- actions ----------------------------------------------------------------------------------

set_region :: proc(r: Region) {
	if app.settings.region == r {return}
	app.settings.region = r
	config_put("system", "region", region_str(r))
	apply_core_settings()
	if app.rom_loaded {reload_rom()} // region is applied when the game is (re)started
}

cycle_core_option :: proc(key: string, dir: int) {
	if option_find(key) == nil {return}
	option_cycle(key, dir)
	config_put_core(key, option_value(key))
}

activate :: proc(act: Act, dir: int) {
	s := &app.settings
	switch act {
	case .None:
	case .Load_ROM: ui_push(.Browser)
	case .Snapshots: ui_push(.Snapshots)
	case .Reset:
		reset_game()
		ui_resume()
	case .Controllers: ui_push(.Controllers)
	case .Genie: ui_push(.Genie)
	case .Version: ui_push(.Version)
	case .Video: ui_push(.Video)
	case .Sound: ui_push(.Sound)
	case .Help: ui_push(.Help)
	case .Exit: app.running = false
	case .Main_Menu: ui_reset()
	case .Checksums:
		s.checksums = !s.checksums
		config_put("system", "checksums", bool_str(s.checksums))
	case .Slot: app.slot = (app.slot + dir + STATE_SLOTS) % STATE_SLOTS
	case .Save_State:
		quick_save()
		ui_resume()
	case .Load_State:
		quick_load()
		ui_resume()
	case .Joypad:
		app.input.use_pads = !app.input.use_pads
		s.joypad = app.input.use_pads
		config_put("input", "joypad", bool_str(s.joypad))
	case .Pad1, .Pad2:
		p := 0 if act == .Pad1 else 1
		s.pad[p] = .Three_Button if s.pad[p] == .Six_Button else .Six_Button
		config_put("input", "pad_p1" if p == 0 else "pad_p2", pad_str(s.pad[p]))
		if app.rom_loaded {apply_pads()}
	case .Define1, .Define2:
		ui.def_player = 0 if act == .Define1 else 1
		ui.def_index = 0
		ui.def_active = true
		ui.def_keys = s.keys[ui.def_player]
		ui_push(.Define_Keys)
	case .Scope:
		if app.rom_loaded {config.scope_rom = !config.scope_rom}
	case .Region_JP: set_region(.Japan)
	case .Region_US: set_region(.USA)
	case .Region_EU: set_region(.Europe)
	case .Region_Auto: set_region(.Auto)
	case .Pacing:
		s.pacing = Pacing_Mode((int(s.pacing) + dir + 3) % 3)
		config_put("audio", "pacing", pacing_str(s.pacing))
		if app.rom_loaded {apply_pacing()}
	case .Filter:
		s.scale_mode = .NTSC if s.scale_mode == .Vesa else .Vesa
		config_put("video", "scale_mode", scale_str(s.scale_mode))
		video_invalidate_texture(&app.video)
	case .Scanlines:
		s.scanlines = !s.scanlines
		config_put("video", "scanlines", bool_str(s.scanlines))
		video_invalidate_texture(&app.video)
	case .Integer:
		s.integer_scale = !s.integer_scale
		config_put("video", "integer_scale", bool_str(s.integer_scale))
	case .Fullscreen:
		toggle_fullscreen()
		s.fullscreen = app.video.fullscreen
		config_put("video", "fullscreen", bool_str(s.fullscreen))
	case .Runahead:
		s.runahead = (s.runahead + dir + 3) % 3
		config_put("input", "runahead", fmt.tprintf("%d", s.runahead))
	case .Vdp_Mode: cycle_core_option("genesis_plus_gx_vdp_mode", dir)
	case .Audio_Filter: cycle_core_option("genesis_plus_gx_audio_filter", dir)
	case .FM_Core: cycle_core_option("genesis_plus_gx_ym2612", dir)
	case .Sound_Out: cycle_core_option("genesis_plus_gx_sound_output", dir)
	case .Latency:
		cur := 0
		for l, i in LATENCIES {if l == s.latency_ms {cur = i}}
		s.latency_ms = LATENCIES[(cur + dir + len(LATENCIES)) % len(LATENCIES)]
		config_put("audio", "latency_ms", fmt.tprintf("%d", s.latency_ms))
		if app.audio.ok {audio_open(&app.audio, app.audio.rate, s.latency_ms)}
	case .Genie_Toggle, .Genie_Delete:
		if len(cheats) == 0 {
			ui.genie.status = "No codes."
		} else {
			ui.genie.mode = 1 if act == .Genie_Toggle else 2
			ui.genie.sel = 0
			ui.genie.status = ""
		}
	case .Genie_Add:
		if !app.rom_loaded {
			ui.genie.status = "Load a ROM first."
		} else {
			clear(&ui.genie.code)
			clear(&ui.genie.name)
			ui.genie.stage = 1
			ui.genie.status = ""
			ui.text_active = true
			sdl.StartTextInput()
		}
	case .Genie_Save:
		if app.rom_loaded && cheats_save() {
			ui.genie.status = "Codes saved."
		} else {
			ui.genie.status = "Save failed."
		}
	}
}

// ---- text entry and key definition (called from the SDL event handler) ------------------------

CODE_MAX :: 11
NAME_MAX :: 24

ui_text_input :: proc(text: string) {
	if !ui.text_active {return}
	buf := &ui.genie.code if ui.genie.stage == 1 else &ui.genie.name
	limit := CODE_MAX if ui.genie.stage == 1 else NAME_MAX
	for i in 0 ..< len(text) {
		c := text[i]
		if c < 32 || c > 126 {continue}
		if len(buf) < limit {append(buf, ui.genie.stage == 1 ? to_upper_ascii(c) : c)}
	}
}

genie_commit :: proc() {
	g := &ui.genie
	if g.stage == 1 {
		code := string(g.code[:])
		if genie_code_kind(code) == 0 {
			g.status = "Invalid code."
			stop_text()
			return
		}
		g.stage = 2
		return
	}
	if cheat_add(string(g.code[:]), string(g.name[:])) {
		cheats_apply()
		g.status = "Genie Activated."
	}
	stop_text()
}

// ui_capture_key lets the UI consume a key before the normal hotkeys; returns true if consumed.
ui_capture_key :: proc(e: ^sdl.KeyboardEvent) -> bool {
	if app.state != .Menu {return false}
	sym := e.keysym.sym
	if ui_top() == .Browser && !ui.def_active && !ui.text_active && browser_key(e) {return true}
	if ui.def_active {
		if e.repeat != 0 {return true}
		if sym == .ESCAPE {
			stop_text()
			ui_back()
			return true
		}
		ui.def_keys[ui.def_index] = e.keysym.scancode
		ui.def_index += 1
		if ui.def_index >= KEY_COUNT {
			app.settings.keys[ui.def_player] = ui.def_keys
			app.input.keys[ui.def_player] = ui.def_keys
			config_put_keys(ui.def_player, ui.def_keys)
			ui.def_active = false
			ui_back()
		}
		return true
	}
	if ui.text_active {
		#partial switch sym {
		case .RETURN, .KP_ENTER:
			if e.repeat == 0 {genie_commit()}
		case .ESCAPE:
			stop_text()
		case .BACKSPACE:
			buf := &ui.genie.code if ui.genie.stage == 1 else &ui.genie.name
			if len(buf) > 0 {pop(buf)}
		}
		return true
	}
	return false
}

// browser_key feeds type-to-search from key symbols (not TEXTINPUT, so arrows/Enter/Esc keep
// working); returns true if the key was consumed.
browser_key :: proc(e: ^sdl.KeyboardEvent) -> bool {
	sym := int(e.keysym.sym)
	mod := e.keysym.mod
	now := u64(sdl.GetTicks())
	if sym == int(sdl.Keycode.BACKSPACE) {
		return e.repeat == 0 && browser_untype(&ui.br, &ui.search, now)
	}
	if .LCTRL in mod || .RCTRL in mod || .LALT in mod || .RALT in mod || .LGUI in mod || .RGUI in mod {return false}
	is_alnum := (sym >= 'a' && sym <= 'z') || (sym >= '0' && sym <= '9')
	if !is_alnum && sym != '_' && sym != '.' && sym != '-' && !(sym == ' ' && search_active(&ui.search, now)) {return false}
	if e.repeat != 0 {return true}
	if (.LSHIFT in mod || .RSHIFT in mod) && sym >= 'a' && sym <= 'z' {
		if browser_drive(&ui.br, u8(sym)) {return true}
	}
	browser_type(&ui.br, &ui.search, u8(sym), now)
	return true
}

// ---- navigation ---------------------------------------------------------------------------------

move_sel :: proc(id: Menu_Id, items: []Item, delta: int) {
	if len(items) == 0 {return}
	i := ui.sel[id]
	for _ in 0 ..< len(items) {
		i = (i + delta + len(items)) % len(items)
		if is_selectable(items[i]) {break}
	}
	ui.sel[id] = i
}

browser_activate :: proc() {
	b := &ui.br
	if b.sel >= len(b.entries) {return}
	e := b.entries[b.sel]
	switch e.kind {
	case .Up, .Dir, .Drive:
		path := strings.clone(e.path)
		browser_open(b, path)
		search_clear(&ui.search)
		delete(path)
	case .File:
		dir := b.dir
		if load_rom(e.path) {
			delete(app.settings.last_dir)
			app.settings.last_dir = strings.clone(dir)
			ini_set(&config.ini, "paths", "last_dir", dir)
			config_save()
			ui_reset()
			ui_resume()
		}
	}
}

handle_nav :: proc(n: Nav) {
	id := ui_top()
	switch id {
	case .Browser:
		b := &ui.br
		switch n {
		case .Up: browser_move(b, -1)
		case .Down: browser_move(b, 1)
		case .Page_Up: browser_move(b, -BROWSER_ROWS)
		case .Page_Down: browser_move(b, BROWSER_ROWS)
		case .Home: browser_move(b, -len(b.entries))
		case .End: browser_move(b, len(b.entries))
		case .Left: if len(b.entries) > 0 && b.entries[0].kind == .Up {
			b.sel = 0
			browser_activate()
		}
		case .Right, .Select: browser_activate()
		case .Back: ui_back()
		}
	case .Define_Keys:
		if n == .Back {
			stop_text()
			ui_back()
		}
	case .Main, .Snapshots, .Controllers, .Genie, .Version, .Video, .Sound, .Help:
		g := &ui.genie
		if id == .Genie && g.mode != 0 {
			switch n {
			case .Up: g.sel = max(g.sel - 1, 0)
			case .Down: g.sel = min(g.sel + 1, max(len(cheats) - 1, 0))
			case .Select, .Right:
				if g.sel < len(cheats) {
					if g.mode == 1 {
						cheats[g.sel].enabled = !cheats[g.sel].enabled
					} else {
						cheat_delete(g.sel)
						g.sel = clamp(g.sel, 0, max(len(cheats) - 1, 0))
					}
					cheats_apply()
				}
				if len(cheats) == 0 {g.mode = 0}
			case .Back, .Left: g.mode = 0
			case .Home: g.sel = 0
			case .End: g.sel = max(len(cheats) - 1, 0)
			case .Page_Up, .Page_Down:
			}
			return
		}
		items := build_items(id)
		if ui.sel[id] >= len(items) || !is_selectable(items[ui.sel[id]]) {
			ui.sel[id] = 0
			move_sel(id, items, 1)
			if len(items) > 0 && !is_selectable(items[ui.sel[id]]) {return}
		}
		switch n {
		case .Up: move_sel(id, items, -1)
		case .Down: move_sel(id, items, 1)
		case .Left: if items[ui.sel[id]].value != "" || items[ui.sel[id]].act == .Checksums {activate(items[ui.sel[id]].act, -1)}
		case .Right: if items[ui.sel[id]].value != "" || items[ui.sel[id]].act == .Checksums {activate(items[ui.sel[id]].act, 1)}
		case .Select: activate(items[ui.sel[id]].act, 1)
		case .Back:
			if id == .Main {ui_resume()} else {ui_back()}
		case .Home:
			ui.sel[id] = len(items) - 1
			move_sel(id, items, 1)
		case .End:
			ui.sel[id] = 0
			move_sel(id, items, -1)
		case .Page_Up, .Page_Down:
		}
	}
}

ui_update :: proc() {
	if app.state == .Menu {
		input_hold_tick(&app.input, u64(sdl.GetTicks()))
	} else {
		app.input.held.active = false
	}
	for n in app.input.nav {handle_nav(n)}
	clear(&app.input.nav)
}

// ---- drawing --------------------------------------------------------------------------------------

// Native layout (320x240 canvas), measured from the reference: 8x9 px text cells, modal
// border at the box edge, title at box y + 2, first item row at box y + 14.
MENU_PAD :: 8
MENU_TOP :: 14

draw_footer :: proc() {
	w := text_width(footer_text()) + 8
	x := (UI_W - w) / 2 + 2
	box(x, 212, w, 11)
	draw_text(x + 4, 214, footer_text(), G_FOOT)
}

draw_banner :: proc(text: string) {
	w := text_width(text) + 8
	x := (UI_W - w) / 2
	box(x, 197, w, 11)
	draw_text(x + 4, 199, text, G_TITLE)
}

// menu_y_for gives the reference top edge for the known pages; others centre in the 200-px area.
menu_y_for :: proc(id: Menu_Id, h: int) -> int {
	switch id {
	case .Main, .Video: return clamp(196 - h, 4, 65)
	case .Version: return 73
	case .Controllers: return 80
	case .Browser, .Define_Keys, .Genie, .Snapshots, .Sound, .Help:
	}
	return clamp(196 - h, 4, 65) // taller than the original: keep the bottom edge at 195, clear of the footer
}

// draw_menu draws an auto-sized, centred modal and returns its rectangle.
draw_menu :: proc(title: string, items: []Item, sel: int, min_w := 0, y_hint := -1) -> (x, y, w, h: int) {
	lab_chars, val_w := 0, 0
	for it in items {
		lab_chars = max(lab_chars, len(it.label))
		val_w = max(val_w, text_width(it.value))
	}
	body := (lab_chars + 1) * CELL_X + val_w if val_w > 0 else lab_chars * CELL_X
	title_w := text_width(title) + 2 * MENU_PAD
	w = max(body + 2 * MENU_PAD, title_w, min_w)
	h = MENU_TOP + len(items) * CELL_Y
	x = (UI_W - w) / 2
	y = y_hint if y_hint >= 0 else clamp(196 - h, 4, 65)
	box(x, y, w, h)
	draw_text_centered(UI_W / 2, y + 2, title, G_TITLE)
	tx := x + MENU_PAD
	if title_w > body + 2 * MENU_PAD && min_w == 0 {tx = x + (w - body) / 2}
	for it, i in items {
		if it.label == "" {continue}
		g := G_SEL if i == sel else G_NORM
		ry := y + MENU_TOP + i * CELL_Y
		draw_text(tx, ry, it.label, g)
		if it.value != "" {draw_text(tx + (lab_chars + 1) * CELL_X, ry, it.value, g)}
	}
	return
}

draw_browser :: proc() {
	b := &ui.br
	x, y, w, h := 36, 32, 244, 162
	box(x, y, w, h)
	if search_active(&ui.search, u64(sdl.GetTicks())) {
		draw_text_centered(UI_W / 2, y + 2, up(search_text(&ui.search)), G_SEL)
	} else {
		draw_text_centered(UI_W / 2, y + 2, "Load ROM", G_RED)
	}
	path := b.dir if b.dir != "" else "DRIVES"
	draw_text(x + 9, y + 14, ellipsize_left(up(path), 28), G_PATH)
	for i in 0 ..< BROWSER_ROWS {
		idx := b.top + i
		if idx >= len(b.entries) {break}
		e := b.entries[idx]
		ry := y + 26 + i * CELL_Y
		ix, tx := x + 4, x + 14
		g: Gradient
		switch e.kind {
		case .Up:
			draw_icon(ix, ry, &ICON_UP)
			g = G_YELLOW
		case .Dir:
			draw_icon(ix, ry, &ICON_FOLDER)
			g = G_DIR
		case .Drive:
			draw_icon(ix, ry, &ICON_DRIVE)
			g = G_RED
		case .File:
			if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".bin") {
				draw_icon(ix, ry, &ICON_BIN)
			} else {
				draw_icon(ix, ry, &ICON_SMD)
			}
			g = G_NORM
		}
		if idx == b.sel {g = G_SEL}
		draw_text(tx, ry, ellipsize_right(up(e.name), 28), g)
	}
	// scroll hint
	if len(b.entries) > BROWSER_ROWS {
		frac := f32(b.top) / f32(len(b.entries) - BROWSER_ROWS)
		fill_rect(x + w - 4, y + 26 + int(frac * f32(BROWSER_ROWS * CELL_Y - 12)), 2, 12, 0xFF8A6AB8)
	}
}

// Gen26's real key bindings, laid out like the reference help page.
HELP_KEYS := [?][2]string{
	{"Esc", "Menu"},
	{"Arrows", "Move / Change"},
	{"Enter / Z", "Select"},
	{"Bksp / X", "Back"},
	{"F5 / F8", "Save / Load State"},
	{"F2 / F3", "Slot - / +"},
	{"Tab", "Fast Forward"},
	{"P", "Pause"},
	{"F11", "Fullscreen"},
	{"Ctrl+R", "Reset"},
}

// draw_help reproduces the reference help page: key column centred in its cells, a colon, text.
draw_help :: proc() {
	KEY_CELLS :: 9
	rows := len(HELP_KEYS)
	x, y, w := 28, 61, 264
	h := 14 + rows * CELL_Y + 12 + 2 * CELL_Y + 2 + 9
	box(x, y, w, h)
	draw_text_centered(UI_W / 2, y + 2, "Help Page", G_TITLE)
	for k, i in HELP_KEYS {
		ry := y + 14 + i * CELL_Y
		draw_text(x + 4 + (KEY_CELLS - len(k[0])) / 2 * CELL_X, ry, k[0], G_HELP)
		draw_text(x + 4 + KEY_CELLS * CELL_X, ry, ":", G_HELP)
		draw_text(x + 4 + (KEY_CELLS + 2) * CELL_X, ry, k[1], G_HELP)
	}
	ty := y + 14 + rows * CELL_Y + 12
	draw_text_centered(UI_W / 2, ty, "See README for more details", G_RED)
	draw_text_centered(UI_W / 2, ty + 12, "Esc / Enter: back", G_SEL)
}

draw_define_keys :: proc() {
	title := fmt.tprintf("Define Player %d Keys", ui.def_player + 1)
	items := make([dynamic]Item, context.temp_allocator)
	for i in 0 ..< KEY_COUNT {
		v := ""
		if i < ui.def_index {
			v = up(string(sdl.GetScancodeName(ui.def_keys[i])))
		} else if i == ui.def_index {
			v = "..."
		}
		append(&items, Item{up(KEY_NAMES[i]), v, .Main_Menu})
	}
	x, y, _, h := draw_menu(title, items[:], ui.def_index, 0, 8)
	_ = x
	draw_text_centered(UI_W / 2, y + h + 3, "Press key - Esc cancels", G_TITLE)
}

draw_genie :: proc() {
	g := &ui.genie
	items := build_items(.Genie)
	x, y, w, h := 28, 61, 272, 144
	box(x, y, w, h)
	draw_text_centered(UI_W / 2, y + 2, "Game Genie", G_TITLE)
	sel := ui.sel[.Genie] if g.mode == 0 && g.stage == 0 else -1
	for it, i in items {
		draw_text(x + 8, y + 21 + i * CELL_Y, it.label, G_SEL if i == sel else G_NORM)
	}
	// input fields
	draw_text(148, y + 23, "Code:", G_BLUE)
	draw_text(148, y + 32, "Name:", G_BLUE)
	box(193, y + 21, 100, 11, COL_BLACK)
	box(193, y + 31, 100, 11, COL_BLACK)
	code := tail_chars(string(g.code[:]), 11)
	name := tail_chars(string(g.name[:]), 11)
	if g.stage == 1 {code = fmt.tprintf("%s_", code)}
	if g.stage == 2 {name = fmt.tprintf("%s_", name)}
	draw_text(197, y + 23, code, G_SEL)
	draw_text(197, y + 32, name, G_SEL)
	if g.status != "" {draw_text_centered(220, y + 46, g.status, G_TITLE)} // right of the items, clear of "Main Menu"
	// cheat list
	lx, ly, lw, lh := 32, 127, 264, 74
	box(lx, ly, lw, lh, COL_BLACK)
	rows := (lh - 4) / CELL_Y
	top := max(0, g.sel - rows + 1) if g.mode != 0 else 0
	for i in 0 ..< rows {
		idx := top + i
		if idx >= len(cheats) {break}
		c := cheats[idx]
		mark := "[X]" if c.enabled else "[ ]"
		line := fmt.tprintf("%s %s %s", mark, c.code, c.name)
		gr := G_NORM
		if g.mode != 0 && idx == g.sel {gr = G_SEL} else if !c.enabled {gr = G_DIM}
		draw_text(lx + 4, ly + 2 + i * CELL_Y, ellipsize_right(line, (lw - 8) / CELL_X), gr)
	}
}

// tail_chars keeps the last n characters (the part being typed).
tail_chars :: proc(s: string, n: int) -> string {
	return s if len(s) <= n else s[len(s) - n:]
}

ui_menu_visible :: proc() -> bool {return app.state == .Menu}

ui_ensure_texture :: proc() {
	if ui.tex != nil {return}
	sdl.SetHint(sdl.HINT_RENDER_SCALE_QUALITY, "nearest")
	ui.tex = sdl.CreateTexture(app.video.ren, .ARGB8888, .STREAMING, UI_W, UI_H)
	if ui.tex != nil {sdl.SetTextureBlendMode(ui.tex, .BLEND)}
}

ui_draw :: proc() {
	banner_live := app.banner != "" && sdl.GetTicks() < app.banner_until
	paused := app.state == .Paused
	if app.state != .Menu && !banner_live && !paused {return}
	ui_ensure_texture()
	if ui.tex == nil {return}
	ui_clock_update()

	canvas_clear()
	if app.state == .Menu {
		// Darken the frozen frame, then draw the modal on top.
		sdl.SetRenderDrawBlendMode(app.video.ren, .BLEND)
		sdl.SetRenderDrawColor(app.video.ren, 0, 0, 0, u8((1 - app.settings.dim) * 255))
		sdl.RenderFillRect(app.video.ren, nil)
		backdrop_draw()
		id := ui_top()
		switch id {
		case .Browser: draw_browser()
		case .Define_Keys: draw_define_keys()
		case .Genie: draw_genie()
		case .Help: draw_help()
		case .Main, .Snapshots, .Controllers, .Version, .Video, .Sound:
			items := build_items(id)
			min_w := 132 if id == .Main else 224 if id == .Controllers else 0
			draw_menu(menu_title(id), items, ui.sel[id], min_w, menu_y_for(id, MENU_TOP + len(items) * CELL_Y))
		}
		draw_footer()
		if banner_live {draw_banner(app.banner)}
	} else if paused {
		draw_banner("Paused")
	} else {
		draw_banner(app.banner)
	}
	canvas_upload(ui.tex)
	ww, wh: i32
	sdl.GetRendererOutputSize(app.video.ren, &ww, &wh)
	dst := compute_dest(int(ww), int(wh), UI_W, UI_H, 4.0 / 3.0, app.settings.integer_scale)
	sdl.RenderCopy(app.video.ren, ui.tex, nil, &dst)
}
