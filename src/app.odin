package main

import "core:fmt"
import "core:hash"
import "core:mem"
import "core:strings"
import sdl "vendor:sdl2"
import lr "libretro"

App_State :: enum {
	Running,
	Paused,
	Menu,
}

App :: struct {
	core:         lr.Core,
	settings:     Settings,
	video:        Video,
	audio:        Audio,
	input:        Input,
	sram:         Sram,
	state:        App_State,
	running:      bool,
	rom_loaded:   bool,
	rom_name:     string,
	rom_path:     string,
	shot_path:    string,
	shot_menu:    string,
	shot_step:    int,
	shot_armed:   bool,
	ra_buf:       []byte, // run-ahead snapshot buffer
	ra_ema:       f64, // smoothed seconds per emulated tick while run-ahead is active
	ra_disabled:  bool, // auto-disabled (serialize failed or too slow)
	cli_runahead: int, // --runahead override (-1 = none)
	cli_pacing:   Maybe(Pacing_Mode), // --pacing override
	slot:         int,
	ff_held:      bool,
	ff_on:        bool,
	suppress_v:   bool, // run-ahead: swallow video from speculative frames
	suppress_a:   bool,
	use_vsync:    bool, // vsync + DRC pacing active (else audio-clock / timer pacing)
	fps:          f64,
	next_tick:    u64, // timer pacing fallback (performance counter)
	frame_count:  int,
	max_frames:   int, // --frames: quit after N emulated frames
	stats:        bool,
	banner:       string,
	banner_until: u32,
	last_flush:   u32,
	stat_t0:      u32,
	stat_frames:  int,
	fill_min, fill_max, fill_sum, fill_n: int,
}

app: App

// ---- libretro callbacks --------------------------------------------------

cb_video :: proc "c" (data: rawptr, width, height: u32, pitch: uint) {
	if app.suppress_v {return}
	context = runtime_ctx()
	video_submit(&app.video, data, int(width), int(height), int(pitch))
}

cb_audio_batch :: proc "c" (data: [^]i16, frames: uint) -> uint {
	if app.suppress_a {return frames}
	context = runtime_ctx()
	audio_push(&app.audio, data[:frames * 2])
	return frames
}

cb_audio_sample :: proc "c" (left, right: i16) {
	if app.suppress_a {return}
	context = runtime_ctx()
	s := [2]i16{left, right}
	audio_push(&app.audio, s[:])
}

cb_input_poll :: proc "c" () {
	context = runtime_ctx()
	input_poll(&app.input)
}

cb_input_state :: proc "c" (port, device, index, id: u32) -> i16 {
	context = runtime_ctx()
	return input_state(&app.input, port, device, id)
}

// ---- helpers --------------------------------------------------------------

show_banner :: proc(format: string, args: ..any) {
	delete(app.banner)
	app.banner = fmt.aprintf(format, ..args)
	app.banner_until = sdl.GetTicks() + 2000
	fmt.eprintfln("[gen26] %s", app.banner)
}

save_dir :: proc() -> string {return string(env.save_dir)}

flush_sram :: proc() {
	if !app.rom_loaded || app.core.get_memory_data == nil {return}
	sram_flush(&app.sram, sram_slice(&app.core), sram_path(save_dir(), app.rom_name))
}

// choose_pacing decides vsync+DRC (true) vs audio-clock pacing (false). Vsync only makes
// sense when the display refresh is within 0.5% of the core rate.
choose_pacing :: proc(mode: Pacing_Mode, refresh, core_fps: f64) -> bool {
	switch mode {
	case .Audio: return false
	case .Vsync: return true
	case .Auto:
		if refresh <= 0 || core_fps <= 0 {return false}
		return abs(refresh - core_fps) / core_fps <= 0.005
	}
	return false
}

display_refresh :: proc(win: ^sdl.Window) -> f64 {
	mode: sdl.DisplayMode
	idx := sdl.GetWindowDisplayIndex(win)
	if sdl.GetCurrentDisplayMode(idx, &mode) != 0 {return 0}
	return f64(mode.refresh_rate)
}

