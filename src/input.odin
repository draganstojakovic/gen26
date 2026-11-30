package main

import sdl "vendor:sdl2"
import lr "libretro"

// Nav is a menu navigation event produced from keyboard or pad.
Nav :: enum {
	Up,
	Down,
	Left,
	Right,
	Select,
	Back,
	Page_Up,
	Page_Down,
	Home,
	End,
}

// Held-key auto repeat for menu navigation (independent of OS key repeat).
// Measured from a KGen98 capture: the cursor steps every ~33 ms while a key is held and the
// original shows no real initial delay. A short delay is kept so a normal tap is a single step.
NAV_DELAY_MS :: 150
NAV_RATE_MS :: 33
NAV_MAX_BURST :: 4

// nav_repeats reports whether holding `n` should auto-repeat (value cycling must not).
nav_repeats :: proc(n: Nav) -> bool {
	#partial switch n {
	case .Up, .Down, .Page_Up, .Page_Down: return true
	}
	return false
}

// hold_due returns how many repeat steps are owed at `now` and advances `next`.
// After a stall it emits at most NAV_MAX_BURST steps and resynchronises.
hold_due :: proc(now: u64, next: ^u64) -> (steps: int) {
	for now >= next^ && steps < NAV_MAX_BURST {
		steps += 1
		next^ += NAV_RATE_MS
	}
	if now >= next^ {next^ = now + NAV_RATE_MS}
	return
}

Held :: struct {
	active: bool,
	nav:    Nav,
	key:    sdl.Scancode, // keyboard source (.UNKNOWN for pad)
	button: sdl.GameControllerButton, // pad source when key == .UNKNOWN
	next:   u64, // GetTicks() of the next repeat
}

// Genesis buttons map to libretro ids as the core documents them:
// A=Y, B=B, C=A, X=L, Y=X, Z=R, Mode=Select, Start=Start.
GEN_A :: lr.JOYPAD_Y
GEN_B :: lr.JOYPAD_B
GEN_C :: lr.JOYPAD_A
GEN_X :: lr.JOYPAD_L
GEN_Y :: lr.JOYPAD_X
GEN_Z :: lr.JOYPAD_R

AXIS_DEADZONE :: 12000

Input :: struct {
	pads:          [2]u16, // bit n = libretro joypad id n, per port
	keys:          [2][KEY_COUNT]sdl.Scancode,
	use_pads:      bool,
	ctrl:          [2]^sdl.GameController,
	ctrl_id:       [2]sdl.JoystickID,
	swallow_enter: bool, // Alt+Enter was used for fullscreen; hide Enter from the game until release
	nav:           [dynamic]Nav,
	held:          Held,
}

@(private = "file")
bit :: proc(id: u32) -> u16 {return u16(1) << id}

// controller_mask converts one SDL game controller to a libretro joypad mask.
controller_mask :: proc(gc: ^sdl.GameController) -> (m: u16) {
	btn :: proc(gc: ^sdl.GameController, b: sdl.GameControllerButton) -> bool {
		return sdl.GameControllerGetButton(gc, b) != 0
	}
	if btn(gc, .DPAD_UP) {m |= bit(lr.JOYPAD_UP)}
	if btn(gc, .DPAD_DOWN) {m |= bit(lr.JOYPAD_DOWN)}
	if btn(gc, .DPAD_LEFT) {m |= bit(lr.JOYPAD_LEFT)}
	if btn(gc, .DPAD_RIGHT) {m |= bit(lr.JOYPAD_RIGHT)}
	lx := sdl.GameControllerGetAxis(gc, .LEFTX)
	ly := sdl.GameControllerGetAxis(gc, .LEFTY)
	if lx < -AXIS_DEADZONE {m |= bit(lr.JOYPAD_LEFT)}
	if lx > AXIS_DEADZONE {m |= bit(lr.JOYPAD_RIGHT)}
	if ly < -AXIS_DEADZONE {m |= bit(lr.JOYPAD_UP)}
	if ly > AXIS_DEADZONE {m |= bit(lr.JOYPAD_DOWN)}
	if btn(gc, .X) {m |= bit(GEN_A)}
	if btn(gc, .A) {m |= bit(GEN_B)}
	if btn(gc, .B) {m |= bit(GEN_C)}
	if btn(gc, .Y) {m |= bit(GEN_X)}
	if btn(gc, .LEFTSHOULDER) {m |= bit(GEN_Y)}
	if btn(gc, .RIGHTSHOULDER) {m |= bit(GEN_Z)}
	if btn(gc, .START) {m |= bit(lr.JOYPAD_START)}
	if btn(gc, .BACK) {m |= bit(lr.JOYPAD_SELECT)}
	return
}

