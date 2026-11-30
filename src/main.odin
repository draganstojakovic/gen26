package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import sdl "vendor:sdl2"
import lr "libretro"

Args :: struct {
	core_dir: string,
	rom:      string,
	frames:   int, // >0: quit after N emulated frames
	verbose:  bool,
	dump:     bool,
	selftest: bool,
	stats:    bool,
	pacing:   string,
	check_state: bool,
	check_runahead: bool,
	runahead: int,
	screenshot: string,
	menu:     string,
	browse:   string,
	nav:      string,
}

parse_args :: proc() -> (a: Args) {
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--core-dir":
			i += 1
			if i < len(args) {a.core_dir = args[i]}
		case "--frames":
			i += 1
			if i < len(args) {a.frames, _ = strconv.parse_int(args[i])}
		case "--pacing":
			i += 1
			if i < len(args) {a.pacing = args[i]}
		case "--verbose":  a.verbose = true
		case "--dump":     a.dump = true
		case "--version", "-V":
			fmt.println("gen26", version())
			os.exit(0)
		case "--selftest": a.selftest = true
		case "--stats":    a.stats = true
		case "--check-state": a.check_state = true
		case "--check-runahead": a.check_runahead = true
		case "--runahead":
			i += 1
			if i < len(args) {a.runahead, _ = strconv.parse_int(args[i])}
		case "--screenshot":
			i += 1
			if i < len(args) {a.screenshot = args[i]}
		case "--menu":
			i += 1
			if i < len(args) {a.menu = args[i]}
		case "--browse":
			i += 1
			if i < len(args) {a.browse = args[i]}
		case "--nav":
			i += 1
			if i < len(args) {a.nav = args[i]}
		case:
			if !strings.has_prefix(args[i], "-") {a.rom = args[i]}
		}
	}
	return
}

// core_start loads the library, registers callbacks and calls retro_init.
core_start :: proc(core: ^lr.Core, a: Args) -> bool {
	core_dir := a.core_dir
	if core_dir == "" {core_dir, _ = ini_get(&config.ini, "core", "dir")}
	path, found := find_core(core_dir)
	if !found {
		fmt.eprintln("core not found; run `make core` (looked for", core_filename(), ")")
		return false
	}
	env.log_level = .Debug if a.verbose else .Info
	env.av_enable = lr.AV_ENABLE_VIDEO | lr.AV_ENABLE_AUDIO
	base := data_dir()
	env.sys_dir = strings.clone_to_cstring(join(base, "system"))
	env.save_dir = strings.clone_to_cstring(join(base, "saves"))
	os.make_directory_all(string(env.sys_dir))
	os.make_directory_all(string(env.save_dir))

	err, detail := lr.load(core, path)
	if err != .None {
		fmt.eprintfln("core load failed: %v (%s)", err, detail)
		return false
	}
	core.set_environment(environment)
	core.set_video_refresh(cb_video)
	core.set_audio_sample_batch(cb_audio_batch)
	if core.set_audio_sample != nil {core.set_audio_sample(cb_audio_sample)}
	core.set_input_poll(cb_input_poll)
	core.set_input_state(cb_input_state)
	lr.core_init(core)
	return true
}

dump_core :: proc(core: ^lr.Core) {
	si: lr.System_Info
	core.get_system_info(&si)
	fmt.printfln("core: %s %s", si.library_name, si.library_version)
	fmt.printfln("extensions: %s  need_fullpath: %v  block_extract: %v", si.valid_extensions, si.need_fullpath, si.block_extract)
	for ov in env.overrides {
		fmt.printfln("content override: %s need_fullpath=%v", ov.extensions, ov.need_fullpath)
	}
	fmt.printfln("options (%d):", len(env.options))
	for o in env.options {
		fmt.printfln("  %-40s [%s] = %s   (%s)", o.key, o.desc, option_value(o.key), strings.join(o.values[:], "|", context.temp_allocator))
	}
	for types, port in env.controller_types {
		for t in types {fmt.printfln("port %d device %s id=0x%x", port, t.desc, t.id)}
	}
	fmt.printfln("input descriptors: %d", len(env.input_descs))
	for d in env.input_descs {
		if d.port == 0 && d.device == lr.DEVICE_JOYPAD {
			fmt.printfln("  p0 joypad id=%d -> %s", d.id, d.description)
		}
	}
}

main :: proc() {
	a := parse_args()
	config_load()
	app.settings = settings_resolve(&config.ini, "")
	app.input.keys = app.settings.keys
	app.input.use_pads = app.settings.joypad
	app.cli_runahead = a.runahead if a.runahead > 0 else -1
	app.shot_path = a.screenshot
	app.shot_menu = a.menu
	app.stats = a.stats
	app.max_frames = a.frames
	switch a.pacing { // applied again after each per-ROM settings resolve
	case "audio": app.cli_pacing = Pacing_Mode.Audio
	case "vsync": app.cli_pacing = Pacing_Mode.Vsync
	}

	if sdl.Init({.VIDEO, .AUDIO, .GAMECONTROLLER}) != 0 {
		fmt.eprintln("SDL_Init failed:", sdl.GetError())
		os.exit(1)
	}
	defer sdl.Quit()

	if !core_start(&app.core, a) {os.exit(1)}
	config_apply_core_options()

	if a.dump && a.rom == "" {
		dump_core(&app.core)
		lr.unload(&app.core)
		return
	}
	if a.selftest {
		fmt.println("gen26 ok")
		lr.unload(&app.core)
		return
	}

	if !video_init(&app.video, app.settings) {
		fmt.eprintln("video init failed:", sdl.GetError())
		os.exit(1)
	}
	input_scan_controllers(&app.input)
	if a.browse != "" {app.settings.last_dir = strings.clone(a.browse)}

	code := 0
	if a.rom != "" {
		if !load_rom(a.rom) {code = 1} else if a.dump {dump_core(&app.core)}
	} else {
		app.state = .Menu
		ui_reset()
		if id, ok := menu_by_name(a.menu); ok && id != .Main && id != .Define_Keys {ui_push(id)}
	}
	for name in strings.split(a.nav, ",", context.temp_allocator) {
		switch name {
		case "up": append(&app.input.nav, Nav.Up)
		case "down": append(&app.input.nav, Nav.Down)
		case "left": append(&app.input.nav, Nav.Left)
		case "right": append(&app.input.nav, Nav.Right)
		case "select": append(&app.input.nav, Nav.Select)
		case "back": append(&app.input.nav, Nav.Back)
		case "home": append(&app.input.nav, Nav.Home)
		case "end": append(&app.input.nav, Nav.End)
		case "pgup": append(&app.input.nav, Nav.Page_Up)
		case "pgdn": append(&app.input.nav, Nav.Page_Down)
		case:
			if strings.has_prefix(name, "t=") { // t=son types into the file browser
				for c in transmute([]u8)name[2:] {browser_type(&ui.br, &ui.search, c, u64(sdl.GetTicks()))}
			}
		}
	}
	if code == 0 && a.check_runahead {
		if !check_runahead() {code = 1}
	} else if code == 0 && a.check_state {
		if !check_state() {code = 1}
	} else if code == 0 {
		app_loop()
	}

	unload_rom()
	lr.unload(&app.core)
	delete_audio(&app.audio)
	video_destroy(&app.video)
	if code != 0 {os.exit(code)}
}