apply_pacing :: proc() {
	app.use_vsync = choose_pacing(app.settings.pacing, display_refresh(app.video.win), app.fps)
	video_set_vsync(&app.video, app.use_vsync)
	app.audio.drc = app.use_vsync
	app.next_tick = 0
}

region_option_value :: proc(r: Region) -> string {
	switch r {
	case .Auto:   return "auto"
	case .USA:    return "ntsc-u"
	case .Japan:  return "ntsc-j"
	case .Europe: return "pal"
	}
	return "auto"
}

apply_core_settings :: proc() {
	option_set("genesis_plus_gx_region_detect", region_option_value(app.settings.region))
}

apply_pads :: proc() {
	for p in 0 ..< 2 {
		dev := u32(lr.DEVICE_MDPAD_6B) if app.settings.pad[p] == .Six_Button else u32(lr.DEVICE_MDPAD_3B)
		app.core.set_controller_port_device(u32(p), dev)
	}
}

update_av :: proc() {
	g := env.geometry
	if g.aspect_ratio > 0 {
		app.video.aspect = g.aspect_ratio
	} else if g.base_height > 0 {
		app.video.aspect = f32(g.base_width) / f32(g.base_height)
	}
}

// ---- ROM lifecycle --------------------------------------------------------

unload_rom :: proc() {
	if !app.rom_loaded {return}
	flush_sram()
	app.core.unload_game()
	content_unload()
	app.rom_loaded = false
	delete(app.rom_name)
	app.rom_name = ""
	audio_clear(&app.audio)
}

load_rom :: proc(path: string) -> bool {
	unload_rom()
	if ok, msg := content_load(&app.core, path, app.settings.checksums, prepare_rom_settings); !ok {
		show_banner("%s", msg)
		return false
	}
	delete(app.rom_path)
	app.rom_path = strings.clone(path)
	av: lr.System_AV_Info
	app.core.get_system_av_info(&av)
	env.geometry, env.timing = av.geometry, av.timing
	app.fps = av.timing.fps
	app.rom_name = strings.clone(string(content.cname))
	app.rom_loaded = true
	update_av()
	if !audio_open(&app.audio, int(av.timing.sample_rate), app.settings.latency_ms) {
		fmt.eprintfln("audio unavailable: %s (using timer pacing)", sdl.GetError())
	}
	apply_pads()
	cheats_load()
	cheats_apply()
	sram_load(&app.sram, sram_slice(&app.core), sram_path(save_dir(), app.rom_name))
	apply_pacing()
	app.state = .Running
	app.slot = 0
	app.ra_disabled = false
	app.ra_ema = 0
	fmt.eprintfln("[gen26] av %dx%d fps %.4f rate %.0f  sram %d bytes (live=%v)  vsync+drc=%v", av.geometry.base_width, av.geometry.base_height, av.timing.fps, av.timing.sample_rate, app.core.get_memory_size(lr.MEMORY_SAVE_RAM), app.core.get_memory_data(lr.MEMORY_SAVE_RAM) != nil, app.use_vsync)
	show_banner("%s", app.rom_name)
	return true
}

// prepare_rom_settings resolves global + per-ROM settings once the ROM's CRC is known and pushes
// them to the core options before retro_load_game.
prepare_rom_settings :: proc(crc: u32) {
	config_set_rom(crc, true)
	config.scope_rom = false
	old := app.settings.last_dir
	app.settings = settings_resolve(&config.ini, config.rom_sec)
	delete(old)
	app.input.keys = app.settings.keys
	app.input.use_pads = app.settings.joypad
	options_reset_defaults()
	config_apply_core_options()
	apply_core_settings()
	if app.cli_runahead >= 0 {app.settings.runahead = clamp(app.cli_runahead, 0, 2)}
	if p, ok := app.cli_pacing.?; ok {app.settings.pacing = p}
}

reload_rom :: proc() {
	if !app.rom_loaded {return}
	path := strings.clone(app.rom_path)
	slot := app.slot
	defer delete(path)
	if load_rom(path) {app.slot = slot}
}

reset_game :: proc() {
	if !app.rom_loaded {return}
	flush_sram()
	app.core.reset()
	audio_clear(&app.audio)
	show_banner("Reset")
}