keys_mask :: proc(keys: [KEY_COUNT]sdl.Scancode, state: [^]u8, alt_down: bool, swallow_enter: bool) -> (m: u16) {
	for key, i in keys {
		if state[key] == 0 {continue}
		if key == .RETURN && (alt_down || swallow_enter) {continue}
		m |= bit(KEY_IDS[i])
	}
	return
}

// input_poll refreshes per-port masks. SDL events must have been pumped.
input_poll :: proc(in_: ^Input) {
	state := sdl.GetKeyboardState(nil)
	alt := .LALT in sdl.GetModState() || .RALT in sdl.GetModState()
	in_.pads[0] = keys_mask(in_.keys[0], state, alt, in_.swallow_enter)
	in_.pads[1] = keys_mask(in_.keys[1], state, alt, in_.swallow_enter)
	for i in 0 ..< 2 {
		if in_.use_pads && in_.ctrl[i] != nil {in_.pads[i] |= controller_mask(in_.ctrl[i])}
	}
}

// input_state answers the core's per-button query.
input_state :: proc(in_: ^Input, port, device, id: u32) -> i16 {
	if port > 1 || (device & lr.DEVICE_MASK) != lr.DEVICE_JOYPAD {return 0}
	m := in_.pads[port]
	if id == lr.JOYPAD_MASK {return i16(m)}
	if id > 15 {return 0}
	return 1 if m & bit(id) != 0 else 0
}

input_open_controller :: proc(in_: ^Input, device_index: i32) {
	if !sdl.IsGameController(device_index) {return}
	gc := sdl.GameControllerOpen(device_index)
	if gc == nil {return}
	id := sdl.JoystickInstanceID(sdl.GameControllerGetJoystick(gc))
	for i in 0 ..< 2 {
		if in_.ctrl[i] == gc {return}
	}
	for i in 0 ..< 2 {
		if in_.ctrl[i] == nil {
			in_.ctrl[i] = gc
			in_.ctrl_id[i] = id
			return
		}
	}
	sdl.GameControllerClose(gc) // both ports taken
}

input_close_controller :: proc(in_: ^Input, instance_id: sdl.JoystickID) {
	for i in 0 ..< 2 {
		if in_.ctrl[i] != nil && in_.ctrl_id[i] == instance_id {
			sdl.GameControllerClose(in_.ctrl[i])
			in_.ctrl[i] = nil
			in_.held.active = false // an unplugged pad can no longer send its button-up
		}
	}
}

input_scan_controllers :: proc(in_: ^Input) {
	for i in 0 ..< sdl.NumJoysticks() {input_open_controller(in_, i)}
}

input_nav_from_button :: proc(b: sdl.GameControllerButton) -> (n: Nav, ok: bool) {
	#partial switch b {
	case .DPAD_UP:    return .Up, true
	case .DPAD_DOWN:  return .Down, true
	case .DPAD_LEFT:  return .Left, true
	case .DPAD_RIGHT: return .Right, true
	case .A, .START:  return .Select, true
	case .B:          return .Back, true
	}
	return {}, false
}

// Scancode values used by tests (SDL_SCANCODE_Z / SDL_SCANCODE_RETURN).
sdl_scancode_z      :: int(sdl.Scancode.Z)
sdl_scancode_return :: int(sdl.Scancode.RETURN)

// input_hold_begin queues the immediate step and arms auto repeat after NAV_DELAY_MS.
input_hold_begin :: proc(in_: ^Input, n: Nav, key: sdl.Scancode, button: sdl.GameControllerButton, now: u64) {
	append(&in_.nav, n)
	if nav_repeats(n) {in_.held = Held{true, n, key, button, now + NAV_DELAY_MS}} else {in_.held.active = false}
}

// input_hold_tick emits due repeats; stops when the physical source is released.
input_hold_tick :: proc(in_: ^Input, now: u64) {
	h := &in_.held
	if !h.active {return}
	if h.key != .UNKNOWN {
		if sdl.GetKeyboardState(nil)[h.key] == 0 {h.active = false; return}
	}
	for _ in 0 ..< hold_due(now, &h.next) {append(&in_.nav, h.nav)}
}
