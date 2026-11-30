package main

import "core:math"
import sdl "vendor:sdl2"

BYTES_PER_FRAME :: 4 // stereo S16

Resampler :: struct {
	pos:  f64,
	last: [2]i16,
}

DRC_MAX_ADJUST :: 0.005

// drc_ratio is the output-length multiplier per input sample. > 1 produces more output
// (the queue grows), so it is used when the queue is below target.
drc_ratio :: proc(fill, target: int) -> f64 {
	if target <= 0 {return 1}
	d := (f64(target) - f64(fill)) / f64(target)
	return 1 + clamp(d, -1, 1) * DRC_MAX_ADJUST
}

// resample converts interleaved stereo S16 with linear interpolation, appending to out.
// State carries across calls so there are no discontinuities between frames.
resample :: proc(r: ^Resampler, in_samples: []i16, ratio: f64, out: ^[dynamic]i16) {
	n := len(in_samples) / 2
	if n == 0 {return}
	step := 1.0 / ratio
	for r.pos < f64(n) {
		i := int(r.pos)
		frac := r.pos - f64(i)
		for ch in 0 ..< 2 {
			a := f64(r.last[ch]) if i == 0 else f64(in_samples[(i - 1) * 2 + ch])
			b := f64(in_samples[i * 2 + ch])
			append(out, i16(math.round(a + (b - a) * frac)))
		}
		r.pos += step
	}
	r.pos -= f64(n)
	r.last = {in_samples[(n - 1) * 2], in_samples[(n - 1) * 2 + 1]}
}

Audio :: struct {
	dev:          sdl.AudioDeviceID,
	ok:           bool,
	rate:         int,
	target_bytes: int,
	drc:          bool,
	mute:         bool,
	rs:           Resampler,
	scratch:      [dynamic]i16,
	underruns:    int,
	pushed:       int, // frames queued (stats)
	dropped:      int,
}

audio_open :: proc(a: ^Audio, rate: int, latency_ms: int) -> bool {
	audio_close(a)
	want := sdl.AudioSpec {
		freq     = i32(rate),
		format   = sdl.AUDIO_S16SYS,
		channels = 2,
		samples  = 512,
	}
	have: sdl.AudioSpec
	a.dev = sdl.OpenAudioDevice(nil, false, &want, &have, {})
	if a.dev == 0 {return false}
	a.ok = true
	a.rate = int(have.freq)
	a.target_bytes = a.rate * latency_ms / 1000 * BYTES_PER_FRAME
	a.rs = {}
	sdl.PauseAudioDevice(a.dev, false)
	return true
}

audio_close :: proc(a: ^Audio) {
	if a.dev != 0 {sdl.CloseAudioDevice(a.dev)}
	a.dev = 0
	a.ok = false
}

audio_queued :: proc(a: ^Audio) -> int {
	if !a.ok {return 0}
	return int(sdl.GetQueuedAudioSize(a.dev))
}

audio_clear :: proc(a: ^Audio) {
	if a.ok {sdl.ClearQueuedAudio(a.dev)}
	a.rs = {}
}

// audio_push queues core samples (interleaved stereo). With DRC the stream is resampled
// slightly to keep the queue at the target fill.
audio_push :: proc(a: ^Audio, samples: []i16) {
	if !a.ok || a.mute {return}
	queued := audio_queued(a)
	if queued > a.target_bytes * 4 { // fast-forward or stall: never let latency grow unbounded
		a.dropped += len(samples) / 2
		return
	}
	if a.drc {
		clear(&a.scratch)
		resample(&a.rs, samples, drc_ratio(queued, a.target_bytes), &a.scratch)
		sdl.QueueAudio(a.dev, raw_data(a.scratch), u32(len(a.scratch) * 2))
		a.pushed += len(a.scratch) / 2
	} else {
		sdl.QueueAudio(a.dev, raw_data(samples), u32(len(samples) * 2))
		a.pushed += len(samples) / 2
	}
}

delete_audio :: proc(a: ^Audio) {
	audio_close(a)
	delete(a.scratch)
}