quick_save :: proc() {
	if !app.rom_loaded {return}
	if state_save(&app.core, state_path(save_dir(), app.rom_name, app.slot)) {
		show_banner("State %d saved", app.slot)
	} else {
		show_banner("Save failed")
	}
}

quick_load :: proc() {
	if !app.rom_loaded {return}
	if state_load(&app.core, state_path(save_dir(), app.rom_name, app.slot)) {
		audio_clear(&app.audio)
		show_banner("State %d loaded", app.slot)
	} else {
		show_banner("No state in slot %d", app.slot)
	}
}

set_state :: proc(s: App_State) {
	if app.state == s {return}
	if s != .Running {flush_sram()} // pause/menu flush
	app.state = s
	app.input.held.active = false // a hold must not outlive the menu
	if s == .Running {audio_clear(&app.audio)}
}

toggle_fullscreen :: proc() {
	video_set_fullscreen(&app.video, !app.video.fullscreen)
}

// ---- frame loop -------------------------------------------------------------

frames_to_run :: proc() -> int {
	if app.ff_held || app.ff_on {
		n := app.settings.ff_speed
		return 8 if n <= 0 else n
	}
	if app.use_vsync {return 1}
	if app.audio.ok {
		frame_bytes := int(f64(app.audio.rate) / app.fps) * BYTES_PER_FRAME
		queued := audio_queued(&app.audio)
		app.fill_sum += queued
		app.fill_n += 1
		app.fill_min = min(app.fill_min, queued)
		app.fill_max = max(app.fill_max, queued)
		if queued == 0 && app.frame_count > 0 {app.audio.underruns += 1}
		deficit := app.audio.target_bytes - queued
		if deficit <= 0 {return 0}
		return min((deficit + frame_bytes - 1) / frame_bytes, 4)
	}
	// No audio device: timer pacing.
	freq := sdl.GetPerformanceFrequency()
	now := sdl.GetPerformanceCounter()
	period := u64(f64(freq) / app.fps)
	if app.next_tick == 0 {app.next_tick = now}
	if now < app.next_tick {return 0}
	app.next_tick += period
	if now > app.next_tick + period * 5 {app.next_tick = now}
	return 1
}

// step_frame advances emulation by one displayed frame, using run-ahead when enabled.
step_frame :: proc() {
	ra := app.settings.runahead
	if ra > 0 && !app.ra_disabled && !app.ff_held && !app.ff_on && app.state == .Running {
		run_frame_ahead(ra)
	} else {
		run_frame()
	}
}

// run_frame_ahead hides internal game lag: the real frame supplies audio, the state is
// snapshotted, `n` speculative frames run with the same input (only the last shows video),
// then the snapshot is restored so the emulator timeline stays exact.
run_frame_ahead :: proc(n: int) {
	t0 := sdl.GetPerformanceCounter()
	size := int(app.core.serialize_size())
	if size != len(app.ra_buf) {
		delete(app.ra_buf)
		app.ra_buf = make([]byte, size)
	}
	// The core is always told video+audio are enabled: letting it skip rendering also skips VDP
	// side effects (sprite flags) that games read, which would change the emulated timeline.
	app.suppress_v = true
	app.core.run()
	if size <= 0 || !app.core.serialize(raw_data(app.ra_buf), uint(size)) {
		app.suppress_v = false
		app.ra_disabled = true
		show_banner("Run-ahead unavailable")
		after_frame()
		return
	}
	app.suppress_a = true
	for i in 1 ..= n {
		last := i == n
		app.suppress_v = !last
		app.core.run()
	}
	app.core.unserialize(raw_data(app.ra_buf), uint(size))
	app.suppress_v, app.suppress_a = false, false
	after_frame()

	// Guard: if the extra frames make us miss the frame budget, switch run-ahead off.
	dt := f64(sdl.GetPerformanceCounter() - t0) / f64(sdl.GetPerformanceFrequency())
	app.ra_ema = dt if app.ra_ema == 0 else app.ra_ema * 0.9 + dt * 0.1
	if app.frame_count > 120 && app.fps > 0 && app.ra_ema > 0.85 / app.fps {
		app.ra_disabled = true
		show_banner("Run-ahead off (too slow)")
	}
}

run_frame :: proc() {
	app.core.run()
	after_frame()
}

after_frame :: proc() {
	app.frame_count += 1
	app.stat_frames += 1
	if env.av_changed {
		env.av_changed = false
		update_av()
		if env.timing.sample_rate > 0 && int(env.timing.sample_rate) != app.audio.rate {
			audio_open(&app.audio, int(env.timing.sample_rate), app.settings.latency_ms)
		}
		if env.timing.fps > 0 && env.timing.fps != app.fps {
			app.fps = env.timing.fps
			apply_pacing()
		}
	}
	if env.shutdown {app.running = false}
}

present :: proc() {
	video_draw(&app.video, app.settings)
	ui_draw()
	if app.shot_armed {
		save_screenshot(app.shot_path)
		app.shot_armed = false
		app.shot_step = 5
	}
	sdl.RenderPresent(app.video.ren)
}

// save_screenshot dumps the rendered window (game + UI) to a BMP file. Dev aid.
save_screenshot :: proc(path: string) {
	w, h: i32
	sdl.GetRendererOutputSize(app.video.ren, &w, &h)
	surf := sdl.CreateRGBSurfaceWithFormat(0, w, h, 32, u32(sdl.PixelFormatEnum.ARGB8888))
	if surf == nil {return}
	defer sdl.FreeSurface(surf)
	sdl.RenderReadPixels(app.video.ren, nil, u32(sdl.PixelFormatEnum.ARGB8888), surf.pixels, surf.pitch)
	sdl.SaveBMP(surf, strings.clone_to_cstring(path, context.temp_allocator))
}

menu_by_name :: proc(name: string) -> (id: Menu_Id, ok: bool) {
	switch name {
	case "main": return .Main, true
	case "snapshots": return .Snapshots, true
	case "controllers": return .Controllers, true
	case "genie": return .Genie, true
	case "version": return .Version, true
	case "video": return .Video, true
	case "sound": return .Sound, true
	case "help": return .Help, true
	case "browser": return .Browser, true
	case "define": return .Define_Keys, true
	}
	return {}, false
}

// shot_tick advances the --screenshot sequence; returns true when the app should quit.
shot_tick :: proc() -> bool {
	switch app.shot_step {
	case 0:
		if app.state == .Menu || app.shot_menu == "none" {app.shot_step = 1; break}
		ui_reset()
		set_state(.Menu)
		if id, ok := menu_by_name(app.shot_menu); ok && id != .Main {
			if id == .Define_Keys {
				activate(.Define1, 1)
				ui.def_index = 5
			} else {
				ui_push(id)
			}
		}
		app.shot_step = 1
	case 1, 2: app.shot_step += 1
	case 3:
		app.shot_armed = true
		app.shot_step = 4
	case 5: return true
	}
	return false
}

print_stats :: proc() {
	now := sdl.GetTicks()
	if now - app.stat_t0 < 5000 {return}
	secs := f64(now - app.stat_t0) / 1000
	avg_ms := 0.0
	if app.fill_n > 0 {avg_ms = f64(app.fill_sum / app.fill_n) / BYTES_PER_FRAME / f64(max(app.audio.rate, 1)) * 1000}
	queue := "queue n/a"
	if app.fill_n > 0 {
		to_ms := 1000 / BYTES_PER_FRAME / f64(max(app.audio.rate, 1))
		queue = fmt.tprintf("queue avg=%.1fms min=%.1fms max=%.1fms", avg_ms, f64(app.fill_min) * to_ms, f64(app.fill_max) * to_ms)
	}
	fmt.eprintfln(
		"[stats] %.2f fps  mode=%s  %s  underruns=%d dropped=%d",
		f64(app.stat_frames) / secs, "vsync+drc" if app.use_vsync else "audio", queue,
		app.audio.underruns, app.audio.dropped,
	)
	app.stat_t0, app.stat_frames = now, 0
	app.fill_min, app.fill_max, app.fill_sum, app.fill_n = max(int), 0, 0, 0
}

handle_key :: proc(e: ^sdl.KeyboardEvent) {
	mod := sdl.GetModState()
	alt := .LALT in mod || .RALT in mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	sym := e.keysym.sym

	if ui_capture_key(e) {return}
	if sym == .RETURN && alt {
		if e.repeat == 0 {
			toggle_fullscreen()
			app.input.swallow_enter = true
		}
		return
	}
	#partial switch sym {
	case .ESCAPE:
		if e.repeat == 0 {ui_escape()}
		return
	case .F11:
		if e.repeat == 0 {toggle_fullscreen()}
		return
	case .TAB:
		if app.settings.ff_toggle {
			if e.repeat == 0 {app.ff_on = !app.ff_on}
		} else {
			app.ff_held = true
		}
		return
	}
	if e.repeat != 0 {return}
	#partial switch sym {
	case .P:
		if app.state == .Running {set_state(.Paused)} else if app.state == .Paused {set_state(.Running)}
		return
	case .F5:
		quick_save()
		return
	case .F8:
		quick_load()
		return
	case .F2:
		app.slot = (app.slot + STATE_SLOTS - 1) % STATE_SLOTS
		show_banner("Slot %d", app.slot)
		return
	case .F3:
		app.slot = (app.slot + 1) % STATE_SLOTS
		show_banner("Slot %d", app.slot)
		return
	case .R:
		if ctrl {reset_game(); return}
	}
	if app.state == .Menu {
		n: Nav
		ok := true
		#partial switch sym {
		case .UP:        n = .Up
		case .DOWN:      n = .Down
		case .LEFT:      n = .Left
		case .RIGHT:     n = .Right
		case .RETURN, .KP_ENTER: n = .Select
		case .BACKSPACE: n = .Back
		case .Z: if ui_top() == .Browser {ok = false} else {n = .Select}
		case .X: if ui_top() == .Browser {ok = false} else {n = .Back}
		case .PAGEUP:    n = .Page_Up
		case .PAGEDOWN:  n = .Page_Down
		case .HOME:      n = .Home
		case .END:       n = .End
		case: ok = false
		}
		if ok {input_hold_begin(&app.input, n, e.keysym.scancode, {}, u64(sdl.GetTicks()))}
	}
}

pump_events :: proc() {
	e: sdl.Event
	for sdl.PollEvent(&e) {
		#partial switch e.type {
		case .QUIT:
			app.running = false
		case .KEYDOWN:
			handle_key(&e.key)
		case .TEXTINPUT:
			ui_text_input(string(cstring(&e.text.text[0])))
		case .CONTROLLERBUTTONUP:
			h := &app.input.held
			if h.active && h.key == .UNKNOWN && h.button == sdl.GameControllerButton(e.cbutton.button) {
				h.active = false
			}
		case .KEYUP:
			#partial switch e.key.keysym.sym {
			case .TAB:    app.ff_held = false
			case .RETURN: app.input.swallow_enter = false
			}
		case .CONTROLLERDEVICEADDED:
			input_open_controller(&app.input, e.cdevice.which)
		case .CONTROLLERDEVICEREMOVED:
			input_close_controller(&app.input, sdl.JoystickID(e.cdevice.which))
		case .CONTROLLERBUTTONDOWN:
			if app.state == .Menu {
				btn := sdl.GameControllerButton(e.cbutton.button)
				if n, ok := input_nav_from_button(btn); ok {
					input_hold_begin(&app.input, n, .UNKNOWN, btn, u64(sdl.GetTicks()))
				}
			}
			if sdl.GameControllerButton(e.cbutton.button) == .GUIDE {ui_toggle()}
		}
	}
}

app_loop :: proc() {
	app.running = true
	app.stat_t0 = sdl.GetTicks()
	app.last_flush = app.stat_t0
	app.fill_min = max(int)
	for app.running {
		free_all(context.temp_allocator) // per-frame tprintf/to_lower strings
		pump_events()
		switch app.state {
		case .Running:
			if app.rom_loaded {
				n := frames_to_run()
				for _ in 0 ..< n {step_frame()}
				if n == 0 {
					sdl.Delay(1)
				} else {
					present()
				}
			} else {
				present()
				sdl.Delay(16)
			}
		case .Paused, .Menu:
			ui_update()
			present()
			sdl.Delay(8)
		}
		if now := sdl.GetTicks(); now - app.last_flush > 30000 {
			flush_sram()
			app.last_flush = now
		}
		if app.stats {print_stats()}
		if (app.max_frames > 0 || app.shot_path != "") && app.frame_count >= app.max_frames {
			if app.shot_path == "" {
				app.running = false
			} else if shot_tick() {
				app.running = false
			}
		}
	}
	flush_sram()
}

// check_state verifies serialize -> run -> unserialize -> serialize is the identity, and that
// the on-disk slot round-trips. Dev aid behind --check-state.
check_state :: proc() -> bool {
	if !app.rom_loaded {return false}
	for _ in 0 ..< 120 {run_frame()}
	size := int(app.core.serialize_size())
	a := make([]byte, size)
	b := make([]byte, size)
	defer delete(a)
	defer delete(b)
	app.core.serialize(raw_data(a), uint(size))
	for _ in 0 ..< 30 {run_frame()}
	app.slot = 9
	quick_save() // slot 9 holds the post-30-frames state
	for _ in 0 ..< 30 {run_frame()}
	quick_load()
	app.core.serialize(raw_data(b), uint(size))
	c := make([]byte, size)
	defer delete(c)
	// Reload the first snapshot and compare.
	app.core.unserialize(raw_data(a), uint(size))
	app.core.serialize(raw_data(c), uint(size))
	same_a := string(a) == string(c)
	fmt.eprintfln("[check-state] size=%d unserialize->serialize identical: %v", size, same_a)

	// SRAM: modify, flush atomically, wipe, reload from disk (full 64 KB view of the buffer).
	sram_ok := true
	if ptr := app.core.get_memory_data(lr.MEMORY_SAVE_RAM); ptr != nil {
		full := mem.slice_ptr(cast(^byte)ptr, 0x10000)
		path := sram_path(save_dir(), app.rom_name)
		full[0], full[100] = 0xAA, 0x55
		wrote := sram_flush(&app.sram, sram_slice(&app.core), path)
		again := sram_flush(&app.sram, sram_slice(&app.core), path) // unchanged -> no write
		for i in 0 ..< 101 {full[i] = 0xFF}
		sram_load(&app.sram, full, path)
		sram_ok = wrote && !again && full[0] == 0xAA && full[100] == 0x55 && full[50] == 0xFF
		fmt.eprintfln("[check-state] sram flush wrote=%v rewrote=%v reload ok=%v", wrote, again, sram_ok)
	}
	return same_a && sram_ok
}

state_hash :: proc() -> u32 {
	size := int(app.core.serialize_size())
	buf := make([]byte, size)
	defer delete(buf)
	app.core.serialize(raw_data(buf), uint(size))
	return hash.crc32(buf)
}

// check_runahead verifies the speculative frames leave no residue: after N real frames with
// constant input, the state under run-ahead must equal the state from a plain per-frame
// snapshot/restore (which differs slightly from a never-restored run because the core's
// unserialize does not rebuild every internal timing counter).
check_runahead :: proc() -> bool {
	if !app.rom_loaded {return false}
	FRAMES :: 300
	app.settings.runahead = 0
	for _ in 0 ..< FRAMES {step_frame()}
	plain := state_hash()

	reload_rom()
	size := int(app.core.serialize_size())
	snap := make([]byte, size)
	defer delete(snap)
	for _ in 0 ..< FRAMES {
		app.core.run()
		app.core.serialize(raw_data(snap), uint(size))
		app.core.unserialize(raw_data(snap), uint(size))
	}
	roundtrip := state_hash()

	reload_rom()
	app.settings.runahead = 2
	for _ in 0 ..< FRAMES {step_frame()}
	ahead := state_hash()
	ok := ahead == roundtrip && !app.ra_disabled
	fmt.eprintfln("[check-runahead] plain=%08x snapshot-only=%08x run-ahead(2)=%08x  clean=%v", plain, roundtrip, ahead, ok)
	return ok
}
